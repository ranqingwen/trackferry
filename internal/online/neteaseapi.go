package online

// An NCM-API server is one someone runs themselves: NeteaseCloudMusicApi, which answers the
// same songs in the same shapes, for the ones 网易云's own endpoints refuse to hand out.
// The address is kept even while the switch is off, so turning it back on needs no retyping.

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// SetAPI keeps where an NCM-API server answers; "" forgets it. It must be an address: a bare
// host would be asked over the wrong scheme, and the cookie goes with the request.
func (n *Netease) SetAPI(raw string) error {
	raw = strings.TrimSpace(raw)
	if raw != "" {
		u, err := url.Parse(raw)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			return errors.New("自建接口要写成 http:// 或 https:// 开头的地址")
		}
		raw = strings.TrimRight(raw, "/")
	}
	n.apiMu.Lock()
	old := n.api
	n.api = raw
	if raw == "" {
		n.apiOn = false // nothing to ask: the switch goes with the address
	}
	n.apiMu.Unlock()
	// The address was typed by somebody here, so it is reachable as it stands — usually a
	// private one on the same LAN, which the platforms' client refuses on principle. It is
	// registered and unregistered like a music server people added.
	if old != "" && old != raw {
		ForgetServer(hostPortOf(old))
	}
	if raw != "" && raw != old {
		AllowServer(hostPortOf(raw))
	}
	return nil
}

// hostPortOf is an address as the registry keeps it: host and port, the port spelled out.
func hostPortOf(raw string) string {
	u, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	return HostPort(u)
}

// SetAPIOn switches whether the songs are asked of the NCM-API server. The address stays.
func (n *Netease) SetAPIOn(on bool) {
	n.apiMu.Lock()
	n.apiOn = on
	n.apiMu.Unlock()
}

// APIOn says whether 网易云's songs are asked of the NCM-API server.
func (n *Netease) APIOn() bool { return n.APIServer() != "" }

// APIAddress is the NCM-API address as kept, whether or not it is in use.
func (n *Netease) APIAddress() string {
	n.apiMu.RLock()
	defer n.apiMu.RUnlock()
	return n.api
}

// APIServer is the NCM-API server in use, empty when the songs come from 网易云 itself.
func (n *Netease) APIServer() string {
	n.apiMu.RLock()
	defer n.apiMu.RUnlock()
	if !n.apiOn || n.api == "" {
		return ""
	}
	return n.api
}

// ncm asks an NCM-API server: GET, the session in the query, as that server reads it.
func (n *Netease) ncm(ctx context.Context, base, path string, q url.Values, cookie string, v any) (string, error) {
	if q == nil {
		q = url.Values{}
	}
	if cookie != "" {
		q.Set("cookie", cookie)
	}
	q.Set("timestamp", strconv.FormatInt(time.Now().UnixMilli(), 10))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(base, "/")+path+"?"+q.Encode(), nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("User-Agent", userAgent)
	client := *n.Client
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	resp, err := client.Do(req)
	if err != nil {
		return "", refused("连不上自建接口 " + hostOf(base))
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusTooManyRequests {
		return "", ErrLimited
	}
	if resp.StatusCode != http.StatusOK {
		return "", httpError(resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return "", err
	}
	var head struct {
		Code   int    `json:"code"`
		Cookie string `json:"cookie"`
	}
	if err := json.Unmarshal(b, &head); err != nil {
		return "", err
	}
	if head.Code == 405 || head.Code == -460 || head.Code == -462 {
		return "", ErrLimited
	}
	if err := json.Unmarshal(b, v); err != nil {
		return head.Cookie, refused("自建接口返回的内容看不懂（" + hostOf(base) + "）")
	}
	return head.Cookie, nil
}

// hostOf is an address without the scheme or the path, for saying which one failed.
func hostOf(raw string) string {
	if u, err := url.Parse(raw); err == nil && u.Host != "" {
		return u.Host
	}
	return raw
}

// ncmAsk is the same question asked of an NCM-API server: its own path, and the parameters it
// reads. Not every endpoint has one — the ones that answer a different shape are asked of
// 网易云 itself, so that a page never reads an answer it does not understand.
func (n *Netease) ncmAsk(path string, form url.Values) (string, url.Values, bool) {
	get := func(k string) string { return form.Get(k) }
	switch {
	case path == "/api/cloudsearch/pc":
		return "/cloudsearch", url.Values{"keywords": {get("s")}, "type": {get("type")}, "limit": {get("limit")}, "offset": {get("offset")}}, true
	case path == neteaseURL:
		return "/song/url/v1", url.Values{"id": {one(get("ids"))}, "level": {get("level")}}, true
	case path == neteaseOldURL:
		return "/song/url", url.Values{"id": {one(get("ids"))}, "br": {get("br")}}, true
	case strings.HasPrefix(path, "/api/v1/album/"):
		return "/album", url.Values{"id": {strings.TrimPrefix(path, "/api/v1/album/")}}, true
	case strings.HasPrefix(path, "/api/artist/albums/"):
		return "/artist/album", url.Values{"id": {strings.TrimPrefix(path, "/api/artist/albums/")}, "limit": {get("limit")}, "offset": {get("offset")}}, true
	case path == "/api/v1/artist/songs":
		return "/artist/top/song", url.Values{"id": {get("id")}}, true
	case path == "/api/v6/playlist/detail":
		return "/playlist/detail", url.Values{"id": {get("id")}}, true
	case path == "/api/v3/song/detail":
		return "/song/detail", url.Values{"ids": {brackets(get("c"))}}, true
	case path == "/api/user/playlist":
		return "/user/playlist", url.Values{"uid": {get("uid")}, "limit": {get("limit")}, "offset": {get("offset")}}, true
	case path == "/api/logout":
		return "/logout", url.Values{}, true
	}
	return "", nil, false
}

// one reads a single id out of the bracketed list 网易云's own endpoints take.
func one(ids string) string {
	ids = strings.TrimSpace(strings.TrimSuffix(strings.TrimPrefix(strings.TrimSpace(ids), "["), "]"))
	if i, _, ok := strings.Cut(ids, ","); ok {
		return strings.Trim(i, ` "`)
	}
	return strings.Trim(ids, ` "`)
}

// brackets turns the ids of a song list back into the shape /song/detail reads.
func brackets(c string) string {
	var ids []string
	for _, part := range strings.Split(c, ",") {
		part = strings.TrimSpace(strings.Trim(part, `{}[]"`))
		if part == "" {
			continue
		}
		// Each entry is a JSON object like {"id":123}; keep only the number.
		if i := strings.Index(part, "\"id\":"); i >= 0 {
			part = strings.Trim(part[i+5:], ` "}`)
		}
		if part != "" {
			ids = append(ids, part)
		}
	}
	if len(ids) == 0 {
		return c
	}
	return "[" + strings.Join(ids, ",") + "]"
}

// startQRvia begins a login against an NCM-API server, which keeps the key under "data".
func (n *Netease) startQRvia(ctx context.Context, api string) (string, error) {
	var k struct {
		Data struct {
			Unikey string `json:"unikey"`
		} `json:"data"`
	}
	if _, err := n.ncm(ctx, api, "/login/qr/key", nil, "", &k); err != nil {
		return "", err
	}
	key := k.Data.Unikey
	if key == "" {
		return "", errors.New("网易云没有给出二维码")
	}
	var c struct {
		Data struct {
			QRURL string `json:"qrurl"`
		} `json:"data"`
	}
	if _, err := n.ncm(ctx, api, "/login/qr/create", url.Values{"key": {key}}, "", &c); err != nil {
		return "", err
	}
	n.mu.Lock()
	n.key = key
	n.mu.Unlock()
	if c.Data.QRURL != "" {
		return c.Data.QRURL, nil
	}
	return "https://music.163.com/login?codekey=" + url.QueryEscape(key), nil
}

// qrVia asks an NCM-API server how a login in progress stands.
func (n *Netease) qrVia(ctx context.Context, api, key string) (string, error) {
	var r struct {
		Code   int    `json:"code"`
		Cookie string `json:"cookie"`
	}
	got, err := n.ncm(ctx, api, "/login/qr/check", url.Values{"key": {key}}, "", &r)
	if err != nil {
		return "", err
	}
	switch r.Code {
	case 801:
		return QRWaiting, nil
	case 802:
		return QRScanned, nil
	case 800:
		return QRExpired, nil
	case 803:
		return QRDone, n.signIn(ctx, keptCookie(r.Cookie+" "+got), key)
	case 8821:
		return "", refused("网易云要求额外验证，扫码登不上，请改用“粘贴凭据”")
	}
	return "", refused("网易云没有同意这次登录（" + strconv.Itoa(r.Code) + "），过一会儿再试")
}

// signIn keeps the session an NCM-API login handed back, if 网易云 agrees it is one.
func (n *Netease) signIn(ctx context.Context, cookie, key string) error {
	keep := []string{}
	for _, part := range strings.Split(cookie, ";") {
		part = strings.TrimSpace(part)
		if strings.HasPrefix(part, "MUSIC_U=") || strings.HasPrefix(part, "__csrf=") {
			keep = append(keep, part)
		}
	}
	session := strings.Join(keep, "; ")
	if !strings.Contains(session, "MUSIC_U=") {
		return refused("网易云没有给出登录凭据，请重新扫码")
	}
	a, err := n.ask(ctx, session)
	if err != nil {
		return err
	}
	if !a.Linked {
		return refused("网易云不认这个凭据，可能已过期，请重新扫码")
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.key != key {
		return ErrNoQR // cancelled, or started anew
	}
	n.key = ""
	was := n.ses
	n.ses = neteaseSession{Cookie: session, Name: a.Name, VIP: a.VIP, LinkedMS: time.Now().UnixMilli()}
	if err := n.save(); err != nil {
		n.ses = was
		return refused("登录凭据没能存下来")
	}
	return nil
}

// keptCookie picks the login cookie out of what an NCM-API answer carries.
func keptCookie(s string) string {
	var keep []string
	for _, part := range strings.Split(s, ";") {
		part = strings.TrimSpace(part)
		if strings.HasPrefix(part, "MUSIC_U=") || strings.HasPrefix(part, "__csrf=") {
			keep = append(keep, part)
		}
	}
	return strings.Join(keep, "; ")
}

// askVia tells whose session a cookie is, from an NCM-API server: it keeps the account under
// "data", where 网易云's own endpoint puts it at the top.
func (n *Netease) askVia(ctx context.Context, api, cookie string) (NeteaseAccount, error) {
	var r struct {
		Data struct {
			Code    int `json:"code"`
			Profile *struct {
				Name string `json:"nickname"`
				VIP  int    `json:"vipType"`
			} `json:"profile"`
		} `json:"data"`
	}
	if _, err := n.ncm(ctx, api, "/login/status", nil, cookie, &r); err != nil {
		return NeteaseAccount{}, err
	}
	if r.Data.Profile == nil {
		return NeteaseAccount{}, nil
	}
	return NeteaseAccount{Linked: true, Name: r.Data.Profile.Name, VIP: r.Data.Profile.VIP > 0}, nil
}
