package api

import (
	"context"
	"errors"
	"net/http"
	"time"

	"trackferry/internal/online"
)

func (s *Server) neteaseAccount(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.Netease.Account())
}

// neteaseSetAPI points 网易云 at an NCM-API server the owner runs — its own limits — or, with
// nothing, back at 网易云 itself. `on` is the switch: off keeps the address, asks 网易云 again.
func (s *Server) neteaseSetAPI(w http.ResponseWriter, r *http.Request) {
	var req struct {
		API string `json:"api"`
		On  *bool  `json:"on"`
	}
	if !readJSON(w, r, &req) {
		return
	}
	if err := s.Netease.SetAPI(req.API); err != nil {
		writeError(w, http.StatusBadRequest, "bad_api", err.Error())
		return
	}
	if req.On != nil {
		s.Netease.SetAPIOn(*req.On)
	}
	on := "0"
	if s.Netease.APIOn() {
		on = "1"
	}
	if err := s.Store.SetSetting(r.Context(), online.NeteaseAPISetting, s.Netease.APIAddress()); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "接口地址没能存下来")
		return
	}
	if err := s.Store.SetSetting(r.Context(), online.NeteaseAPIOnSetting, on); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "开关没能存下来")
		return
	}
	s.Log.Info("网易云　接口设置已改", "地址", s.Netease.APIAddress(), "在用", s.Netease.APIOn())
	writeJSON(w, http.StatusOK, s.Netease.Account())
}

func (s *Server) neteaseStart(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	u, err := s.Netease.StartQR(ctx)
	if err != nil {
		s.Log.Warn("网易云　二维码没有取到")
		writeError(w, http.StatusBadGateway, "netease", "连不上网易云，过一会儿再试")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"url": u})
}

func (s *Server) neteaseQR(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	state, err := s.Netease.QR(ctx)
	if errors.Is(err, online.ErrNoQR) {
		writeError(w, http.StatusNotFound, "no_qr", err.Error())
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, "netease", online.Describe(err))
		return
	}
	if state == online.QRDone {
		s.Log.Info("网易云　已登录")
	}
	writeJSON(w, http.StatusOK, map[string]any{"state": state, "account": s.Netease.Account()})
}

func (s *Server) neteaseCancel(w http.ResponseWriter, _ *http.Request) {
	s.Netease.CancelQR()
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) neteaseLogout(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	if err := s.Netease.Logout(ctx); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "登录凭据没能删掉")
		return
	}
	s.Log.Info("网易云　已退出")
	writeJSON(w, http.StatusOK, s.Netease.Account())
}

func (s *Server) neteaseSignIn(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Cookie string `json:"cookie"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	if err := s.Netease.SignIn(ctx, body.Cookie); err != nil {
		writeError(w, http.StatusBadGateway, "netease", online.Describe(err))
		return
	}
	s.Log.Info("网易云　已登录")
	writeJSON(w, http.StatusOK, s.Netease.Account())
}
