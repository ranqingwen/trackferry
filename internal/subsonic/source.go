package subsonic

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/url"
	"strconv"
	"strings"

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
		out = append(out, online.Candidate{Source: s.name, ID: x.ID, Title: x.Title, Artist: x.Artist, Album: x.Album,
			AlbumID: x.AlbumID, Track: x.Track, Year: x.Year, Duration: d, DurationMS: d.Milliseconds(), Note: note(x), Format: format(x),
			Cover: coverID(strings.TrimPrefix(s.name, Prefix), x.CoverArt)})
	}
	return out, nil
}

// Album implements online.Albuber: one of the server's albums, every song in the album's own
// order. Servers differ in what they put in a search answer — track numbers and years are
// often only here — so an album page asks for the album itself.
func (s *Source) Album(ctx context.Context, id string, meta bool) (online.Album, error) {
	a, err := s.c.Album(ctx, id)
	if err != nil {
		return online.Album{}, err
	}
	out := online.Album{Source: s.name, ID: a.ID, Name: a.Name, Artist: a.Artist, Year: a.Year,
		Cover: coverID(strings.TrimPrefix(s.name, Prefix), a.CoverArt), Count: a.SongCount}
	// Some servers name the album's artist after themselves when its songs have more than one
	// (洛雪's "LX Music"): the songs say who it is.
	if out.Artist == "" || strings.EqualFold(out.Artist, "lx music") {
		out.Artist = ""
		for _, x := range a.Song {
			if x.Artist != "" {
				out.Artist = x.Artist
				break
			}
		}
	}
	if meta {
		return out, nil
	}
	for i, x := range a.Song {
		if x.ID == "" || x.Title == "" {
			continue
		}
		d := Seconds(x.Duration)
		track := x.Track
		if track <= 0 {
			track = i + 1 // the server listed them in the album's order: that is the number
		}
		out.Songs = append(out.Songs, online.Candidate{Source: s.name, ID: x.ID, Title: x.Title, Artist: x.Artist,
			Album: x.Album, AlbumID: a.ID, Track: track, Year: x.Year, Duration: d, DurationMS: d.Milliseconds(),
			Note: note(x), Format: format(x), Cover: coverID(strings.TrimPrefix(s.name, Prefix), x.CoverArt)})
	}
	if out.Count == 0 {
		out.Count = len(out.Songs)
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

// Formats every speaker and browser takes as they are, and the lossless ones each takes when it
// takes lossless at all. Anything else, the server converts to MP3.
var (
	everywhere      = map[string]bool{"mp3": true, "m4a": true, "aac": true}
	speakerLossless = map[string]bool{"flac": true, "wav": true}
	browserLossless = map[string]bool{"flac": true, "wav": true}
)

// takes reports whether p plays a file of format f as it is.
func takes(p online.Player, f string) bool {
	switch {
	case everywhere[f]:
		return true
	case p.Browser:
		return browserLossless[f]
	case p.Lossless:
		return speakerLossless[f]
	}
	return false
}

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
