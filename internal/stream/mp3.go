package stream

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
)

// Lossless is whether a file of this extension is converted for speakers that ask for MP3.
// Not .m4a: it is AAC as often as ALAC, and AAC to MP3 only loses.
func Lossless(ext string) bool {
	switch strings.ToLower(ext) {
	case ".flac", ".wav", ".ape", ".aiff", ".aif", ".wv", ".dsf", ".dff":
		return true
	}
	return false
}

// Lossless reports whether the handle serves a lossless original.
func (h *Handle) Lossless() bool {
	it := h.it
	return it != nil && it.ctype != "audio/mpeg" && (strings.Contains(it.ctype, "flac") || strings.Contains(it.ctype, "wav") || Lossless(filepath.Ext(it.path)))
}

// ErrNotLossless means the song is played as it is: there is nothing to convert.
var ErrNotLossless = errors.New("not a lossless file")

// FindFFmpeg returns the ffmpeg to use: the configured one, else the one on PATH, else "".
func FindFFmpeg(configured string) string {
	if configured != "" {
		if p, err := exec.LookPath(configured); err == nil {
			return p
		}
		return ""
	}
	p, _ := exec.LookPath("ffmpeg")
	return p
}

// MP3 converts lossless songs to 320 kbps MP3 with ffmpeg, whole, and keeps the results in
// a directory of bounded size. A conversion that fails leaves nothing behind.
type MP3 struct {
	FFmpeg string // path of the ffmpeg binary
	Dir    string
	Cap    int64         // bytes the directory may hold when no Grew is set; the least recently used go first
	Grew   func()        // set: the shared limit of every cache holds the directory, not Cap
	Limit  time.Duration // longest a conversion may take

	mu      sync.Mutex
	running map[string]*conversion
	slot    chan struct{} // one ffmpeg at a time: a small NAS is not to be swamped
}

type conversion struct {
	done chan struct{}
	path string
	err  error
}

// NewMP3 prepares the converter; dir is created when needed.
func NewMP3(ffmpeg, dir string, capBytes int64) *MP3 {
	return &MP3{FFmpeg: ffmpeg, Dir: dir, Cap: capBytes, Limit: 3 * time.Minute, running: map[string]*conversion{}, slot: make(chan struct{}, 1)}
}

// Cached returns the converted file of key when there is one.
func (m *MP3) Cached(key string) (string, bool) {
	p := m.pathOf(key)
	if fi, err := os.Stat(p); err == nil && fi.Size() > 0 {
		now := time.Now()
		os.Chtimes(p, now, now) // recently used: kept longest
		return p, true
	}
	return "", false
}

func (m *MP3) pathOf(key string) string {
	sum := sha256.Sum256([]byte(key))
	return filepath.Join(m.Dir, hex.EncodeToString(sum[:16])+".mp3")
}

// ErrNoConverter means nothing here can convert the song: no ffmpeg, and it is not one 飞牛
// converts. It is played as it is.
var ErrNoConverter = errors.New("没有能转这首歌的：没有 ffmpeg")

// Rates are the bit rates a song can be converted to. Speakers get the first; a browser on a
// slow connection may ask for less.
var Rates = []int{320, 192, 128}

// Rate reports whether kbps is one of Rates.
func Rate(kbps int) bool { return slices.Contains(Rates, kbps) }

// variant is the cache key of a song's copy at kbps; 320 keeps the key it always had.
func variant(key string, kbps int) string {
	if kbps == Rates[0] {
		return key
	}
	return fmt.Sprintf("%s@%dk", key, kbps)
}

// Convert returns the MP3 of key, converting it with ffmpeg first. in is a file path, or "-"
// with body carrying the source (it is closed). Callers asking for the same key share one
// conversion.
func (m *MP3) Convert(ctx context.Context, key, in string, body io.ReadCloser) (string, error) {
	return m.ConvertAt(ctx, key, in, body, Rates[0])
}

// ConvertAt is Convert at kbps, one of Rates; key names the copy at that rate.
func (m *MP3) ConvertAt(ctx context.Context, key, in string, body io.ReadCloser, kbps int) (string, error) {
	if m.FFmpeg == "" {
		if body != nil {
			body.Close()
		}
		return "", ErrNoConverter
	}
	return m.Make(ctx, key, func(ctx context.Context, tmp string) error {
		b := body
		if b != nil {
			defer b.Close()
		}
		return m.ffmpeg(ctx, in, cmdStdin(in, b), tmp, kbps)
	}, func() {
		if body != nil {
			body.Close()
		}
	})
}

func cmdStdin(in string, body io.ReadCloser) io.Reader {
	if in == "-" && body != nil {
		return body
	}
	return nil
}

// Make returns the MP3 of key, made by fill first: fill writes the whole file to tmp within
// the time it is given. unused, when set, runs when fill will not: the file was there, or
// another caller is making it. Callers asking for the same key share one making.
func (m *MP3) Make(ctx context.Context, key string, fill func(ctx context.Context, tmp string) error, unused func()) (string, error) {
	if unused == nil {
		unused = func() {}
	}
	if p, ok := m.Cached(key); ok {
		unused()
		return p, nil
	}
	m.mu.Lock()
	c, ok := m.running[key]
	if !ok {
		c = &conversion{done: make(chan struct{})}
		m.running[key] = c
		go func() {
			c.path, c.err = m.make(key, fill)
			m.mu.Lock()
			delete(m.running, key)
			m.mu.Unlock()
			close(c.done)
		}()
	} else {
		unused()
	}
	m.mu.Unlock()
	select {
	case <-c.done:
		return c.path, c.err
	case <-ctx.Done():
		return "", ctx.Err() // the conversion goes on and is kept for the next time
	}
}

func (m *MP3) make(key string, fill func(ctx context.Context, tmp string) error) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), m.Limit)
	defer cancel()
	if err := os.MkdirAll(m.Dir, 0o755); err != nil {
		return "", err
	}
	out := m.pathOf(key)
	tmp := out + ".part"
	os.Remove(tmp)
	if err := fill(ctx, tmp); err != nil {
		os.Remove(tmp)
		if ctx.Err() != nil {
			return "", fmt.Errorf("转码超过 %d 秒", int(m.Limit.Seconds()))
		}
		return "", err
	}
	if fi, err := os.Stat(tmp); err != nil || fi.Size() == 0 {
		os.Remove(tmp)
		return "", errors.New("转码没有输出")
	}
	if err := os.Rename(tmp, out); err != nil {
		os.Remove(tmp)
		return "", err
	}
	if m.Grew != nil {
		m.Grew()
	} else {
		m.trim(out)
	}
	return out, nil
}

// ffmpeg converts in (a path, or "-" for stdin) to tmp at kbps.
func (m *MP3) ffmpeg(ctx context.Context, in string, stdin io.Reader, tmp string, kbps int) error {
	select {
	case m.slot <- struct{}{}:
		defer func() { <-m.slot }()
	case <-ctx.Done():
		return errors.New("转码排队超时")
	}
	// 44.1 kHz stereo at a constant rate: every speaker plays it and a start in the middle
	// is exact. No tags and no cover: some firmware chokes on a large ID3 block.
	cmd := exec.CommandContext(ctx, m.FFmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
		"-i", in, "-map", "0:a:0", "-vn", "-map_metadata", "-1", "-ac", "2", "-ar", "44100",
		"-c:a", "libmp3lame", "-b:a", fmt.Sprintf("%dk", kbps), "-id3v2_version", "0", "-write_id3v1", "0", "-f", "mp3", tmp)
	if stdin != nil {
		cmd.Stdin = stdin
	}
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if len(msg) > 200 {
			msg = msg[len(msg)-200:]
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return fmt.Errorf("ffmpeg 失败：%v %s", err, msg)
	}
	return nil
}

// trim deletes the least recently used files until the directory fits its cap, never keep.
func (m *MP3) trim(keep string) {
	entries, err := os.ReadDir(m.Dir)
	if err != nil {
		return
	}
	type file struct {
		path string
		size int64
		at   time.Time
	}
	var files []file
	var total int64
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".mp3") {
			continue
		}
		fi, err := e.Info()
		if err != nil {
			continue
		}
		files = append(files, file{filepath.Join(m.Dir, e.Name()), fi.Size(), fi.ModTime()})
		total += fi.Size()
	}
	sort.Slice(files, func(i, j int) bool { return files[i].at.Before(files[j].at) })
	for _, f := range files {
		if total <= m.Cap {
			break
		}
		if f.path == keep {
			continue
		}
		if os.Remove(f.path) == nil {
			total -= f.size
		}
	}
}

// SongMP3 registers a lossless library song as MP3, converting it first (or taking the
// converted file from before). ErrNotLossless: the song needs no converting.
func (s *Server) SongMP3(ctx context.Context, rel, label string, d time.Duration) (*Handle, error) {
	if err := s.Ready(); err != nil {
		return nil, err
	}
	out, err := s.mp3Of(ctx, rel)
	if err != nil {
		return nil, err
	}
	if label == "" {
		label = filepath.Base(rel)
	}
	return s.register(&item{h: &Handle{Label: label, Duration: d}, path: out, ctype: "audio/mpeg", name: strings.TrimSuffix(filepath.Base(rel), filepath.Ext(rel)) + ".mp3"}, ".mp3")
}

// WarmMP3 converts a song ahead of its turn, so that it starts at once; errors are dropped.
func (s *Server) WarmMP3(rel string) {
	if s.MP3 == nil {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), s.MP3.Limit)
		defer cancel()
		if _, err := s.mp3Of(ctx, rel); err != nil && !errors.Is(err, ErrNotLossless) && !errors.Is(err, ErrNoConverter) && s.Log != nil {
			s.Log.Warn("转码　提前转下一首失败", "原因", err)
		}
	}()
}

func (s *Server) mp3Of(ctx context.Context, rel string) (string, error) {
	return s.mp3At(ctx, rel, Rates[0], false)
}

// SongHereAt serves a library song to the browser as MP3 at kbps, one of Rates, converting
// it first (or taking the copy from before). Any song converts, not only lossless ones: the
// caller asks only when the original is larger. On an error nothing is written.
func (s *Server) SongHereAt(w http.ResponseWriter, r *http.Request, rel, label string, kbps int) error {
	if !Rate(kbps) {
		return fmt.Errorf("码率只能是 %v", Rates)
	}
	out, err := s.mp3At(r.Context(), rel, kbps, true)
	if err != nil {
		return err
	}
	if label == "" {
		label = filepath.Base(rel)
	}
	s.heard(w, r, &item{h: &Handle{Label: label}, path: out, ctype: "audio/mpeg", name: strings.TrimSuffix(filepath.Base(rel), filepath.Ext(rel)) + ".mp3"})
	return nil
}

// HasAt reports whether a converted copy of a song at kbps is kept: what a browser that asked
// for that rate is playing.
func (s *Server) HasAt(rel string, kbps int) bool {
	if s.MP3 == nil || !Rate(kbps) {
		return false
	}
	if s.remote(rel) {
		_, ok := s.MP3.Cached(variant(rel, kbps))
		return ok
	}
	key, err := s.localKey(rel)
	if err != nil {
		return false
	}
	_, ok := s.MP3.Cached(variant(key, kbps))
	return ok
}

// localKey names a music folder file by its path, size and time, so an edited file converts anew.
func (s *Server) localKey(rel string) (string, error) {
	it, _, err := s.file(rel, "")
	if err != nil {
		return "", err
	}
	fi, err := os.Stat(it.path)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%s|%d|%d", it.path, fi.Size(), fi.ModTime().UnixNano()), nil
}

// mp3At converts a song to MP3 at kbps. any: whatever its format (a smaller copy for a slow
// connection); otherwise only lossless songs convert and the rest are ErrNotLossless.
func (s *Server) mp3At(ctx context.Context, rel string, kbps int, any bool) (string, error) {
	if s.MP3 == nil {
		return "", errors.New("没有 ffmpeg")
	}
	if s.remote(rel) {
		open, ext := s.Remote(rel)
		if open == nil {
			return "", errors.New("song is no longer in the library")
		}
		if !any && !Lossless(ext) {
			return "", ErrNotLossless
		}
		key := variant(rel, kbps)
		if p, ok := s.MP3.Cached(key); ok {
			return p, nil
		}
		if s.Transcode != nil {
			// 飞牛 converts its own songs: no ffmpeg needed, and nothing to pull through here.
			p, err := s.MP3.Make(ctx, key, func(ctx context.Context, tmp string) error {
				f, err := os.Create(tmp)
				if err != nil {
					return err
				}
				err = s.Transcode(ctx, rel, kbps, f)
				if cerr := f.Close(); err == nil {
					err = cerr
				}
				return err
			}, nil)
			if err == nil || ctx.Err() != nil || s.MP3.FFmpeg == "" {
				return p, err
			}
			if s.Log != nil {
				s.Log.Warn("转码　飞牛没转成，改用 ffmpeg", "原因", err)
			}
		}
		if s.MP3.FFmpeg == "" {
			return "", ErrNoConverter
		}
		// Opened apart from the caller: a conversion it gave up on still finishes and is kept.
		resp, err := open(context.WithoutCancel(ctx), "")
		if err != nil {
			return "", err
		}
		if resp.StatusCode/100 != 2 {
			resp.Body.Close()
			return "", fmt.Errorf("source answered %d", resp.StatusCode)
		}
		return s.MP3.ConvertAt(ctx, key, "-", resp.Body, kbps)
	}
	it, ext, err := s.file(rel, "")
	if err != nil {
		return "", err
	}
	if !any && !Lossless(ext) {
		return "", ErrNotLossless
	}
	key, err := s.localKey(rel)
	if err != nil {
		return "", err
	}
	return s.MP3.ConvertAt(ctx, variant(key, kbps), it.path, nil, kbps)
}
