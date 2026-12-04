package library

import (
	"context"
	"io"
	"net/http"
	"strings"
	"time"

	"trackferry/internal/store"
)

// Server is a music server the library can mirror: 飞牛音乐, Navidrome, Jellyfin or Emby. One
// of them at a time provides the library (or the music folder does). Its songs are indexed
// with Path = Prefix() + their ID on the server, and GUID = that ID.
type Server interface {
	Kind() string   // feiniu | navidrome | jellyfin | emby
	Name() string   // how the page and the log call it
	Prefix() string // "fn:", "nd:", "jf:", "em:"
	Linked() bool   // an account is linked
	Ready() bool    // linked and answering
	// Rows reads one page of the server's songs (page counts from 1). total < 0: the server
	// does not say how many it has; reading stops at the first short page.
	Rows(ctx context.Context, page, size int) (rows []Row, total int, err error)
	// Open fetches a song as it is stored; rng is an HTTP Range value or "".
	Open(ctx context.Context, guid, rng string) (*http.Response, error)
	// MP3 has the server convert a song to MP3 at kbps, written to w. short: how much of the
	// end the server left out, when it says.
	MP3(ctx context.Context, guid string, kbps, rate int, w io.Writer) (short time.Duration, err error)
	// Cover fetches a cover by the ID kept on the song, without the prefix; size is 160, 600 or 1024.
	Cover(ctx context.Context, id, size string) (*http.Response, error)
	Lyrics(ctx context.Context, guid string) (string, error)
	Favorite(ctx context.Context, guid string, on bool) error
	Favorites(ctx context.Context) ([]RemoteSong, error)
	Playlists(ctx context.Context) ([]RemoteList, error)
	PlaylistSongs(ctx context.Context, id string) ([]RemoteSong, error)
	PutInPlaylist(ctx context.Context, playlist, guid string, on bool) (changed bool, err error)
}

// Row is one song a server listed: its index row, or why it was left out (see skipReasons)
// with the name to show for it.
type Row struct {
	Track store.TrackRow
	Skip  string
	Name  string
}

// RemoteSong is a song in a server's favourites or playlists.
type RemoteSong struct {
	GUID       string
	Title      string
	Artist     string
	Album      string
	DurationMS int64
}

// RemoteList is one of a server's playlists. Cover is a cover ID as songs keep it.
type RemoteList struct {
	GUID   string
	Name   string
	Cover  string
	Tracks int
}

// Server kinds.
const (
	KindFeiniu    = "feiniu"
	KindNavidrome = "navidrome"
	KindJellyfin  = "jellyfin"
	KindEmby      = "emby"
)

// ServerOf finds the server a path or cover ID belongs to, by its prefix.
func (l *Library) ServerOf(id string) Server {
	for _, s := range l.Servers {
		if strings.HasPrefix(id, s.Prefix()) {
			return s
		}
	}
	return nil
}

// ServerKind finds a server by its kind.
func (l *Library) ServerKind(kind string) Server {
	for _, s := range l.Servers {
		if s.Kind() == kind {
			return s
		}
	}
	return nil
}

// Active is the server first in the order of the library's sources, nil when none is on.
func (l *Library) Active(ctx context.Context) Server {
	return l.ServerKind(l.Sources(ctx).Server)
}

// On are the servers switched on, in the order of the library's sources.
func (l *Library) On(ctx context.Context) []Server {
	var out []Server
	for _, k := range l.Sources(ctx).Order {
		if srv := l.ServerKind(k); srv != nil {
			out = append(out, srv)
		}
	}
	return out
}

// ServerCover fetches a song's cover from the server that holds it. Covers of 飞牛音乐 carry no
// prefix: theirs is what is left.
func (l *Library) ServerCover(ctx context.Context, id, size string) (*http.Response, error) {
	if s := l.ServerOf(id); s != nil {
		return s.Cover(ctx, strings.TrimPrefix(id, s.Prefix()), size)
	}
	if s := l.ServerKind(KindFeiniu); s != nil {
		return s.Cover(ctx, id, size)
	}
	return nil, ErrNotRemote
}

// RemoteLyrics reads a server song's lyrics; ok false: the song is not a server's.
func (l *Library) RemoteLyrics(ctx context.Context, t store.TrackRow) (text string, ok bool, err error) {
	if t.GUID == "" {
		return "", false, nil
	}
	s := l.ServerOf(t.Path)
	if s == nil {
		return "", true, ErrNotRemote
	}
	text, err = s.Lyrics(ctx, t.GUID)
	return text, true, err
}
