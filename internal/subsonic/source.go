package subsonic

import (
	"context"
	"encoding/base64"
	"fmt"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"trackferry/internal/online"
)

// Prefix starts the platform name of every server: subsonic-<id>.
const Prefix = "subsonic-"

// Source is a server as one of the online platforms: searched like the others, its songs
// played through the relay.
type Source struct {
	c     *Client
	name  string
	label string
	brand string
}

// Name implements online.Source.
func (s *Source) Name() string { return s.name }

// Label implements online.Labeled.
func (s *Source) Label() string { return s.label }

// Kind implements online.Labeled.
func (s *Source) Kind() string { return "subsonic" }

// Own implements online.Owned: it is a music server the people here added, not a platform.
func (s *Source) Own() bool { return true }

// Brand implements online.Labeled: the server's software, as it says; "subsonic" when it
// does not say.
func (s *Source) Brand() string {
	if b := strings.ToLower(strings.TrimSpace(s.brand)); b != "" {
		return b
	}
	return "subsonic"
}

// Search implements online.Source.
func (s *Source) Search(ctx context.Context, q string) ([]online.Candidate, error) {
	n, size := online.PageOf(ctx)
	songs, err := s.c.Search(ctx, strings.TrimSpace(q), size, (n-1)*size)
	if err != nil {
		return nil, err
	}
	out := make([]online.Candidate, 0, len(songs))
	for _, x := range songs {
		// A file the server keeps is the library's to play; only what it finds online is asked for here.
		if x.ID == "" || x.Title == "" || x.IsLocal {
			continue
		}
		d := Seconds(x.Duration)
		out = append(out, online.Candidate{Source: s.name, ID: x.ID, Title: x.Title, Artist: x.Artist, Album: x.Album, AlbumID: x.AlbumID,
			Duration: d, DurationMS: d.Milliseconds(), Note: note(x), Format: format(x), File: online.Tech{Kbps: x.BitRate, SampleRate: x.SamplingRate, Bits: x.BitDepth},
			Cover: coverID(strings.TrimPrefix(s.name, Prefix), x.CoverArt)})
	}
	return out, nil
}

// format is what the file is: its suffix, with Apple Lossless told apart from AAC, which
// both come as .m4a.
func format(x Song) string {
	f := strings.ToLower(strings.TrimPrefix(x.Suffix, "."))
	if (f == "m4a" || f == "mp4") && x.BitRate > 400 {
		return "alac"
	}
	return f
}

// lossless are the formats that keep everything; speakers vary in whether they take them.
var lossless = map[string]bool{"flac": true, "wav": true, "alac": true, "ape": true, "aiff": true, "aif": true, "wv": true, "dsf": true, "dff": true}

// takes reports whether p plays a file of format f as it is.
func takes(p online.Player, f string) bool { return p.Takes(f) }

// note says what the file is, when the server says: FLAC 无损, MP3 320k.
func note(x Song) string {
	f := strings.ToUpper(x.Suffix)
	switch {
	case f == "":
		return ""
	case lossless[format(x)]:
		if format(x) == "alac" {
			return "ALAC 无损"
		}
		return f + " 无损"
	case x.BitRate > 0:
		return f + " " + strconv.Itoa(x.BitRate) + "k"
	}
	return f
}

// Resolve implements online.Source: the song as MP3 at the quality asked, which every player
// takes. Addresses offers the original file to players that take it; whatever plays a song
// from here goes through online.Shaper (the opener does), or it always gets the MP3.
func (s *Source) Resolve(ctx context.Context, c online.Candidate) (string, error) {
	return s.c.Stream(c.ID, kbps(ctx)), nil
}

// Trust implements online.Trusted. The server said how long the song is, so its MP3 is not
// probed: that would have it convert the start of the song, whoever plays it. A first byte of
// the file as kept shows the server is there and lets this account have it; when it does not,
// the MP3 address is probed as with any platform.
func (s *Source) Trust(ctx context.Context, u string, c online.Candidate) (online.Stream, bool) {
	if c.Duration <= 0 {
		return online.Stream{}, false
	}
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	resp, err := s.c.Get(ctx, s.c.Original(c.ID), "bytes=0-0")
	if err != nil {
		return online.Stream{}, false
	}
	resp.Body.Close()
	ctype := strings.ToLower(resp.Header.Get("Content-Type"))
	if resp.StatusCode >= 300 || strings.Contains(ctype, "json") || strings.Contains(ctype, "xml") || strings.HasPrefix(ctype, "text/") {
		return online.Stream{}, false
	}
	return online.Stream{URL: u, Duration: c.Duration, Type: "audio/mpeg", Kbps: kbps(ctx), SampleRate: 44100}, true
}

func kbps(ctx context.Context) int {
	if online.QualityOf(ctx) == online.Standard {
		return 128
	}
	return 320
}

// Addresses implements online.Shaper. The original file goes to a player that takes it as it
// is, unless the standard quality was asked for; when the server refuses the original (some
// only let chosen users download), the MP3 is next.
// A song whose format the server did not say is played as MP3.
func (s *Source) Addresses(u string, c online.Candidate, p online.Player) []string {
	if p.Format == "mp3" {
		if p.Original && c.Format == "mp3" {
			return []string{s.c.Original(c.ID)}
		}
		return []string{u}
	}
	if p.Format != "" {
		if p.Format != c.Format {
			return nil
		}
		return []string{s.c.Original(c.ID)}
	}
	if c.Format == "" || !takes(p, c.Format) {
		return []string{u}
	}
	if q, err := url.Parse(u); err == nil && q.Query().Get("maxBitRate") == "128" {
		return []string{u} // the standard quality was asked for: smaller files, not the best ones
	}
	return []string{s.c.Original(c.ID), u}
}

// CoverPrefix starts the cover ID of a server's picture: sub-<server ID>-<its cover ID>. The
// picture is fetched by the server here, signed in: its address, which holds the sign-in, never
// reaches a browser.
const CoverPrefix = "sub-"

func coverID(server, art string) string {
	if server == "" || art == "" || len(art) > 200 {
		return ""
	}
	return CoverPrefix + server + "-" + base64.RawURLEncoding.EncodeToString([]byte(art))
}

// ImagePrefix starts the ID of a picture the server only points at: subimg-<server ID>-<the
// address, in base64>. A singer's portrait is usually kept by the platform, not by the server —
// Navidrome and LX Sync alike send where it is (artistImageUrl) instead of a coverArt of their
// own, and the address carries no sign-in. TrackFerry fetches it here, so a browser on a network
// that cannot reach that host still sees the face.
const ImagePrefix = "subimg-"

// imageID names the singer's portrait, for the page to ask for it.
func imageID(server, raw string) string {
	raw = strings.TrimSpace(raw)
	if server == "" || raw == "" || len(raw) > 400 {
		return ""
	}
	if u, err := url.Parse(raw); err != nil || u.Host == "" || u.Scheme != "http" && u.Scheme != "https" {
		return ""
	}
	return ImagePrefix + server + "-" + base64.RawURLEncoding.EncodeToString([]byte(raw))
}

// Cover fetches a server's picture by its cover ID, size pixels wide.
func (m *Manager) Cover(ctx context.Context, id string, size int) (*http.Response, error) {
	server, art, ok := strings.Cut(strings.TrimPrefix(id, CoverPrefix), "-")
	b, err := base64.RawURLEncoding.DecodeString(art)
	if !ok || err != nil || len(b) == 0 {
		return nil, ErrAddress
	}
	m.mu.Lock()
	i, found := m.find(server)
	var sv Server
	if found {
		sv = m.list[i]
	}
	m.mu.Unlock()
	if !found {
		return nil, ErrAddress
	}
	c, err := client(sv)
	if err != nil {
		return nil, err
	}
	c.http = online.Client()
	return c.Get(ctx, c.CoverArt(string(b), size), "")
}

// pictureAt asks for the portrait at the size the page needs: both platforms put the size in
// the address itself (网易云 param=300y300, QQ 音乐 T300R300x300M), and the servers downscale
// to 300 before handing it on.
func pictureAt(raw string, size int) string {
	if size != 160 && size != 600 && size != 1024 {
		size = 600
	}
	if p, err := url.Parse(raw); err == nil && p.Host != "" {
		if q := p.Query(); strings.Contains(q.Get("param"), "y") {
			q.Set("param", fmt.Sprintf("%dy%d", size, size))
			p.RawQuery = q.Encode()
			return p.String()
		}
	}
	return qqPicSize.ReplaceAllString(raw, fmt.Sprintf("${1}%dx%d${2}", size, size))
}

var qqPicSize = regexp.MustCompile(`(T\d{3}R)\d+x\d+(M)`)

// Image fetches a picture a server pointed at, size pixels wide.
func (m *Manager) Image(ctx context.Context, id string, size int) (*http.Response, error) {
	server, art, ok := strings.Cut(strings.TrimPrefix(id, ImagePrefix), "-")
	b, err := base64.RawURLEncoding.DecodeString(art)
	if !ok || err != nil || len(b) == 0 {
		return nil, ErrAddress
	}
	m.mu.Lock()
	_, found := m.find(server)
	m.mu.Unlock()
	if !found { // the server was taken away: its pictures go with it
		return nil, ErrAddress
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, pictureAt(string(b), size), nil)
	if err != nil {
		return nil, ErrAddress
	}
	return online.ImageClient().Do(req)
}
