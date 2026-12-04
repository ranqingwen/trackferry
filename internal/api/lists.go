package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"trackferry/internal/library"
	"trackferry/internal/lists"
	"trackferry/internal/store"
)

// listError answers a failure of the lists.
func listError(w http.ResponseWriter, err error) {
	var nf *lists.NotFound
	switch {
	case errors.Is(err, lists.ErrNoList) || errors.As(err, &nf):
		writeError(w, http.StatusNotFound, "no_list", err.Error())
	case errors.Is(err, lists.ErrGoneSong) || errors.Is(err, library.ErrNotRemote):
		writeError(w, http.StatusNotFound, "no_song", err.Error())
	case errors.Is(err, lists.ErrNoSong):
		writeError(w, http.StatusBadRequest, "no_song", err.Error())
	case errors.Is(err, lists.ErrOnline) || errors.Is(err, lists.ErrNotLinked) || errors.Is(err, lists.ErrReadOnly):
		writeError(w, http.StatusConflict, "lists_home", err.Error())
	case lists.IsReadOnly(err):
		writeError(w, http.StatusConflict, "read_only", err.Error())
	case errors.Is(err, lists.ErrNoCharts):
		writeError(w, http.StatusNotFound, "no_charts", err.Error())
	case errors.Is(err, store.ErrListFull):
		writeError(w, http.StatusConflict, "list_full", err.Error())
	default:
		writeError(w, http.StatusBadGateway, "lists", err.Error())
	}
}

// hasLists answers when there are no lists in this server.
func (s *Server) hasLists(w http.ResponseWriter) bool {
	if s.Lists == nil {
		writeError(w, http.StatusNotFound, "no_lists", "收藏和歌单用不了")
		return false
	}
	return true
}

func tracksOf(es []lists.Entry) []store.TrackRow {
	out := []store.TrackRow{}
	for _, e := range es {
		if e.Track != nil {
			out = append(out, *e.Track)
		}
	}
	return out
}

// favoritesPage is how many favourites a page reads at a time.
const favoritesPage = 60

func (s *Server) libraryFavorites(w http.ResponseWriter, r *http.Request) {
	from, _ := strconv.Atoi(r.URL.Query().Get("from"))
	if s.Lists == nil || s.Lists.Home() != lists.HomeLocal {
		ts, n := s.Library.Favorites(from, favoritesPage)
		writeJSON(w, http.StatusOK, map[string]any{"tracks": ts, "total": n, "home": lists.HomeServer})
		return
	}
	es, err := s.Lists.Favorites(r.Context())
	if err != nil {
		listError(w, err)
		return
	}
	slices.Reverse(es) // the newest first
	n := len(es)
	from = max(0, min(from, n))
	page := es[from:min(n, from+favoritesPage)]
	writeJSON(w, http.StatusOK, map[string]any{"tracks": tracksOf(page), "entries": page, "total": n, "home": lists.HomeLocal})
}

func (s *Server) libraryPlaylists(w http.ResponseWriter, r *http.Request) {
	out := []lists.List{}
	ready, home := false, lists.HomeLocal
	if s.Lists != nil {
		home = s.Lists.Home()
		if ready = s.Lists.Ready() == nil; ready {
			ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
			defer cancel()
			all, err := s.Lists.Playlists(ctx)
			if err != nil {
				listError(w, err)
				return
			}
			out = all
		}
	}
	// linked: the playlists can be read. writable: they are kept here and can be made here.
	writeJSON(w, http.StatusOK, map[string]any{"playlists": out, "linked": ready, "home": home, "writable": ready && home == lists.HomeLocal})
}

func (s *Server) libraryPlaylist(w http.ResponseWriter, r *http.Request) {
	if !s.hasLists(w) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	l, es, err := s.Lists.Playlist(ctx, r.PathValue("guid"))
	if err != nil {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"name": l.Name, "local": l.Local, "tracks": tracksOf(es), "entries": es, "total": len(es)})
}

// libraryPlaylistAdd puts a song of the library or an online one into a playlist.
func (s *Server) libraryPlaylistAdd(w http.ResponseWriter, r *http.Request) {
	var req struct {
		TrackID int64  `json:"track_id"`
		Key     string `json:"key"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	changed, err := s.Lists.Put(ctx, r.PathValue("guid"), lists.Song{Track: req.TrackID, Key: req.Key}, true)
	if err != nil {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"changed": changed})
}

func (s *Server) isFavorite(w http.ResponseWriter, r *http.Request) {
	id, _ := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if s.Lists == nil {
		t, _ := s.Library.Track(id)
		writeJSON(w, http.StatusOK, map[string]any{"favorite": t.Favorite})
		return
	}
	on, _ := s.Lists.IsFavorite(r.Context(), lists.Song{Track: id})
	writeJSON(w, http.StatusOK, map[string]any{"favorite": on})
}

func (s *Server) favorite(w http.ResponseWriter, r *http.Request) {
	var req struct {
		On bool `json:"on"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	id, _ := strconv.ParseInt(r.PathValue("id"), 10, 64)
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	if _, err := s.Lists.SetFavorite(ctx, lists.Song{Track: id}, req.On); err != nil {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"favorite": req.On})
}

// onlineFavorite says whether an online song is among the favourites.
func (s *Server) onlineFavorite(w http.ResponseWriter, r *http.Request) {
	if !s.hasLists(w) {
		return
	}
	on, _ := s.Lists.IsFavorite(r.Context(), lists.Song{Key: r.URL.Query().Get("key")})
	writeJSON(w, http.StatusOK, map[string]any{"favorite": on})
}

func (s *Server) onlineFavoriteSet(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Key string `json:"key"`
		On  bool   `json:"on"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	if req.Key == "" {
		writeError(w, http.StatusBadRequest, "no_song", "不知道是哪首歌")
		return
	}
	if _, err := s.Lists.SetFavorite(r.Context(), lists.Song{Key: req.Key}, req.On); err != nil {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"favorite": req.On})
}

// listsView is where the lists are kept and what there is.
func (s *Server) listsView(w http.ResponseWriter, r *http.Request) {
	if !s.hasLists(w) {
		return
	}
	out := map[string]any{"home": s.Lists.Home(), "feiniu": s.Lists.Linked(), "playlists": []lists.List{}}
	if err := s.Lists.Ready(); err != nil {
		out["error"] = err.Error()
		writeJSON(w, http.StatusOK, out)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	if all, err := s.Lists.Playlists(ctx); err == nil {
		out["playlists"] = all
	} else {
		out["error"] = err.Error()
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) listsHome(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Home string `json:"home"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	if err := s.Lists.SetHome(r.Context(), req.Home); err != nil {
		writeError(w, http.StatusConflict, "lists_home", err.Error())
		return
	}
	s.Log.Info("列表　收藏和歌单改了存放位置", "存在", req.Home)
	writeJSON(w, http.StatusOK, map[string]any{"home": s.Lists.Home()})
}

func (s *Server) listsCopy(w http.ResponseWriter, r *http.Request) {
	if !s.hasLists(w) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Minute)
	defer cancel()
	c, err := s.Lists.CopyFromServer(ctx)
	if err != nil {
		writeError(w, http.StatusBadGateway, "server", err.Error())
		return
	}
	s.Log.Info("列表　从曲库服务器复制了收藏和歌单", "收藏", c.Favorites, "新歌单", c.Lists, "歌单里的歌", c.Songs)
	writeJSON(w, http.StatusOK, c)
}

func (s *Server) listCreate(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name string `json:"name"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	l, err := s.Lists.Create(r.Context(), req.Name)
	if err != nil {
		if errors.Is(err, lists.ErrBadName) {
			writeError(w, http.StatusBadRequest, "bad_name", err.Error())
			return
		}
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, l)
}

func (s *Server) listRename(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name string `json:"name"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	if err := s.Lists.Rename(r.Context(), r.PathValue("id"), req.Name); err != nil {
		if errors.Is(err, lists.ErrBadName) {
			writeError(w, http.StatusBadRequest, "bad_name", err.Error())
			return
		}
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"name": strings.Join(strings.Fields(req.Name), " ")})
}

func (s *Server) listDelete(w http.ResponseWriter, r *http.Request) {
	if !s.hasLists(w) {
		return
	}
	if err := s.Lists.Delete(r.Context(), r.PathValue("id")); err != nil {
		listError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// listAdd puts songs into a playlist kept here, or the favourites ("favorites"): songs of the
// library, online ones, or songs known only by title and artist, which are then looked for in
// the library.
func (s *Server) listAdd(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Songs []lists.Song `json:"songs"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "bad_json", "请求格式不对："+err.Error())
		return
	}
	if !s.hasLists(w) {
		return
	}
	if len(req.Songs) == 0 || len(req.Songs) > store.MaxListItems {
		writeError(w, http.StatusBadRequest, "bad_list", "一次放 1 到 2000 首")
		return
	}
	added, err := s.Lists.Add(r.Context(), r.PathValue("id"), req.Songs)
	full := errors.Is(err, store.ErrListFull)
	if err != nil && !full {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"added": added, "full": full})
}

func (s *Server) listRemove(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Ref    string `json:"ref"`
		Title  string `json:"title"`
		Artist string `json:"artist"`
	}
	if !readJSON(w, r, &req) || !s.hasLists(w) {
		return
	}
	if req.Ref == "" && strings.TrimSpace(req.Title) == "" {
		writeError(w, http.StatusBadRequest, "no_song", "不知道是哪首歌")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	changed, err := s.Lists.Remove(ctx, r.PathValue("id"), req.Ref, req.Title, req.Artist)
	if err != nil {
		listError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"changed": changed})
}
