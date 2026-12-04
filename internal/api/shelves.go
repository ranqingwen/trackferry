package api

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"trackferry/internal/online"
)

// shelfPage is how many albums or artists a search shows at a time.
const shelfPage = 20

// artistAlbumsPage is how many of a singer's albums one page of their page holds. The platforms
// list them newest first, while the page shows them oldest first: with 20 in a page, the first
// screen was their newest twenty — sorted oldest-first among themselves — and the older ones
// only turned up after 加载更多. Reading them whole puts the oldest first, as the page says.
const artistAlbumsPage = 100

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

// onlineArtistAlbums are an online artist's albums, the newest first, a page at a time.
func (s *Server) onlineArtistAlbums(w http.ResponseWriter, r *http.Request) {
	c := s.catalog(w)
	if c == nil {
		return
	}
	pn, _ := strconv.Atoi(r.URL.Query().Get("page"))
	pn = min(max(pn, 1), 50)
	p, err := c.ArtistAlbums(r.Context(), r.PathValue("source"), r.PathValue("id"), pn, artistAlbumsPage)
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
