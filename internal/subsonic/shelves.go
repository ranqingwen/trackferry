package subsonic

import (
	"context"
	"errors"
	"slices"
	"strings"
	"sync"
	"time"

	"trackferry/internal/names"
	"trackferry/internal/online"
)

// 加进来的服务器也能按专辑、歌手来搜、来看：搜索页在线那边把它们排在酷我、网易云前面。

var _ online.Shelver = (*Source)(nil)

func (s *Source) server() string { return strings.TrimPrefix(s.name, Prefix) }

// missing turns the server's "not found" (70) into the platform having no such album or artist.
func missing(err error) error {
	var se ServerError
	if errors.Is(err, ErrNotFound) || errors.As(err, &se) && se.Code == 70 {
		return online.ErrNoShelf
	}
	return err
}

func (s *Source) album(a Album) online.Shelf {
	sh := online.Shelf{Kind: "album", ID: a.ID, Source: s.name, Name: a.Name, Artist: a.Artist, Cover: coverID(s.server(), a.CoverArt), Songs: a.SongCount}
	if a.Year > 1900 {
		sh.Released = time.Date(a.Year, 1, 1, 0, 0, 0, 0, time.UTC).UnixMilli()
	}
	return sh
}

// face is a singer's own picture: where the server says it is kept — LX Sync fetches the
// platforms' portraits for the singer's page — else the picture the server keeps for them,
// which on a server that fetched none is a drawn placeholder.
func (s *Source) face(ar Artist) string {
	if id := imageID(s.server(), ar.ImageURL); id != "" {
		return id
	}
	return coverID(s.server(), ar.CoverArt)
}

func (s *Source) saved(x Song) online.Saved {
	d := Seconds(x.Duration)
	return online.Saved{Source: s.name, ID: x.ID, Title: x.Title, Artist: x.Artist, Album: x.Album, ListedMS: d.Milliseconds(),
		Kbps: x.BitRate, SampleRate: x.SamplingRate, Format: format(x), Cover: coverID(s.server(), x.CoverArt), Track: x.Track, Year: x.Year}
}

// page is what a search of size from offset says: the server does not count what it has, so
// the total is what is known, one page more while there are more.
func page[T any](items []T, out []online.Shelf, n, size int) online.ShelfPage {
	p := online.ShelfPage{Items: out, More: len(items) >= size}
	p.Total = (n-1)*size + len(out)
	if p.More {
		p.Total += size
	}
	return p
}

// FindShelves implements online.Shelver.
func (s *Source) FindShelves(ctx context.Context, kind, q string, n, size int) (online.ShelfPage, error) {
	n, size = max(n, 1), min(max(size, 1), 100)
	q = strings.TrimSpace(q)
	out := []online.Shelf{}
	if kind == "album" {
		as, err := s.c.SearchAlbums(ctx, q, size, (n-1)*size)
		if err != nil {
			return online.ShelfPage{}, err
		}
		for _, a := range as {
			if a.ID != "" {
				out = append(out, s.album(a))
			}
		}
		return page(as, out, n, size), nil
	}
	as, err := s.c.SearchArtists(ctx, q, size, (n-1)*size)
	if err != nil {
		return online.ShelfPage{}, err
	}
	for _, a := range as {
		if a.ID != "" {
			out = append(out, online.Shelf{Kind: "artist", ID: a.ID, Source: s.name, Name: a.Name, Albums: a.AlbumCount, Cover: s.face(a)})
		}
	}
	return page(as, out, n, size), nil
}

// Album implements online.Shelver: the album and its songs, in its order.
func (s *Source) Album(ctx context.Context, id string) (online.Shelf, []online.Saved, error) {
	a, err := s.c.Album(ctx, id)
	if err != nil {
		return online.Shelf{}, nil, missing(err)
	}
	sh := s.album(a)
	out := make([]online.Saved, 0, len(a.Song))
	for _, x := range a.Song {
		if x.ID != "" && !x.IsDir {
			out = append(out, s.saved(x))
		}
	}
	sh.Songs = len(out)
	return sh, out, nil
}

// artistMost bounds what is read of one artist's songs, as with the platforms.
const artistMost = 1000

// ArtistSongs implements online.Shelver: the server keeps no play counts, so it is every album
// of theirs, the newest first, each in its order.
func (s *Source) ArtistSongs(ctx context.Context, id string) (online.Shelf, []online.Saved, error) {
	ar, err := s.c.Artist(ctx, id)
	if err != nil {
		return online.Shelf{}, nil, missing(err)
	}
	albums := newest(ar.Album)
	read := make([][]Song, len(albums))
	var wg sync.WaitGroup
	gate := make(chan struct{}, 6)
	for i, a := range albums {
		wg.Go(func() {
			gate <- struct{}{}
			defer func() { <-gate }()
			if got, err := s.c.Album(ctx, a.ID); err == nil {
				read[i] = got.Song
			}
		})
	}
	wg.Wait()
	var out []online.Saved
	seen := map[string]bool{}
	for _, songs := range read {
		for _, x := range songs {
			if x.ID != "" && !x.IsDir && !seen[x.ID] && len(out) < artistMost {
				seen[x.ID] = true
				out = append(out, s.saved(x))
			}
		}
	}
	sh := online.Shelf{Kind: "artist", ID: ar.ID, Source: s.name, Name: ar.Name, Albums: len(owned(ar)), Songs: songCount(ar), Cover: s.face(ar)}
	if sh.Songs == 0 {
		sh.Songs = len(out) // the albums gave no counts: what was read is what is known
	}
	return sh, out, nil
}

func newest(as []Album) []Album {
	as = slices.Clone(as)
	slices.SortStableFunc(as, func(a, b Album) int { return b.Year - a.Year })
	return as
}

// theirs says whether an album is one the artist put out themselves. A compilation they sang a
// song on — 梦想的声音 第10期 — belongs to whoever made the show, and a singer's page is not the
// place for it: only their own records are.
func theirs(ar Artist, a Album) bool {
	if a.ArtistID != "" && ar.ID != "" {
		return a.ArtistID == ar.ID
	}
	if a.Artist == "" || ar.Name == "" {
		return true // it says nothing either way: better kept than lost
	}
	return names.SameArtist(a.Artist, ar.Name)
}

// owned are the artist's own albums, as the server listed them.
func owned(ar Artist) []Album {
	out := make([]Album, 0, len(ar.Album))
	for _, a := range ar.Album {
		if a.ID != "" && theirs(ar, a) {
			out = append(out, a)
		}
	}
	return out
}

// songCount is how many songs the artist has, as their albums count them: reading every song to
// count them would be a page of a thousand requests, and the server does not say otherwise.
func songCount(ar Artist) int {
	n := 0
	for _, a := range ar.Album {
		n += a.SongCount
	}
	return n
}

// ArtistAlbums implements online.Shelver: the newest first, of the albums that are theirs.
func (s *Source) ArtistAlbums(ctx context.Context, id string, n, size int) (online.ShelfPage, error) {
	n, size = max(n, 1), min(max(size, 1), 100)
	ar, err := s.c.Artist(ctx, id)
	if err != nil {
		return online.ShelfPage{}, missing(err)
	}
	as := newest(owned(ar))
	p := online.ShelfPage{Items: []online.Shelf{}, Total: len(as), Songs: songCount(ar)}
	for _, a := range as[min((n-1)*size, len(as)):min(n*size, len(as))] {
		p.Items = append(p.Items, s.album(a))
	}
	p.More = n*size < len(as)
	return p, nil
}
