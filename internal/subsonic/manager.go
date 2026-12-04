package subsonic

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"trackferry/internal/online"
)

// MaxServers bounds how many servers can be added.
const MaxServers = 8

// MaxName bounds a server's name.
const MaxName = 24

// Server is one server as kept on disk, in the private directory only. A server that takes
// tokens keeps a token made once from the password (Salt, Token), not the password; only one
// that refuses them keeps the password itself, as it must sign in with it.
type Server struct {
	ID            string `json:"id"`
	Name          string `json:"name"`
	URL           string `json:"url"`
	User          string `json:"user"`
	Password      string `json:"password,omitempty"`
	Salt          string `json:"salt,omitempty"`
	Token         string `json:"token,omitempty"`
	Type          string `json:"type,omitempty"`
	ServerVersion string `json:"server_version,omitempty"`
	AddedMS       int64  `json:"added_ms"`
	Keep          bool   `json:"keep,omitempty"` // its songs heard are kept here, as the platforms' are
}

// View is a server as the pages see it: never the password.
type View struct {
	ID            string `json:"id"`
	Source        string `json:"source"` // its name among the online platforms
	Name          string `json:"name"`
	URL           string `json:"url"`
	User          string `json:"user"`
	Type          string `json:"type,omitempty"`
	ServerVersion string `json:"server_version,omitempty"`
	AddedMS       int64  `json:"added_ms"`
	Password      bool   `json:"password"` // the password itself is kept: the server takes no tokens
	Keep          bool   `json:"keep"`     // its songs heard are kept here, as the platforms' are
}

func (s Server) view() View {
	return View{ID: s.ID, Source: Prefix + s.ID, Name: s.Name, URL: s.URL, User: s.User, Type: s.Type, ServerVersion: s.ServerVersion, AddedMS: s.AddedMS, Password: s.Password != "", Keep: s.Keep}
}

// Draft is what the form sends. An empty password keeps what is kept: the password or the token.
type Draft struct {
	Name     string `json:"name"`
	URL      string `json:"url"`
	User     string `json:"user"`
	Password string `json:"password"`

	salt, token string // kept, when the password was not typed again
}

// signIn is how a draft signs in: with the password typed or kept, else with the token kept.
func (d Draft) signIn(u *url.URL) *Client {
	h := online.ServerClient(online.HostPort(u))
	if d.Password == "" && d.token != "" {
		return TokenClient(u, d.User, d.salt, d.token, h)
	}
	return NewClient(u, d.User, d.Password, h)
}

// Steps of a try, in order.
const (
	StepAddress = "address"
	StepConnect = "connect"
	StepSignIn  = "signin"
	StepLibrary = "library"
	StepSearch  = "search"
)

// Step is one stage of a try.
type Step struct {
	Name   string `json:"name"`
	OK     bool   `json:"ok"`
	Detail string `json:"detail,omitempty"`
	MS     int64  `json:"ms"`
}

// Sample is a song the server offered when tried: proof that it plays.
type Sample struct {
	Title  string `json:"title"`
	Artist string `json:"artist"`
	Album  string `json:"album,omitempty"`
	Note   string `json:"note,omitempty"`
}

// Report is how a try went. OK: it can be added.
type Report struct {
	OK      bool     `json:"ok"`
	Base    string   `json:"base,omitempty"`
	Name    string   `json:"name,omitempty"` // what it would be called, when no name was given
	Info    *Info    `json:"info,omitempty"`
	Steps   []Step   `json:"steps"`
	Samples []Sample `json:"samples"`
	Error   string   `json:"error,omitempty"`
}

// Errors of the list itself.
var (
	ErrNoServer = errors.New("没有这台服务器了")
	ErrTooMany  = errors.New("最多加 8 台服务器")
	ErrTwice    = errors.New("这台服务器的这个账号已经加过了")
	ErrNoUser   = errors.New("要填用户名")
	ErrNoPass   = errors.New("要填密码")
	ErrFailed   = errors.New("试过了，连不上")
)

// Manager keeps the servers and makes each one an online platform. Safe for concurrent use.
type Manager struct {
	path   string
	online *online.Service

	mu   sync.Mutex
	list []Server
	http *http.Client // shared by every server, made once: each its own would keep its own connections
}

// Open reads the servers from path and adds each to svc.
func Open(path string, svc *online.Service) (*Manager, error) {
	m := &Manager{path: path, online: svc}
	raw, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return m, nil
	}
	if err != nil {
		return m, err
	}
	if err := json.Unmarshal(raw, &m.list); err != nil {
		return m, err
	}
	for _, s := range m.list {
		m.attach(s)
	}
	return m, nil
}

// Servers are the servers, in the order they were added.
func (m *Manager) Servers() []View {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]View, 0, len(m.list))
	for _, s := range m.list {
		out = append(out, s.view())
	}
	return out
}

func (m *Manager) find(id string) (int, bool) {
	for i, s := range m.list {
		if s.ID == id {
			return i, true
		}
	}
	return -1, false
}

func client(s Server) (*Client, error) {
	u, err := Base(s.URL)
	if err != nil {
		return nil, err
	}
	return Draft{User: s.User, Password: s.Password, salt: s.Salt, token: s.Token}.signIn(u), nil
}

// attach makes s an online platform, its address reachable.
// attach reports whether s could be added; when not, nothing was allowed.
func (m *Manager) attach(s Server) bool {
	c, err := client(s)
	if err != nil {
		return false
	}
	online.AllowServer(online.HostPort(c.base))
	if m.http == nil {
		m.http = online.Client() // it reaches the server now, as it fetches the songs
	}
	c.http = m.http
	m.online.Put(&Source{c: c, name: Prefix + s.ID, label: s.Name, brand: s.Type})
	return true
}

// replace puts s in the place of old: the new address is allowed before the old one is
// forgotten, and the old stays when the new cannot be added.
func (m *Manager) replace(old, s Server) {
	if m.attach(s) {
		forget(old)
	}
}

func (m *Manager) detach(s Server) {
	m.online.Drop(Prefix + s.ID)
	forget(s)
}

// forget closes the way to s's address. attach again with the same ID keeps its switch.
func forget(s Server) {
	if u, err := Base(s.URL); err == nil {
		online.ForgetServer(online.HostPort(u))
	}
}

// fill completes a draft from the kept server: the password not typed again.
func (m *Manager) fill(id string, d Draft) (Draft, error) {
	d.Name, d.URL, d.User = strings.TrimSpace(d.Name), strings.TrimSpace(d.URL), strings.TrimSpace(d.User)
	if id != "" && d.Password == "" {
		m.mu.Lock()
		i, ok := m.find(id)
		if ok {
			d.Password, d.salt, d.token = m.list[i].Password, m.list[i].Salt, m.list[i].Token
		}
		m.mu.Unlock()
		if !ok {
			return d, ErrNoServer
		}
	}
	return d, nil
}

// Try asks the server as the form says, step by step, and saves nothing. id names the kept
// server whose password stands when none is typed.
func (m *Manager) Try(ctx context.Context, id string, d Draft) Report {
	d, err := m.fill(id, d)
	if err != nil {
		return Report{Steps: []Step{}, Samples: []Sample{}, Error: err.Error()}
	}
	return try(ctx, d)
}

func try(ctx context.Context, d Draft) Report {
	r := Report{Steps: []Step{}, Samples: []Sample{}}
	fail := func(step string, err error, start time.Time) Report {
		r.Steps = append(r.Steps, Step{Name: step, Detail: err.Error(), MS: time.Since(start).Milliseconds()})
		r.Error = err.Error()
		return r
	}
	start := time.Now()
	u, err := Base(d.URL)
	if err != nil {
		return fail(StepAddress, err, start)
	}
	r.Base = u.String()
	r.Steps = append(r.Steps, Step{Name: StepAddress, OK: true, Detail: u.Host})
	switch {
	case d.User == "":
		return fail(StepSignIn, ErrNoUser, start)
	case d.Password == "" && d.token == "":
		return fail(StepSignIn, ErrNoPass, start)
	}
	c := d.signIn(u)
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()

	start = time.Now()
	pctx, done := context.WithTimeout(ctx, 5*time.Second)
	info, err := c.Ping(pctx)
	done()
	took := time.Since(start).Milliseconds()
	switch {
	case errors.Is(err, ErrSignIn):
		r.Steps = append(r.Steps, Step{Name: StepConnect, OK: true, Detail: "是 Subsonic 接口", MS: took})
		return fail(StepSignIn, err, start)
	case err != nil:
		return fail(StepConnect, err, start)
	}
	r.Info = &info
	r.Steps = append(r.Steps, Step{Name: StepConnect, OK: true, Detail: describe(info), MS: took})
	signin := "用令牌登录，密码不保存"
	if !info.Token {
		signin = "服务器不收令牌，只能保存密码、用它登录"
	}
	r.Steps = append(r.Steps, Step{Name: StepSignIn, OK: true, Detail: signin, MS: took})

	start = time.Now()
	n, scanning, counted := c.Count(ctx)
	info.Songs, info.Scanning = n, scanning
	lib := "服务器没有说有多少首"
	switch {
	case counted && scanning:
		lib = "正在扫描，已有 " + thousands(n) + " 首"
	case counted:
		lib = thousands(n) + " 首"
	}
	r.Steps = append(r.Steps, Step{Name: StepLibrary, OK: true, Detail: lib, MS: time.Since(start).Milliseconds()})

	start = time.Now()
	songs, err := c.Search(ctx, "", 4, 0)
	if err != nil {
		return fail(StepSearch, err, start)
	}
	for _, s := range songs {
		if s.Title != "" && !s.IsLocal && len(r.Samples) < 3 {
			r.Samples = append(r.Samples, Sample{Title: s.Title, Artist: s.Artist, Album: s.Album, Note: note(s)})
		}
	}
	found := "搜索能用"
	if len(r.Samples) == 0 {
		found = "搜索能用，空着搜没给歌，按歌名搜时才有"
	}
	r.Steps = append(r.Steps, Step{Name: StepSearch, OK: true, Detail: found, MS: time.Since(start).Milliseconds()})
	r.OK = true
	r.Name = defaultName(info, u.Hostname())
	return r
}

func describe(i Info) string {
	parts := []string{}
	if t := typeName(i.Type); t != "" {
		parts = append(parts, strings.TrimSpace(t+" "+i.ServerVersion))
	}
	parts = append(parts, "接口 "+i.API)
	if i.OpenSubsonic {
		parts = append(parts, "OpenSubsonic")
	}
	return strings.Join(parts, " · ")
}

// typeName is how a server's kind is written.
func typeName(t string) string {
	known := map[string]string{"navidrome": "Navidrome", "gonic": "Gonic", "airsonic": "Airsonic", "airsonic-advanced": "Airsonic-Advanced",
		"funkwhale": "Funkwhale", "lms": "LMS", "ampache": "Ampache", "subsonic": "Subsonic", "supysonic": "Supysonic", "nextcloud music": "Nextcloud Music"}
	if n, ok := known[strings.ToLower(t)]; ok {
		return n
	}
	return t
}

func defaultName(i Info, host string) string {
	if t := typeName(i.Type); t != "" {
		return cut(t)
	}
	return cut(host)
}

func cut(s string) string {
	s = strings.TrimSpace(s)
	for utf8.RuneCountInString(s) > MaxName {
		_, n := utf8.DecodeLastRuneInString(s)
		s = s[:len(s)-n]
	}
	return s
}

func thousands(n int64) string {
	d := strconv.FormatInt(n, 10)
	var b strings.Builder
	for i := range len(d) {
		if i > 0 && (len(d)-i)%3 == 0 {
			b.WriteByte(',')
		}
		b.WriteByte(d[i])
	}
	return b.String()
}

// Save tries the server and, when it answers, adds it (id empty) or changes the kept one.
// The report says how the try went either way.
func (m *Manager) Save(ctx context.Context, id string, d Draft) (View, Report, error) {
	if v, ok, err := m.rename(id, d); ok || err != nil {
		return v, Report{OK: err == nil, Steps: []Step{}, Samples: []Sample{}}, err
	}
	d, err := m.fill(id, d)
	if err != nil {
		return View{}, Report{Steps: []Step{}, Samples: []Sample{}, Error: err.Error()}, err
	}
	r := try(ctx, d)
	if !r.OK {
		return View{}, r, ErrFailed
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, s := range m.list {
		if s.ID != id && strings.EqualFold(s.URL, r.Base) && s.User == d.User {
			return View{}, r, ErrTwice
		}
	}
	name := cut(d.Name)
	if name == "" {
		name = r.Name
	}
	s := Server{Name: name, URL: r.Base, User: d.User, Type: r.Info.Type, ServerVersion: r.Info.ServerVersion}
	switch {
	case d.Password == "": // not typed again: what was kept still signs in
		s.Password, s.Salt, s.Token = "", d.salt, d.token
	case r.Info.Token:
		s.Salt, s.Token = Token(d.Password)
	default:
		s.Password = d.Password
	}
	list := append([]Server(nil), m.list...)
	if id == "" {
		if len(list) >= MaxServers {
			return View{}, r, ErrTooMany
		}
		s.ID, s.AddedMS = newID(), time.Now().UnixMilli()
		list = append(list, s)
	} else {
		i, ok := m.find(id)
		if !ok {
			return View{}, r, ErrNoServer
		}
		s.ID, s.AddedMS, s.Keep = id, list[i].AddedMS, list[i].Keep
		list[i] = s
	}
	if err := m.write(list); err != nil {
		return View{}, r, err
	}
	if i, ok := m.find(s.ID); ok {
		m.replace(m.list[i], s)
	} else {
		m.attach(s)
	}
	m.list = list
	return s.view(), r, nil
}

// rename changes only the name of a kept server, when nothing else changes: the server
// need not answer for that. ok: it was only that.
func (m *Manager) rename(id string, d Draft) (View, bool, error) {
	if id == "" || d.Password != "" {
		return View{}, false, nil
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	i, ok := m.find(id)
	if !ok {
		return View{}, false, ErrNoServer
	}
	s := m.list[i]
	u, err := Base(d.URL)
	if err != nil || !strings.EqualFold(u.String(), s.URL) || strings.TrimSpace(d.User) != s.User {
		return View{}, false, nil
	}
	if name := cut(d.Name); name != "" {
		s.Name = name
	}
	list := append([]Server(nil), m.list...)
	list[i] = s
	if err := m.write(list); err != nil {
		return View{}, true, err
	}
	m.replace(m.list[i], s)
	m.list = list
	return s.view(), true, nil
}

// Keeps reports whether the songs heard from the server named source (subsonic-<id>) are kept
// here, as the platforms' are. Off by default: the server is at hand already.
func (m *Manager) Keeps(source string) bool {
	id, ok := strings.CutPrefix(source, Prefix)
	if !ok {
		return false
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	i, found := m.find(id)
	return found && m.list[i].Keep
}

// SetKeep turns keeping a server's songs here on or off. What was kept stays until the cache
// lets it go.
func (m *Manager) SetKeep(id string, on bool) (View, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	i, ok := m.find(id)
	if !ok {
		return View{}, ErrNoServer
	}
	list := append([]Server(nil), m.list...)
	list[i].Keep = on
	if err := m.write(list); err != nil {
		return View{}, err
	}
	m.list = list
	return list[i].view(), nil
}

// Delete forgets a server and its password.
func (m *Manager) Delete(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	i, ok := m.find(id)
	if !ok {
		return ErrNoServer
	}
	list := append(append([]Server(nil), m.list[:i]...), m.list[i+1:]...)
	if err := m.write(list); err != nil {
		return err
	}
	m.detach(m.list[i])
	m.list = list
	return nil
}

// write keeps the list on disk, readable by this program only.
func (m *Manager) write(list []Server) error {
	raw, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(m.path), 0o700); err != nil {
		return err
	}
	tmp := m.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, m.path)
}

func newID() string {
	b := make([]byte, 4)
	rand.Read(b)
	return hex.EncodeToString(b)
}
