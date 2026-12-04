package api

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"trackferry/internal/online"
)

// shelfPage is how many albums or artists a search shows at a time.
const shelfPage = 20

// onlineShelves finds albums or artists online by name, a page at a time: the search page's
// 歌手、专辑 tabs, and 加载更多 under them. With source, only that platform is asked: a singer's
// page reads their albums from the one platform it is showing.
func (s *Server) onlineShelves(kind string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		q := strings.TrimSpace(r.URL.Query().Get("q"))
		if q == "" || len([]rune(q)) > 100 {
			writeError(w, http.StatusBadRequest, "bad_text", "搜索词要在 1 到 100 字之间")
			return
		}
		c := s.catalog(w)
		if c == nil {
			return
		}
		pn, _ := strconv.Atoi(r.URL.Query().Get("page"))
		pn = min(max(pn, 1), 50)
		var p online.ShelfPage
		var err error
		if source := strings.TrimSpace(r.URL.Query().Get("source")); source != "" {
			p, err = c.FindSource(r.Context(), source, kind, q, pn, shelfPage)
		} else {
			p, err = c.Find(r.Context(), kind, q, pn, shelfPage)
		}
		switch {
		case errors.Is(err, online.ErrNoShelf):
			writeError(w, http.StatusNotFound, "not_found", err.Error())
			return
		case err != nil:
			writeError(w, http.StatusBadGateway, "online_failed", "在线平台这次没有回应："+online.Describe(err))
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"items": p.Items, "total": p.Total, "more": p.More, "page": pn})
	}
}

// onlineArtistAlbums are an online artist's albums, the oldest first, a page at a time.
func (s *Server) onlineArtistAlbums(w http.ResponseWriter, r *http.Request) {
	c := s.catalog(w)
	if c == nil {
		return
	}
	pn, _ := strconv.Atoi(r.URL.Query().Get("page"))
	pn = min(max(pn, 1), 50)
	p, err := albumsFromOldest(r.Context(), c, r.PathValue("source"), r.PathValue("id"), pn, shelfPage)
	switch {
	case errors.Is(err, online.ErrNoShelf):
		writeError(w, http.StatusNotFound, "not_found", err.Error())
		return
	case err != nil:
		// 页面上这时只有从歌里归堆的那几张专辑，「加载更多」也就没得翻：留一行日志，才查得到
		// 是哪家、为什么（洛雪对有的歌手不给专辑列表，或者干脆没答）。
		s.Log.Warn("在线　歌手的专辑读不到", "音源", r.PathValue("source"), "原因", online.Describe(err))
		writeError(w, http.StatusBadGateway, "online_failed", "在线平台这次没有回应："+online.Describe(err))
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": p.Items, "total": p.Total, "songs": p.Songs, "more": p.More, "page": pn})
}

// albumsFromOldest reads one page of a singer's albums, counted from their oldest.
//
// The platforms list them the other way round — newest first — and say how many the singer has
// in all. So their oldest page is the platform's last one: the number of pages comes from that
// total, and the page asked for is counted back from the far end. Asking for one page of a
// hundred instead (to have them all at once, in order) is what had 网易云 time out on singers
// with a long list; twenty from the oldest end costs no more than any other page.
func albumsFromOldest(ctx context.Context, c *online.Catalog, source, id string, page, size int) (online.ShelfPage, error) {
	first, err := c.ArtistAlbums(ctx, source, id, 1, size)
	if err != nil {
		return online.ShelfPage{}, err
	}
	pages := (first.Total + size - 1) / size
	if pages < 1 {
		pages = 1 // it did not say how many: what it gave is all there is
	}
	want := pages - page + 1
	switch {
	case want < 1: // older than the oldest: nothing left
		return online.ShelfPage{Items: []online.Shelf{}, Total: first.Total, Songs: first.Songs}, nil
	case want == 1: // the first ask was that page already
		first.More = pages > 1
		return first, nil
	}
	got, err := c.ArtistAlbums(ctx, source, id, want, size)
	if err != nil {
		return online.ShelfPage{}, err
	}
	if len(got.Items) == 0 && page == 1 {
		// 总数比它真列出来的多（把别人的合辑也算进了自己的）：最旧那页是空的。这一页就退回它
		// 的第一页 —— 顺序不完全对，也比空着一片强，后面加载更多照样能翻。
		first.More = first.Total > size
		return first, nil
	}
	got.More = want > 1
	return got, nil
}

// onlineAlbum is one album as the platform itself lists it: the whole track list, with the
// track numbers and the release year only the album read gives. An album page asks for this;
// the songs come back registered, so a tap on one can be resolved.
func (s *Server) onlineAlbum(w http.ResponseWriter, r *http.Request) {
	c := s.catalog(w)
	if c == nil {
		return
	}
	source, id := r.URL.Query().Get("source"), r.URL.Query().Get("id")
	if source == "" || id == "" {
		writeError(w, http.StatusBadRequest, "bad_text", "要看哪张专辑：source 和 id 都要给")
		return
	}
	sh, songs, err := c.Album(r.Context(), source, id)
	switch {
	case errors.Is(err, online.ErrNoShelf):
		writeError(w, http.StatusNotFound, "not_found", err.Error())
		return
	case err != nil:
		writeError(w, http.StatusBadGateway, "online_failed", "在线平台这次没有回应："+online.Describe(err))
		return
	}
	if s.Router != nil && s.Router.Online != nil {
		s.Router.Online.Offer(candidatesOf(songs))
	}
	writeJSON(w, http.StatusOK, map[string]any{"album": sh, "songs": songs})
}

// candidatesOf turns an album's songs back into what a tap on one resolves by.
func candidatesOf(songs []online.Saved) []online.Candidate {
	out := make([]online.Candidate, 0, len(songs))
	for _, sg := range songs {
		out = append(out, online.Candidate{Source: sg.Source, ID: sg.ID, Key: sg.Source + ":" + sg.ID,
			Title: sg.Title, Artist: sg.Artist, Album: sg.Album, Cover: sg.Cover,
			Duration: time.Duration(sg.ListedMS) * time.Millisecond, DurationMS: sg.ListedMS})
	}
	return out
}

func (s *Server) catalog(w http.ResponseWriter) *online.Catalog {
	if s.Lists == nil || s.Lists.Catalog == nil {
		writeError(w, http.StatusServiceUnavailable, "no_catalog", online.ErrNoCatalog.Error())
		return nil
	}
	return s.Lists.Catalog
}
