package library

import (
	"maps"
	"slices"

	"trackferry/internal/store"
)

// Marks are the favourites when they are kept here rather than in 飞牛音乐: the paths of the
// songs marked. Nil leaves each song's own mark. The index shows the marks; what the database
// holds stays as it was, so turning them off again brings it back.
func (l *Library) SetMarks(paths map[string]bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.marks = paths
	x := *l.idx
	x.rows = slices.Clone(x.rows)
	x.stored = maps.Clone(x.stored)
	l.idx = x.mark(paths)
}

// Mark marks one song of the library, or takes the mark off, while the marks are in use.
func (l *Library) Mark(path string, on bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.marks == nil {
		return
	}
	l.marks = maps.Clone(l.marks)
	if on {
		l.marks[path] = true
	} else {
		delete(l.marks, path)
	}
	x := *l.idx
	i, ok := x.byPath[path]
	if !ok {
		return
	}
	x.rows = slices.Clone(x.rows)
	x.stored = maps.Clone(x.stored)
	x.markRow(i, on)
	l.idx = &x
}

// mark shows marks on the index's rows; with nil, the rows as saved come back.
func (x *index) mark(paths map[string]bool) *index {
	for i, t := range x.rows {
		on := paths[t.Path]
		if paths == nil {
			on = t.Favorite
			if o, ok := x.stored[i]; ok {
				on = o.Favorite
			}
			on = on || x.twinFavorite(i)
		}
		x.markRow(i, on)
	}
	return x
}

func (x *index) markRow(i int, on bool) {
	if x.rows[i].Favorite == on {
		return
	}
	if _, ok := x.stored[i]; !ok {
		if x.stored == nil {
			x.stored = map[int]store.TrackRow{}
		}
		x.stored[i] = x.rows[i] // a scan compares with what is saved, not with the marks
	}
	x.rows[i].Favorite = on
}
