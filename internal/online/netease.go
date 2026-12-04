package online

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Netease is 网易云音乐. Signed out it plays what is free in full; signed in, what the
// owner's own account may play in full. Trial clips are refused either way.
//
// API points the whole source at an NCM-API server instead — the same songs asked through
// the people's own copy of 网易云's interface, which has its own limits — and everything
// else stays as it is, the session included.
type Netease struct {
	Client *http.Client
	File   string // where the session is kept, 0600; empty: nowhere
	Base   string // endpoint override for tests

	apiMu sync.RWMutex
	api   string
	apiOn bool // whether 网易云 is asked through it; the address is kept either way

	mu  sync.Mutex
	ses neteaseSession
	key string // the QR login in progress
}

// NeteaseAPISetting is the setting an NCM-API address is kept under.
const NeteaseAPISetting = "online.netease_api"

// NeteaseAPIOnSetting says whether the kept address is in use: "0" when it is switched off,
// and the address is only what is remembered then.
const NeteaseAPIOnSetting = "online.netease_api_on"

// SetAPI points the source at an NCM-API server, like http://192.168.1.2:3000; "" is 网易云
// itself. The address is let through the guarded client while it is in use.
func (n *Netease) SetAPI(raw string) error {
	raw = strings.TrimSpace(raw)
	var u *url.URL
	if raw != "" {
		v, err := url.Parse(raw)
		if err != nil || (v.Scheme != "http" && v.Scheme != "https") || v.Host == "" {
			return errors.New("接口地址要像 http://192.168.1.2:3000 这样")
		}
		u = v
		raw = strings.TrimRight(v.Scheme+"://"+v.Host+v.Path, "/")
	}
	n.apiMu.Lock()
	old := n.api
	n.api = raw
	on := n.apiOn || raw != ""
	if raw == "" {
		on = false
	}
	n.apiOn = on
	n.apiMu.Unlock()
	if raw == old {
		return nil
	}
	if u != nil && on {
		AllowServer(HostPort(u))
	}
	if old != "" {
		if o, err := url.Parse(old); err == nil {
			ForgetServer(HostPort(o))
		}
		if raw != "" && on {
			if v, err := url.Parse(raw); err == nil {
				AllowServer(HostPort(v))
			}
		}
	}
	return nil
}

// SetAPIOn switches the kept address on or off without forgetting it: off, 网易云 is asked
// at its own interface again, and the address stays there for the next time it is wanted.
func (n *Netease) SetAPIOn(on bool) {
	n.apiMu.Lock()
	n.apiOn = on
	addr := n.api
	n.apiMu.Unlock()
	if addr == "" {
		return
	}
	u, err := url.Parse(addr)
	if err != nil {
		return
	}
	if on {
		AllowServer(HostPort(u))
	} else {
		ForgetServer(HostPort(u))
	}
}

// APIOn says whether the kept NCM-API address is the one in use.
func (n *Netease) APIOn() bool {
	n.apiMu.RLock()
	defer n.apiMu.RUnlock()
	return n.apiOn && n.api != ""
}

// APIAddress is the NCM-API address that was kept, in use or not.
func (n *Netease) APIAddress() string {
	n.apiMu.RLock()
	defer n.apiMu.RUnlock()
	return n.api
}

// APIServer is the NCM-API server in use, empty when the songs come from 网易云 itself.
func (n *Netease) APIServer() string {
	n.apiMu.RLock()
	defer n.apiMu.RUnlock()
	if !n.apiOn {
		return ""
	}
	return n.api
}

type neteaseSession struct {
	Cookie   string `json:"cookie"`
	Name     string `json:"name"`
	VIP      bool   `json:"vip"`
	LinkedMS int64  `json:"linked_ms"`
	Expired  bool   `json:"expired"`
}

// NeteaseAccount is what may be shown of the signed-in account.
type NeteaseAccount struct {
	Linked   bool   `json:"linked"`
	Name     string `json:"name,omitempty"`
	VIP      bool   `json:"vip"`
	LinkedMS int64  `json:"linked_ms,omitempty"`
	Expired  bool   `json:"expired"`
	API      string `json:"api,omitempty"`    // the NCM-API server kept, in use or not
	APIOn    bool   `json:"api_on,omitempty"` // whether it is the one being used
}

// States of a QR login.
const (
	QRWaiting = "waiting"
	QRScanned = "scanned"
	QRExpired = "expired"
	QRDone    = "done"
)

// refused is an answer to a login, in words for people.
type refused string

func (r refused) Error() string { return string(r) }

// ErrNoQR is no login in progress.
var ErrNoQR = errors.New("没有进行中的扫码登录")

// Name implements Source.
func (*Netease) Name() string { return "netease" }

// Load reads the kept session.
func (n *Netease) Load() error {
	b, err := os.ReadFile(n.File)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	return json.Unmarshal(b, &n.ses)
}

// save is called with mu held.
func (n *Netease) save() error {
	if n.File == "" {
		return nil
	}
	if n.ses.Cookie == "" {
		if err := os.Remove(n.File); !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	b, err := json.Marshal(n.ses)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(n.File), 0o700); err != nil {
		return err
	}
	tmp := n.File + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, n.File)
}

// Account tells who is signed in.
func (n *Netease) Account() NeteaseAccount {
	n.mu.Lock()
	defer n.mu.Unlock()
	s := n.ses
	a := NeteaseAccount{Linked: s.Cookie != "", Name: s.Name, VIP: s.VIP, LinkedMS: s.LinkedMS, Expired: s.Expired}
	a.API = n.APIAddress()
	a.APIOn = n.APIOn()
	return a
}

func (n *Netease) cookie() string {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.ses.Expired {
		return ""
	}
	return n.ses.Cookie
}

func (n *Netease) post(ctx context.Context, path string, form url.Values, cookie string, v any) ([]*http.Cookie, error) {
	base := n.Base
	if base == "" {
		base = "https://music.163.com"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+path, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Referer", "https://music.163.com/")
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	// The cookie goes nowhere else, and never over plain HTTP.
	client := *n.Client
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusTooManyRequests {
		return nil, ErrLimited
	}
	if resp.StatusCode != http.StatusOK {
		return nil, httpError(resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	var code struct {
		Code int `json:"code"`
	}
	if err := json.Unmarshal(b, &code); err != nil {
		return nil, err
	}
	if code.Code == 405 || code.Code == -460 || code.Code == -462 {
		return nil, ErrLimited
	}
	return resp.Cookies(), json.Unmarshal(b, v)
}

// get asks 网易云 itself with a GET, which is how its album page is read. The session goes in
// a header, never in the address.
func (n *Netease) get(ctx context.Context, path, cookie string, v any) error {
	base := n.Base
	if base == "" {
		base = "https://music.163.com"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, base+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Referer", "https://music.163.com/")
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	client := *n.Client
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusTooManyRequests {
		return ErrLimited
	}
	if resp.StatusCode != http.StatusOK {
		return httpError(resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return err
	}
	var head struct {
		Code int `json:"code"`
	}
	if err := json.Unmarshal(b, &head); err != nil {
		return err
	}
	if head.Code == 405 || head.Code == -460 || head.Code == -462 {
		return ErrLimited
	}
	return json.Unmarshal(b, v)
}

// ncm asks an NCM-API server, which answers the same songs in the same shapes. It returns the
// session in the answer, when the server puts one there (a login does).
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
		return "", unaddressed(err)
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
	return head.Cookie, json.Unmarshal(b, v)
}

// Search implements Source. Its answer says what the account at hand may play.
func (n *Netease) Search(ctx context.Context, q string) ([]Candidate, error) {
	var r struct {
		Result struct {
			Songs []struct {
				ID int64 `json:"id"`
				N  text  `json:"name"`
				Dt int64 `json:"dt"`
				Ar []struct {
					Name string `json:"name"`
				} `json:"ar"`
				Fee int `json:"fee"`
				Al  struct {
					ID   int64  `json:"id"`
					Name text   `json:"name"`
					Pic  string `json:"picUrl"`
				} `json:"al"`
				P struct {
					Pl int64 `json:"pl"`
					St int   `json:"st"`
				} `json:"privilege"`
			} `json:"songs"`
		} `json:"result"`
	}
	pn, size := pageOf(ctx)
	if api := n.APIServer(); api != "" {
		q := url.Values{"keywords": {q}, "type": {"1"}, "limit": {strconv.Itoa(size)}, "offset": {strconv.Itoa((pn - 1) * size)}}
		if _, err := n.ncm(ctx, api, "/cloudsearch", q, n.cookie(), &r); err != nil {
			return nil, err
		}
	} else {
		form := url.Values{"s": {q}, "type": {"1"}, "limit": {strconv.Itoa(size)}, "offset": {strconv.Itoa((pn - 1) * size)}}
		if _, err := n.post(ctx, "/api/cloudsearch/pc", form, n.cookie(), &r); err != nil {
			return nil, err
		}
	}
	var out []Candidate
	for _, s := range r.Result.Songs {
		var as []string
		for _, a := range s.Ar {
			as = append(as, a.Name)
		}
		c := Candidate{Source: "netease", ID: strconv.FormatInt(s.ID, 10), Title: unesc(s.N), Artist: strings.Join(as, "/"),
			Duration: time.Duration(s.Dt) * time.Millisecond, DurationMS: s.Dt, Restricted: s.P.Pl <= 0 || s.P.St < 0}
		c.Member = s.Fee != 0 && s.Fee != 8
		c.Album = unesc(s.Al.Name)
		if s.Al.ID > 0 {
			c.AlbumID = strconv.FormatInt(s.Al.ID, 10)
		}
		if s.Al.Pic != "" {
			c.Cover = CoverID(s.Al.Pic + "?param=500y500")
		}
		out = append(out, c)
	}
	return out, nil
}

const (
	neteaseURL    = "/api/song/enhance/player/url/v1"
	neteaseOldURL = "/api/song/enhance/player/url"
)

// neteaseAlbumSong is a song as an album's own page gives it: with its track number, and with
// the album's release time beside it — neither of which cloudsearch results carry.
type neteaseAlbumSong struct {
	ID  int64 `json:"id"`
	N   text  `json:"name"`
	Dt  int64 `json:"dt"`
	No  int   `json:"no"`
	Fee int   `json:"fee"`
	Ar  []struct {
		Name string `json:"name"`
	} `json:"ar"`
	Al struct {
		ID   int64  `json:"id"`
		Name text   `json:"name"`
		Pic  string `json:"picUrl"`
	} `json:"al"`
	P struct {
		Pl int64 `json:"pl"`
		St int   `json:"st"`
	} `json:"privilege"`
}

// Album implements Albuber: one album by its ID, asked at 网易云 itself or at the NCM-API
// server in use, which answers the same shape. The songs come with their track numbers, and
// the album with the time it came out — what an album page is ordered by.
func (n *Netease) Album(ctx context.Context, id string, meta bool) (Album, error) {
	if _, err := strconv.ParseInt(id, 10, 64); err != nil || id == "" {
		return Album{}, errors.New("网易云的专辑号不对")
	}
	var r struct {
		Album struct {
			ID    int64  `json:"id"`
			Name  text   `json:"name"`
			Pic   string `json:"picUrl"`
			Time  int64  `json:"publishTime"`
			Count int    `json:"size"`
			One   *struct {
				Name text `json:"name"`
			} `json:"artist"`
			Many []struct {
				Name text `json:"name"`
			} `json:"artists"`
			Songs []neteaseAlbumSong `json:"songs"`
		} `json:"album"`
		Songs []neteaseAlbumSong `json:"songs"`
	}
	var err error
	if api := n.APIServer(); api != "" {
		_, err = n.ncm(ctx, api, "/album", url.Values{"id": {id}}, n.cookie(), &r)
	} else {
		err = n.get(ctx, "/api/album/"+id, n.cookie(), &r)
	}
	if err != nil {
		return Album{}, err
	}
	songs := r.Songs
	if len(songs) == 0 {
		songs = r.Album.Songs
	}
	out := Album{Source: "netease", ID: id, Name: unesc(r.Album.Name), Year: yearOfMS(r.Album.Time)}
	if r.Album.One != nil && unesc(r.Album.One.Name) != "" {
		out.Artist = unesc(r.Album.One.Name)
	} else {
		for _, a := range r.Album.Many {
			if s := unesc(a.Name); s != "" {
				out.Artist = s
				break
			}
		}
	}
	if r.Album.Pic != "" {
		out.Cover = CoverID(r.Album.Pic + "?param=500y500")
	}
	if r.Album.Count > 0 {
		out.Count = r.Album.Count
	} else {
		out.Count = len(songs)
	}
	if meta {
		return out, nil
	}
	for i, s := range songs {
		var as []string
		for _, a := range s.Ar {
			as = append(as, a.Name)
		}
		track := s.No
		if track <= 0 {
			track = i + 1 // the album lists them in their order: that is the number
		}
		c := Candidate{Source: "netease", ID: strconv.FormatInt(s.ID, 10), Title: unesc(s.N),
			Artist: strings.Join(as, "/"), Album: unesc(s.Al.Name), AlbumID: id, Track: track,
			Year: out.Year, Duration: time.Duration(s.Dt) * time.Millisecond, DurationMS: s.Dt}
		switch {
		case s.P.Pl != 0 || s.P.St != 0:
			c.Restricted = s.P.Pl <= 0 || s.P.St < 0
			c.Member = s.Fee != 0 && s.Fee != 8
		default:
			c.Restricted = s.Fee != 0 && s.Fee != 8 && s.Fee != 4
			c.Member = c.Restricted
		}
		if s.Al.Pic != "" {
			c.Cover = CoverID(s.Al.Pic + "?param=500y500")
		}
		if out.Artist != "" && c.Artist == "" {
			c.Artist = out.Artist
		}
		out.Songs = append(out.Songs, c)
	}
	if out.Count == 0 {
		out.Count = len(out.Songs)
	}
	if len(out.Songs) > 0 && out.Cover == "" {
		out.Cover = out.Songs[0].Cover
	}
	return out, nil
}

// yearOfMS is the year a platform's millisecond time falls in; 0 when it names none.
func yearOfMS(ms int64) int {
	if ms <= 0 {
		return 0
	}
	return time.UnixMilli(ms).Year()
}

// Resolve implements Source. A browser's session alone gets addresses that the CDN answers
// with 403 and a web page; as the desktop client's the same session gets good ones.
func (n *Netease) Resolve(ctx context.Context, c Candidate) (string, error) {
	cookie := n.cookie()
	if cookie != "" {
		cookie += "; os=pc"
	}
	u, err := n.songURL(ctx, neteaseURL, cookie, c)
	if errors.Is(err, ErrNoAudio) {
		if u, err := n.songURL(ctx, neteaseOldURL, cookie, c); err == nil {
			return u, nil
		}
	}
	return u, err
}

// ResolveFree asks as somebody who is not signed in: what everybody may hear needs no session.
func (n *Netease) ResolveFree(ctx context.Context, c Candidate) (string, error) {
	if n.cookie() == "" {
		return "", ErrNoAudio
	}
	return n.songURL(ctx, neteaseURL, "", c)
}

func (n *Netease) songURL(ctx context.Context, path, cookie string, c Candidate) (string, error) {
	var r struct {
		Data []struct {
			URL   string          `json:"url"`
			Code  int             `json:"code"`
			Type  string          `json:"type"`
			Trial json.RawMessage `json:"freeTrialInfo"`
		} `json:"data"`
	}
	level, br := "exhigh", "320000"
	if QualityOf(ctx) == Standard {
		level, br = "standard", "128000"
	}
	if api := n.APIServer(); api != "" {
		// The older endpoint asks for a bit rate where the newer one asks for a level.
		var q url.Values
		if path == neteaseOldURL {
			q = url.Values{"id": {c.ID}, "br": {br}}
			path = "/song/url"
		} else {
			q = url.Values{"id": {c.ID}, "level": {level}}
			path = "/song/url/v1"
		}
		if _, err := n.ncm(ctx, api, path, q, cookie, &r); err != nil {
			return "", err
		}
	} else {
		form := url.Values{"ids": {"[" + c.ID + "]"}, "level": {level}, "encodeType": {"mp3"}, "br": {br}}
		if _, err := n.post(ctx, path, form, cookie, &r); err != nil {
			return "", err
		}
	}
	if len(r.Data) == 0 {
		return "", fmt.Errorf("%w（没有数据）", ErrNoAudio)
	}
	d := r.Data[0]
	switch {
	case len(d.Trial) > 0 && string(d.Trial) != "null":
		return "", ErrTrial
	case d.URL == "" && d.Code == 404:
		return "", fmt.Errorf("%w（代码 404）", ErrNoAudio)
	case d.URL == "":
		return "", fmt.Errorf("%w（代码 %d）", ErrRestricted, d.Code)
	case d.Type != "" && !strings.EqualFold(d.Type, "mp3"):
		return "", fmt.Errorf("%w（格式 %.8q）", ErrNoAudio, d.Type)
	}
	return d.URL, nil
}

// StartQR begins a login and returns what the code says.
func (n *Netease) StartQR(ctx context.Context) (string, error) {
	if api := n.APIServer(); api != "" {
		return n.startQRvia(ctx, api)
	}
	var r struct {
		Key string `json:"unikey"`
	}
	if _, err := n.post(ctx, "/api/login/qrcode/unikey", url.Values{"type": {"3"}}, "", &r); err != nil {
		return "", err
	}
	if r.Key == "" {
		return "", errors.New("网易云没有给出二维码")
	}
	n.mu.Lock()
	n.key = r.Key
	n.mu.Unlock()
	return "https://music.163.com/login?codekey=" + url.QueryEscape(r.Key), nil
}

// startQRvia begins a login on an NCM-API server, which makes the code itself.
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

// QR asks how the login in progress stands, and signs in when it is done.
func (n *Netease) QR(ctx context.Context) (string, error) {
	n.mu.Lock()
	key := n.key
	n.mu.Unlock()
	if key == "" {
		return "", ErrNoQR
	}
	var r struct {
		Code   int    `json:"code"`
		Cookie string `json:"cookie"` // a server that keeps the session itself answers with it here
	}
	var got []*http.Cookie
	var err error
	if api := n.APIServer(); api != "" {
		_, err = n.ncm(ctx, api, "/login/qr/check", url.Values{"key": {key}}, "", &r)
	} else {
		got, err = n.post(ctx, "/api/login/qrcode/client/login", url.Values{"key": {key}, "type": {"3"}}, "", &r)
	}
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
	case 8821:
		return "", refused("网易云要求额外验证，扫码登不上，请改用“粘贴凭据”")
	default:
		return "", refused("网易云没有同意这次登录（" + strconv.Itoa(r.Code) + "），过一会儿再试")
	}
	cookie := keptCookie(r.Cookie)
	if cookie == "" {
		var keep []string
		for _, c := range got {
			if (c.Name == "MUSIC_U" || c.Name == "__csrf") && c.Value != "" {
				keep = append(keep, c.Name+"="+c.Value)
			}
		}
		cookie = strings.Join(keep, "; ")
	}
	if !strings.Contains(cookie, "MUSIC_U=") {
		return "", refused("网易云没有给出登录凭据，请重新扫码")
	}
	n.mu.Lock()
	if n.key != key { // cancelled, or started anew
		n.mu.Unlock()
		return "", ErrNoQR
	}
	n.key = ""
	n.ses = neteaseSession{Cookie: cookie, LinkedMS: time.Now().UnixMilli()}
	err = n.save()
	n.mu.Unlock()
	if err != nil {
		return "", refused("登录凭据没能存下来")
	}
	n.Check(ctx)
	return QRDone, nil
}

var (
	musicU = regexp.MustCompile(`(?:^|[;\s])MUSIC_U=([A-Za-z0-9%._~+/=-]{32,})(?:$|[;\s])`)
	csrf   = regexp.MustCompile(`(?:^|[;\s])__csrf=([A-Za-z0-9]{1,128})(?:$|[;\s])`)
	bare   = regexp.MustCompile(`^[A-Za-z0-9%._~+/-]{32,}$`)
)

// keptCookie is the part of a cookie header worth keeping: the login, and the csrf it pairs with.
func keptCookie(header string) string {
	var keep []string
	if m := musicU.FindStringSubmatch(header); m != nil {
		keep = append(keep, "MUSIC_U="+m[1])
	}
	if c := csrf.FindStringSubmatch(header); c != nil {
		keep = append(keep, "__csrf="+c[1])
	}
	return strings.Join(keep, "; ")
}

// SignIn takes the session of a browser that is signed in: the value of MUSIC_U, or a cookie
// header with it. It is kept only if 网易云 knows it.
func (n *Netease) SignIn(ctx context.Context, text string) error {
	text = strings.TrimSpace(text)
	if bare.MatchString(text) {
		text = "MUSIC_U=" + text
	}
	m := musicU.FindStringSubmatch(text)
	if m == nil || len(m[1]) > 2048 {
		return refused("没有找到 MUSIC_U，请只复制它的值")
	}
	cookie := "MUSIC_U=" + m[1]
	if c := csrf.FindStringSubmatch(text); c != nil {
		cookie += "; __csrf=" + c[1]
	}
	a, err := n.ask(ctx, cookie)
	if err != nil {
		return err
	}
	if !a.Linked {
		return refused("网易云不认这个凭据，可能已过期，请重新登录后再复制")
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	was := n.ses
	n.ses = neteaseSession{Cookie: cookie, Name: a.Name, VIP: a.VIP, LinkedMS: time.Now().UnixMilli()}
	if err := n.save(); err != nil {
		n.ses = was
		return refused("登录凭据没能存下来")
	}
	n.key = ""
	return nil
}

// ask tells whose session a cookie is; not linked: nobody's.
func (n *Netease) ask(ctx context.Context, cookie string) (NeteaseAccount, error) {
	if api := n.APIServer(); api != "" {
		var r struct {
			Code int `json:"code"`
			Data struct {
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
	var r struct {
		Code    int `json:"code"`
		Profile *struct {
			Name string `json:"nickname"`
			VIP  int    `json:"vipType"`
		} `json:"profile"`
	}
	if _, err := n.post(ctx, "/api/nuser/account/get", url.Values{}, cookie, &r); err != nil {
		return NeteaseAccount{}, err
	}
	if r.Code != 200 && r.Code != 301 {
		return NeteaseAccount{}, errors.New("网易云返回了看不懂的内容")
	}
	if r.Profile == nil {
		return NeteaseAccount{}, nil
	}
	return NeteaseAccount{Linked: true, Name: r.Profile.Name, VIP: r.Profile.VIP > 0}, nil
}

// CancelQR drops the login in progress.
func (n *Netease) CancelQR() {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.key = ""
}

// Check asks whether the session still holds, and for whom.
func (n *Netease) Check(ctx context.Context) error {
	n.mu.Lock()
	cookie := n.ses.Cookie
	n.mu.Unlock()
	if cookie == "" {
		return nil
	}
	a, err := n.ask(ctx, cookie)
	if err != nil {
		return err
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.ses.Cookie != cookie {
		return nil
	}
	n.ses.Expired = !a.Linked
	if a.Linked {
		n.ses.Name, n.ses.VIP = a.Name, a.VIP
	}
	return n.save()
}

// Run checks the session now and twice a day.
func (n *Netease) Run(ctx context.Context) {
	for {
		c, cancel := context.WithTimeout(ctx, 15*time.Second)
		n.Check(c) // offline: as before
		cancel()
		select {
		case <-ctx.Done():
			return
		case <-time.After(12 * time.Hour):
		}
	}
}

// Logout forgets the session here, and ends it there if that can be done.
func (n *Netease) Logout(ctx context.Context) error {
	n.mu.Lock()
	cookie := n.ses.Cookie
	n.ses, n.key = neteaseSession{}, ""
	err := n.save()
	n.mu.Unlock()
	if cookie != "" {
		var r struct{}
		if api := n.APIServer(); api != "" {
			n.ncm(ctx, api, "/logout", nil, cookie, &r)
		} else {
			n.post(ctx, "/api/logout", url.Values{}, cookie, &r)
		}
	}
	return err
}
