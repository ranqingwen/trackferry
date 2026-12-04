// Package hooks sends what happens (a song played, a song not found, a voice command, a list
// read again) to addresses people give: a JSON POST signed with the address's own secret. It
// never holds up playing: events wait in a queue, and one that cannot be sent is dropped after
// three more tries.
package hooks

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

// Events there are.
const (
	SongPlayed  = "song.played"
	SongMissing = "song.missing"
	Command     = "command"
	ListSynced  = "list.synced"
	Test        = "test" // sent by hand from the settings page
)

// Kinds are the events people can choose, in the order shown.
var Kinds = []string{SongPlayed, SongMissing, Command, ListSynced}

// Header names the signature: "sha256=" and the HMAC-SHA256 of the body, in hex.
const Header = "X-TrackFerry-Signature"

// Hook is an address events go to.
type Hook struct {
	ID     string   `json:"id"`
	URL    string   `json:"url"`
	Secret string   `json:"secret"`
	Events []string `json:"events"` // empty: none
	On     bool     `json:"on"`
}

// Result is how one sending went.
type Result struct {
	AtMS   int64  `json:"at_ms"`
	Hook   string `json:"hook"`
	URL    string `json:"url"`
	Event  string `json:"event"`
	OK     bool   `json:"ok"`
	Status int    `json:"status,omitempty"`
	Error  string `json:"error,omitempty"`
	Tries  int    `json:"tries"`
}

// MaxHooks bounds the addresses.
const MaxHooks = 10

// keep is how many results are kept.
const keep = 20

// retries are the waits before the tries after the first.
var retries = []time.Duration{2 * time.Second, 10 * time.Second, 30 * time.Second}

// Service is safe for concurrent use.
type Service struct {
	File   string // where the addresses are kept, 0600
	Client *http.Client
	Log    *slog.Logger

	mu      sync.Mutex
	hooks   []Hook
	results []Result            // newest first
	queues  map[string]chan job // one per address: a slow one holds up only itself
}

type job struct {
	hook Hook
	body []byte
	kind string
}

// Load reads the addresses kept.
func (s *Service) Load() error {
	b, err := os.ReadFile(s.File)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	var hs []Hook
	if err := json.Unmarshal(b, &hs); err != nil {
		return err
	}
	s.mu.Lock()
	s.hooks = hs
	s.mu.Unlock()
	return nil
}

func (s *Service) save() error {
	b, err := json.MarshalIndent(s.hooks, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(s.File), 0o700); err != nil {
		return err
	}
	tmp := s.File + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.File)
}

// Hooks are the addresses.
func (s *Service) Hooks() []Hook {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.hooks)
}

// Results are how the last 20 sendings went, the newest first.
func (s *Service) Results() []Result {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.results)
}

func newID(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// Check says what is wrong with an address and its events.
func Check(h Hook) error {
	u, err := url.Parse(strings.TrimSpace(h.URL))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return errors.New("地址要以 http:// 或 https:// 开头")
	}
	if u.User != nil {
		return errors.New("地址里不要带用户名和密码；用签名验证请求")
	}
	if len(h.URL) > 500 {
		return errors.New("地址太长")
	}
	for _, e := range h.Events {
		if !slices.Contains(Kinds, e) {
			return fmt.Errorf("没有“%s”这种事件", e)
		}
	}
	return nil
}

// ErrNoHook is an address that is not there.
var ErrNoHook = errors.New("没有这个推送地址了")

// Put adds an address (no ID) with a secret of its own, or changes one; the secret stays.
func (s *Service) Put(h Hook) (Hook, error) {
	h.URL = strings.TrimSpace(h.URL)
	if err := Check(h); err != nil {
		return Hook{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if h.ID == "" {
		if len(s.hooks) >= MaxHooks {
			return Hook{}, fmt.Errorf("最多 %d 个地址", MaxHooks)
		}
		h.ID, h.Secret = newID(6), newID(32)
		s.hooks = append(s.hooks, h)
	} else {
		i := slices.IndexFunc(s.hooks, func(x Hook) bool { return x.ID == h.ID })
		if i < 0 {
			return Hook{}, ErrNoHook
		}
		h.Secret = s.hooks[i].Secret
		s.hooks[i] = h
	}
	return h, s.save()
}

// NewSecret gives an address a new secret.
func (s *Service) NewSecret(id string) (Hook, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	i := slices.IndexFunc(s.hooks, func(x Hook) bool { return x.ID == id })
	if i < 0 {
		return Hook{}, ErrNoHook
	}
	s.hooks[i].Secret = newID(32)
	return s.hooks[i], s.save()
}

// Delete removes an address.
func (s *Service) Delete(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := len(s.hooks)
	s.hooks = slices.DeleteFunc(s.hooks, func(x Hook) bool { return x.ID == id })
	if len(s.hooks) == n {
		return ErrNoHook
	}
	return s.save()
}

// Sign is the signature of a body.
func Sign(secret string, body []byte) string {
	m := hmac.New(sha256.New, []byte(secret))
	m.Write(body)
	return "sha256=" + hex.EncodeToString(m.Sum(nil))
}

func body(kind string, data map[string]any) []byte {
	b, _ := json.Marshal(map[string]any{"event": kind, "at": time.Now().Format(time.RFC3339), "data": data})
	return b
}

// Emit sends an event to every address that asked for it, later. It never waits.
func (s *Service) Emit(kind string, data map[string]any) {
	if s == nil {
		return
	}
	var b []byte
	for _, h := range s.Hooks() {
		if !h.On || !slices.Contains(h.Events, kind) {
			continue
		}
		if b == nil {
			b = body(kind, data)
		}
		select {
		case s.queueOf(h.ID) <- job{h, b, kind}:
		default: // the queue is full: drop rather than wait
			s.note(Result{AtMS: time.Now().UnixMilli(), Hook: h.ID, URL: h.URL, Event: kind, Error: "排队的太多，丢掉了"})
		}
	}
}

// queueOf is the queue of one address, with its own sender, made when first needed.
func (s *Service) queueOf(id string) chan job {
	s.mu.Lock()
	defer s.mu.Unlock()
	if q, ok := s.queues[id]; ok {
		return q
	}
	if s.queues == nil {
		s.queues = map[string]chan job{}
	}
	q := make(chan job, 256)
	s.queues[id] = q
	go func() {
		for j := range q {
			s.deliver(context.Background(), j, retries)
		}
	}()
	return q
}

// Try sends a test event to an address now and says how it went.
func (s *Service) Try(ctx context.Context, id string) (Result, error) {
	i := slices.IndexFunc(s.Hooks(), func(x Hook) bool { return x.ID == id })
	if i < 0 {
		return Result{}, ErrNoHook
	}
	h := s.Hooks()[i]
	return s.deliver(ctx, job{h, body(Test, map[string]any{"message": "TrackFerry 事件推送测试"}), Test}, nil), nil
}

// deliver sends one event, trying again after each of waits.
func (s *Service) deliver(ctx context.Context, j job, waits []time.Duration) Result {
	r := Result{Hook: j.hook.ID, URL: j.hook.URL, Event: j.kind}
	for {
		r.Tries++
		r.Status, r.Error = s.post(ctx, j)
		r.OK = r.Error == ""
		if r.OK || r.Tries > len(waits) {
			break
		}
		select {
		case <-ctx.Done():
			r.Error = ctx.Err().Error()
		case <-time.After(waits[r.Tries-1]):
			continue
		}
		break
	}
	r.AtMS = time.Now().UnixMilli()
	s.note(r)
	if !r.OK && s.Log != nil {
		s.Log.Warn("推送　事件没送到", "事件", j.kind, "原因", r.Error, "次数", r.Tries)
	}
	return r
}

func (s *Service) note(r Result) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.results = append([]Result{r}, s.results...)
	if len(s.results) > keep {
		s.results = s.results[:keep]
	}
}

func (s *Service) post(ctx context.Context, j job) (int, string) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, j.hook.URL, bytes.NewReader(j.body))
	if err != nil {
		return 0, "地址不对"
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "TrackFerry")
	req.Header.Set("X-TrackFerry-Event", j.kind)
	req.Header.Set(Header, Sign(j.hook.Secret, j.body))
	c := s.Client
	if c == nil {
		c = &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	}
	resp, err := c.Do(req)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err // not the address again: it may hold a token
		}
		return 0, "连不上：" + err.Error()
	}
	defer resp.Body.Close()
	io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return resp.StatusCode, fmt.Sprintf("对方回了 HTTP %d", resp.StatusCode)
	}
	return resp.StatusCode, ""
}
