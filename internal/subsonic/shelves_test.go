package subsonic

import (
	"context"
	"encoding/base64"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"trackferry/internal/online"
)

// A server people added lists its albums and artists beside 酷我's: first, and the same album
// found on both is shown once, the server's.
func TestServerShelves(t *testing.T) {
	srv := fake(t, false)
	kuwo := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("ft") {
		case "album": // its own single-quoted answer, a quote and a double quote in a name
			io.WriteString(w, `{'total':'2','albumlist':[{'albumid':'1287','name':'叶惠美','artist':'周杰伦','musiccnt':'11','pub':'2003-07-31'},{'albumid':'9','name':'Jay\'s "Best"','artist':'周杰伦&费玉清'}]}`)
		default:
			io.WriteString(w, `{"TOTAL":"0","abslist":[]}`)
		}
	}))
	t.Cleanup(kuwo.Close)
	ku, _ := url.Parse(kuwo.URL)
	online.AllowServer(online.HostPort(ku))
	defer online.ForgetServer(online.HostPort(ku))

	svc := online.New(slog.New(slog.DiscardHandler), online.Client())
	m, err := Open(filepath.Join(t.TempDir(), "subsonic.json"), svc)
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	v, _, err := m.Save(ctx, "", Draft{URL: srv.URL + "/music", User: "alice", Password: "s3cret"})
	if err != nil {
		t.Fatal(err)
	}
	name := Prefix + v.ID
	cat := &online.Catalog{Online: svc, Kuwo: &online.KuwoCatalog{Client: online.Client(), Base: kuwo.URL + "/r.s"}}
	if got := cat.Sources(); len(got) != 2 || got[0] != name || got[1] != "kuwo" {
		t.Fatalf("sources = %v", got)
	}

	p, err := cat.Find(ctx, "album", "周杰伦", 1, 20)
	if err != nil {
		t.Fatal(err)
	}
	if len(p.Items) != 2 || p.Items[0].Source != name || p.Items[0].ID != "al1" || p.Items[1].Name != `Jay's "Best"` || p.Items[1].Artist != "周杰伦/费玉清" {
		t.Fatalf("albums = %+v", p.Items)
	}
	if p.Items[0].Cover == "" || p.Items[0].Released == 0 {
		t.Errorf("album = %+v", p.Items[0])
	}

	a, err := cat.Find(ctx, "artist", "周杰伦", 1, 20)
	if err != nil || len(a.Items) != 1 || a.Items[0].ID != "ar1" || a.Items[0].Albums != 2 {
		t.Fatalf("artists = %+v, %v", a.Items, err)
	}

	sh, songs, err := cat.Album(ctx, name, "al1")
	if err != nil || sh.Name != "叶惠美" || len(songs) != 2 || songs[0].Source != name || songs[0].ID != "a1" || songs[0].Format != "flac" {
		t.Fatalf("album = %+v %+v %v", sh, songs, err)
	}
	if _, _, err := cat.Album(ctx, name, "nope"); !errors.Is(err, online.ErrNoShelf) {
		t.Errorf("missing album: %v", err)
	}

	sh, songs, err = cat.ArtistSongs(ctx, name, "ar1")
	if err != nil || sh.Name != "周杰伦" || len(songs) != 3 || songs[0].ID != "a2" { // the newest album first
		t.Fatalf("artist = %+v %+v %v", sh, songs, err)
	}
	al, err := cat.ArtistAlbums(ctx, name, "ar1", 1, 1)
	if err != nil || al.Total != 2 || !al.More || len(al.Items) != 1 || al.Items[0].ID != "al2" {
		t.Fatalf("artist albums = %+v %v", al, err)
	}

	svc.SetEnabled(name, false) // switched off: gone from the albums too
	if got := cat.Sources(); len(got) != 1 {
		t.Errorf("sources off = %v", got)
	}
	if _, _, err := cat.Album(ctx, name, "al1"); !errors.Is(err, online.ErrNoShelf) {
		t.Errorf("album of a server switched off: %v", err)
	}
}

// A singer's portrait is kept by the platform, not by the server: LX Sync, like Navidrome, only
// says where it is (artistImageUrl). The page asks TrackFerry for it, so a browser that cannot
// reach that picture host still sees the face — and gets it at the size the page wants.
func TestSingerFaceIsThePlatforms(t *testing.T) {
	srv := fake(t, false)
	base, err := Base(srv.URL + "/music")
	if err != nil {
		t.Fatal(err)
	}
	src := &Source{c: NewClient(base, "alice", "s3cret", srv.Client()), name: Prefix + "test"}
	sh, _, err := src.ArtistSongs(context.Background(), "ar1")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(sh.Cover, ImagePrefix) {
		t.Fatalf("cover = %q, want the picture the server points at", sh.Cover)
	}
	_, raw, _ := strings.Cut(strings.TrimPrefix(sh.Cover, ImagePrefix), "-")
	b, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil || string(b) != "https://p1.music.126.net/face.jpg?param=300y300" {
		t.Fatalf("cover names %q, %v", b, err)
	}
	if got := pictureAt(string(b), 600); got != "https://p1.music.126.net/face.jpg?param=600y600" {
		t.Errorf("netease picture at 600 = %q", got)
	}
	if got := pictureAt("https://y.gtimg.cn/a/T001R300x300M.jpg", 160); got != "https://y.gtimg.cn/a/T001R160x160M.jpg" {
		t.Errorf("qq picture at 160 = %q", got)
	}
	if got := src.face(Artist{ID: "ar1", Name: "周杰伦", CoverArt: "ar-1"}); !strings.HasPrefix(got, CoverPrefix) {
		t.Errorf("a server that points nowhere falls back to its own picture: %q", got)
	}
}
