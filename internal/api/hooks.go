package api

import (
	"context"
	"errors"
	"net/http"
	"time"

	"trackferry/internal/hooks"
)

// hooksView lists the addresses events go to, the events there are and how the last 20
// sendings went.
func (s *Server) hooksView(w http.ResponseWriter, _ *http.Request) {
	hs, rs := s.Hooks.Hooks(), s.Hooks.Results()
	if hs == nil {
		hs = []hooks.Hook{}
	}
	if rs == nil {
		rs = []hooks.Result{}
	}
	for i := range hs {
		if hs[i].Events == nil {
			hs[i].Events = []string{}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"hooks": hs, "events": hooks.Kinds, "results": rs, "header": hooks.Header})
}

func hookError(w http.ResponseWriter, err error) {
	if errors.Is(err, hooks.ErrNoHook) {
		writeError(w, http.StatusNotFound, "no_hook", err.Error())
		return
	}
	writeError(w, http.StatusBadRequest, "bad_hook", err.Error())
}

// hookPut adds an address (POST) or changes one (PUT); a new one gets a secret of its own.
func (s *Server) hookPut(w http.ResponseWriter, r *http.Request) {
	var req struct {
		URL    string   `json:"url"`
		Events []string `json:"events"`
		On     bool     `json:"on"`
	}
	if !readJSON(w, r, &req) {
		return
	}
	h, err := s.Hooks.Put(hooks.Hook{ID: r.PathValue("id"), URL: req.URL, Events: req.Events, On: req.On})
	if err != nil {
		hookError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, h)
}

func (s *Server) hookDelete(w http.ResponseWriter, r *http.Request) {
	if err := s.Hooks.Delete(r.PathValue("id")); err != nil {
		hookError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// hookSecret gives an address a new secret; the old one stops being used at once.
func (s *Server) hookSecret(w http.ResponseWriter, r *http.Request) {
	h, err := s.Hooks.NewSecret(r.PathValue("id"))
	if err != nil {
		hookError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, h)
}

// hookTry sends a test event to an address now.
func (s *Server) hookTry(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	res, err := s.Hooks.Try(ctx, r.PathValue("id"))
	if err != nil {
		hookError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}
