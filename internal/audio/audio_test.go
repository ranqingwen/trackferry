package audio

import "testing"

func TestTagYearAndTrack(t *testing.T) {
	for _, c := range []struct {
		in   string
		want int
	}{
		{"2005", 2005}, {"2005-03-12", 2005}, {"©2005", 2005}, {" 1999 ", 1999},
		{"", 0}, {"unknown", 0}, {"05", 0}, {"12345", 0},
	} {
		if got := tagYear(c.in); got != c.want {
			t.Fatalf("tagYear(%q)=%d, want %d", c.in, got, c.want)
		}
	}
	for _, c := range []struct {
		in   string
		want int
	}{
		{"3/12", 3}, {" 07 ", 7}, {"1", 1}, {"", 0}, {"bonus", 0},
	} {
		if got := tagNumber(c.in); got != c.want {
			t.Fatalf("tagNumber(%q)=%d, want %d", c.in, got, c.want)
		}
	}
}

func TestMP3Duration(t *testing.T) {
	frame := make([]byte, 417)
	copy(frame, []byte{0xff, 0xfb, 0x90, 0x00})
	b := append(append([]byte{}, frame...), frame...)
	if d := MP3Duration(b, 160_000); d.Seconds() != 10 {
		t.Fatal(d)
	}
	if MP3Duration([]byte("<html>not audio</html>"), 1000) != 0 {
		t.Fatal("html accepted")
	}
	if n := ID3Size([]byte{'I', 'D', '3', 3, 0, 0, 0, 0, 1, 1}); n != 10+129 {
		t.Fatal(n)
	}
}
