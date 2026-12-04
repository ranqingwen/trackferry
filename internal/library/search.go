package library

import (
	"math/rand/v2"
	"slices"
	"sort"
	"strings"

	"trackferry/internal/names"
	"trackferry/internal/store"
)

// index is immutable once built.
type index struct {
	rows     []store.TrackRow
	stored   map[int]store.TrackRow // rows as saved, where the index reads them otherwise
	loose    map[string][]int       // songs titled "A - B" whose singer nobody names, under both halves
	byTitle  map[string][]int       // normalised full and plain titles
	byArtist map[string][]int
	byPath   map[string]int
	byID     map[int64]int
	hay      []string                   // normalised title, artist and album, for Find
	albums   []Album                    // newest first
	artists  []Artist                   // most songs first
	covers   map[string]bool            // local cover IDs some song uses
	twins    map[int64][]store.TrackRow // by the ID of a song shown, its copies in other sources (see twin)
}

func newIndex(rows []store.TrackRow) *index {
	x := &index{rows: rows, byTitle: map[string][]int{}, byArtist: map[string][]int{},
		byPath: make(map[string]int, len(rows)), byID: make(map[int64]int, len(rows)), hay: make([]string, len(rows)), covers: map[string]bool{}}
	// Singers are what tags credit; a file name's guess does not count.
	singers := map[string]bool{}
	for _, t := range rows {
		if t.Tagged {
			for _, a := range names.Artists(t.Artist) {
				singers[a] = true
			}
		}
	}
	for i, t := range rows {
		if a, b, ok := credited(t, singers); ok {
			// The singer sits in the title (#44), or a file is named "歌名 - 歌手": show and find it
			// as it is meant, and keep the row as saved for the scan to compare with.
			if x.stored == nil {
				x.stored = map[int]store.TrackRow{}
			}
			x.stored[i] = t
			rows[i].Title, rows[i].Artist = b, a
			t = rows[i]
		}
		x.byPath[t.Path], x.byID[t.ID] = i, i
		if strings.HasPrefix(t.Cover, LocalCover) {
			x.covers[t.Cover] = true
		}
		x.hay[i] = names.Norm(t.Title) + "\x00" + names.Norm(t.Artist) + "\x00" + names.Norm(t.Album)
		keys := map[string]bool{names.Norm(t.Title): true}
		plain, _ := names.SplitTitle(t.Title)
		keys[names.Norm(plain)] = true
		if a, b, ok := halves(t); ok {
			// Nobody else names either half as a singer: either may be the song, either the singer.
			keys[names.Norm(a)], keys[names.Norm(b)] = true, true
			if x.loose == nil {
				x.loose = map[string][]int{}
			}
			for _, n := range []string{names.Norm(a), names.Norm(b)} {
				x.loose[n] = append(x.loose[n], i)
			}
		}
		if _, read := x.stored[i]; !t.Tagged && !read {
			// "歌名 - 歌手" naming is common too: find the file by either half.
			keys[names.Norm(t.Artist)] = true
		}
		for k := range keys {
			if k != "" {
				x.byTitle[k] = append(x.byTitle[k], i)
			}
		}
		seen := map[string]bool{}
		for _, a := range names.Artists(t.Artist) {
			if !seen[a] {
				seen[a] = true
				x.byArtist[a] = append(x.byArtist[a], i)
			}
		}
	}
	x.group()
	return x
}

// Match is one file that fits a request. Lower Score is better.
type Match struct {
	store.TrackRow
	Score int  `json:"score"`
	Near  bool `json:"near,omitempty"` // found by one misheard character: nothing matched as typed
}

// Result of looking a song up.
type Result struct {
	Matches   []Match // best first
	Ambiguous bool    // several artists sing it and the request names none
	Artists   []string
}

// formatRank prefers what every speaker decodes.
func formatRank(t store.TrackRow) int {
	r := map[string]int{"mp3": 0, "flac": 1, "wav": 2, "m4a": 3, "aac": 3, "ogg": 4, "alac": 8}[t.Format]
	if t.SampleRate > 48000 || t.Bits > 16 {
		r += 4 // hi-res: some models refuse it
	}
	return r
}

// Song looks a song up. request is the whole utterance (versions it mentions are allowed).
func (l *Library) Song(title, artist, request string) Result {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	return x.song(title, artist, request)
}

func (x *index) song(title, artist, request string) Result {
	want := names.Norm(title)
	if want == "" {
		return Result{}
	}
	var ms []Match
	for _, i := range x.byTitle[want] {
		t := x.rows[i]
		if !t.Tagged && names.Norm(t.Artist) == want && names.Norm(t.Title) != want {
			if p, _ := names.SplitTitle(t.Title); names.Norm(p) != want {
				// The file is named "歌名 - 歌手". Only trust the swap when an artist confirms it.
				if artist == "" || !names.ArtistMatch(t.Title, artist) {
					continue
				}
				t.Title, t.Artist = t.Artist, t.Title
			}
		}
		if a, b, ok := halves(t); ok && names.Norm(t.Title) != want {
			// No artist and the library cannot tell which half is the singer: the half asked
			// for is the song, the other half its singer.
			if names.Norm(a) == want {
				t.Title, t.Artist = a, b
			} else {
				t.Title, t.Artist = b, a
			}
		}
		if artist != "" && !names.ArtistMatch(t.Artist, artist) {
			continue
		}
		score := formatRank(t) + 20*names.VersionPenalty(t.Title+" "+t.Album, request)
		if names.Norm(t.Title) != want {
			score += 10
		}
		if t.Favorite {
			score -= 5
		}
		ms = append(ms, Match{TrackRow: t, Score: score})
	}
	sort.SliceStable(ms, func(i, j int) bool { return ms[i].Score < ms[j].Score })
	res := Result{Matches: ms}
	if artist == "" {
		// A cover that says so in its title ("晴天 (女声治愈版)") does not rival the plain song.
		plain := []Match{}
		for _, m := range ms {
			if names.Norm(m.Title) == want && names.VersionPenalty(m.Title+" "+m.Album, request) == 0 {
				plain = append(plain, m)
			}
		}
		if len(plain) == 0 {
			plain = ms
		}
		res.Artists, res.Ambiguous = groupArtists(plain)
	}
	return res
}

// groupArtists merges credits that share a name ("周杰伦" and "周杰伦/费玉清" are one singer's
// song) and reports whether more than one group is left.
func groupArtists(ms []Match) ([]string, bool) {
	var sets []map[string]bool
	var credits []string
next:
	for _, m := range ms {
		as := names.Artists(m.Artist)
		if len(as) == 0 {
			continue
		}
		for _, s := range sets {
			for _, a := range as {
				if s[a] {
					for _, b := range as {
						s[b] = true
					}
					continue next
				}
			}
		}
		s := map[string]bool{}
		for _, a := range as {
			s[a] = true
		}
		sets = append(sets, s)
		credits = append(credits, m.Artist)
	}
	return credits, len(credits) > 1
}

// Split tries to read text as artist and title in either order, with or without a space
// ("周杰伦晴天", "晴天 周杰伦"), and returns the first reading the library confirms.
func (l *Library) Split(text, request string) (Result, string, string) {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	try := func(artist, title string) (Result, bool) {
		if len(x.artist(artist)) == 0 {
			return Result{}, false
		}
		r := x.song(title, artist, request)
		return r, len(r.Matches) > 0
	}
	if f := strings.Fields(text); len(f) > 1 {
		for i := 1; i < len(f); i++ {
			a, b := strings.Join(f[:i], " "), strings.Join(f[i:], " ")
			if r, ok := try(a, b); ok {
				return r, b, a
			}
			if r, ok := try(b, a); ok {
				return r, a, b
			}
		}
	}
	rs := []rune(strings.ReplaceAll(text, " ", ""))
	for i := len(rs) - 1; i > 0; i-- {
		a, b := string(rs[:i]), string(rs[i:])
		if len([]rune(a)) >= 2 {
			if r, ok := try(a, b); ok {
				return r, b, a
			}
		}
		if len([]rune(b)) >= 2 {
			if r, ok := try(b, a); ok {
				return r, a, b
			}
		}
	}
	return Result{}, "", ""
}

// Artist returns one random song by an artist, plus how many there are.
func (l *Library) Artist(name string) (Match, int) {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	return x.pick(x.artist(name))
}

// artist is an artist's songs, with those titled "A - B" where either half is the name.
func (x *index) artist(name string) []int {
	n := names.Norm(strings.TrimSpace(name))
	if len(x.loose[n]) == 0 {
		return x.byArtist[n]
	}
	return append(slices.Clone(x.byArtist[n]), x.loose[n]...)
}

// Random returns any song.
func (l *Library) Random() (Match, int) {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	all := make([]int, len(x.rows))
	for i := range all {
		all[i] = i
	}
	return x.pick(all)
}

// pick prefers ordinary songs: 1–12 minutes, no karaoke versions, easily decoded.
func (x *index) pick(ids []int) (Match, int) {
	if len(ids) == 0 {
		return Match{}, 0
	}
	good := x.ordinary(ids)
	return Match{TrackRow: x.rows[good[rand.IntN(len(good))]]}, len(ids)
}

// ordinary keeps ordinary songs, or all if there are none.
func (x *index) ordinary(ids []int) []int {
	var good []int
	for _, i := range ids {
		t := x.rows[i]
		if (t.DurationMS == 0 || t.DurationMS > 60_000 && t.DurationMS < 720_000) && names.VersionPenalty(t.Title, "") == 0 && formatRank(t) < 4 {
			good = append(good, i)
		}
	}
	if len(good) == 0 {
		good = ids
	}
	return good
}

// Find is the free-text search of the management page.
func (l *Library) Find(q string, limit int) []Match {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	var terms []string
	for _, f := range strings.Fields(q) {
		if n := names.Norm(f); n != "" {
			terms = append(terms, n)
		}
	}
	out := []Match{}
	if len(terms) == 0 {
		return out
	}
	for i, t := range x.rows {
		hay := x.hay[i]
		ok, score := true, formatRank(t)
		for _, term := range terms {
			if !strings.Contains(hay, term) {
				ok = false
				break
			}
			if names.Norm(t.Title) != term && names.Norm(t.Artist) != term {
				score += 10
			}
		}
		if ok {
			out = append(out, Match{TrackRow: t, Score: score})
		}
	}
	if len(out) == 0 {
		// Nothing fits as typed: what was meant may differ by one misheard character, as the
		// spoken lookups already allow. A singer's name, or a title long enough to go by alone.
		out = x.nearTerms(strings.Join(terms, ""))
	}
	return out[:min(limit, len(out))]
}

// Count is how many songs carry any of the credited artists.
func (l *Library) Count(artist string) int {
	l.mu.RLock()
	x := l.idx
	l.mu.RUnlock()
	n := 0
	for _, a := range names.Artists(artist) {
		n = max(n, len(x.byArtist[a])+len(x.loose[a]))
	}
	return n
}

// withoutArtist is the song's name in a title that also carries its singer, "歌手 - 歌名" or
// "歌名 - 歌手", as some tags have it; "" when the title is not one of those.
func withoutArtist(title, artist string) string {
	a, b, ok := strings.Cut(title, " - ")
	if !ok || strings.TrimSpace(artist) == "" {
		return ""
	}
	a, b = strings.TrimSpace(a), strings.TrimSpace(b)
	switch {
	case a == "" || b == "":
		return ""
	case names.ArtistMatch(a, artist):
		return b
	case names.ArtistMatch(b, artist):
		return a
	}
	return ""
}

// halves splits the title of a song with no artist at " - ": not "歌名 - Live" and the like, nor
// "01 - 歌名".
func halves(t store.TrackRow) (a, b string, ok bool) {
	if strings.TrimSpace(t.Artist) != "" {
		return "", "", false
	}
	a, b, ok = strings.Cut(t.Title, " - ")
	a, b = strings.TrimSpace(a), strings.TrimSpace(b)
	if !ok || a == "" || b == "" || len(names.Versions(b)) > 0 || strings.Trim(a, "0123456789") == "" {
		return "", "", false
	}
	return a, b, true
}

// credited reads a song's singer and name where they are not where they belong: a title that
// repeats its artist, a title of halves with no artist where the half the tags credit
// elsewhere is the singer, or a file named "歌名 - 歌手". When it cannot tell, it leaves the row.
func credited(t store.TrackRow, singers map[string]bool) (artist, title string, ok bool) {
	if bare := withoutArtist(t.Title, t.Artist); bare != "" {
		return t.Artist, bare, true
	}
	known := func(s string) bool {
		for _, n := range names.Artists(s) {
			if singers[n] {
				return true
			}
		}
		return false
	}
	if !t.Tagged {
		// Named "歌名 - 歌手" against the usual "歌手 - 歌名".
		if t.Artist != "" && known(t.Title) && !known(t.Artist) {
			return t.Title, t.Artist, true
		}
		return "", "", false
	}
	a, b, ok := halves(t)
	if !ok {
		return "", "", false
	}
	switch ka, kb := known(a), known(b); {
	case ka && !kb:
		return a, b, true
	case kb && !ka:
		return b, a, true
	}
	return "", "", false
}

// FindNamed lists the artists and albums whose names hold every word of q, so the search
// page can show all of them rather than those that happen to sit among the first songs.
// Artists with more songs come first; albums keep the newest first.
func (l *Library) FindNamed(q string, limit int) (artists []Artist, albums []Album) {
	x := l.index()
	var terms []string
	for _, f := range strings.Fields(q) {
		if n := names.Norm(f); n != "" {
			terms = append(terms, n)
		}
	}
	artists, albums = []Artist{}, []Album{}
	if len(terms) == 0 {
		return
	}
	holds := func(name string) bool {
		n := names.Norm(name)
		for _, t := range terms {
			if !strings.Contains(n, t) {
				return false
			}
		}
		return n != ""
	}
	for _, a := range x.artists {
		if len(artists) < limit && holds(a.Name) {
			artists = append(artists, a)
		}
	}
	// 专辑名对上的排前面；只是歌手对上的（搜歌手名时列出他的专辑）排后面。
	var byArtist []Album
	for _, a := range x.albums {
		switch {
		case holds(a.Name):
			albums = append(albums, a)
		case holds(a.Name + " " + a.Artist):
			byArtist = append(byArtist, a)
		}
	}
	albums = append(albums, byArtist...)
	return artists, albums[:min(limit, len(albums))]
}
