package api

import (
	"context"
	"errors"
	"net/http"
	"time"

	"trackferry/internal/online"
)

// 自建 NCM-API 接口：地址一直在，开关只管网易云的歌走不走它。
const (
	SettingNeteaseAPI   = "online.netease_api"
	SettingNeteaseAPIOn = "online.netease_api_on"
)

func (s *Server) neteaseAccount(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.Netease.Account())
}

// neteaseAPI tells the NCM-API address as kept, and whether 网易云's songs go through it.
func (s *Server) neteaseAPI(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"api": s.Netease.APIAddress(), "on": s.Netease.APIOn()})
}

// neteaseAPISet keeps the NCM-API address, its switch, or both. A switch alone leaves the
// address as it is: turning it off must not make the owner type the address again.
func (s *Server) neteaseAPISet(w http.ResponseWriter, r *http.Request) {
	var p struct {
		API *string `json:"api"`
		On  *bool   `json:"on"`
	}
	if !readJSON(w, r, &p) {
		return
	}
	if p.API != nil {
		if err := s.Netease.SetAPI(*p.API); err != nil {
			writeError(w, http.StatusBadRequest, "bad_address", err.Error())
			return
		}
		if err := s.Store.SetSetting(r.Context(), SettingNeteaseAPI, s.Netease.APIAddress()); err != nil {
			writeError(w, http.StatusInternalServerError, "store", "地址没存下来")
			return
		}
	}
	if p.On != nil {
		s.Netease.SetAPIOn(*p.On)
		flag := "1"
		if !*p.On {
			flag = "0"
		}
		if err := s.Store.SetSetting(r.Context(), SettingNeteaseAPIOn, flag); err != nil {
			writeError(w, http.StatusInternalServerError, "store", "开关没存下来")
			return
		}
	}
	s.neteaseAPI(w, r)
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
