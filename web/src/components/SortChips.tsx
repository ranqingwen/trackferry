import { hasAlbumYear, hasYear, type AlbumOrder, type AlbumSortable, type SongOrder, type Sortable } from '../sort';

/** One row of choices above a song list. What is not in the data is not offered.
    Online lists keep the platforms' own order first: that is their idea of what is hot — but an
    album is always in its track order, so its first choice says 音轨.
    `label` says whose order this is, for the lists that have no heading of their own.
    `random` adds a draw; `defaultChip` drops the source's own order when it is not worth a
    button (a singer's songs, which the library has in no order of its own).
    `noYear` leaves the release buttons out: an album is one release, so the year every song
    shares says nothing about their order. */
export function SortChips({ order, choose, songs, album = false, defaultLabel = '默认', label, random = false, defaultChip = true, noYear = false }: {
  order: SongOrder; choose: (o: SongOrder) => void; songs: readonly Sortable[]; album?: boolean; defaultLabel?: string; label?: string; random?: boolean; defaultChip?: boolean; noYear?: boolean;
}) {
  const years = !noYear && hasYear(songs);
  // An album is laid out in its own track order — never by what a platform thinks is hot.
  // With no year to sort by, the list needs a plain order to fall back on.
  const options: [SongOrder, string][] = [
    ...(defaultChip || !years ? [['default', album ? '音轨' : defaultLabel] as [SongOrder, string]] : []),
    ...(random ? [['random', '随机'] as [SongOrder, string]] : []),
    ...(years ? [['old', '发行 ↑'] as [SongOrder, string], ['new', '发行 ↓'] as [SongOrder, string]] : []),
    ['pinyin', '拼音 A→Z'],
    ['reverse', '拼音 Z→A'],
  ];
  return (
    <div className="kind-chips sort-chips" role="group" aria-label={label ? `${label}排序` : '歌曲排序'}>
      {label && <span className="chips-for" aria-hidden="true">{label}</span>}
      {options.map(([o, text]) => <button key={o} type="button" aria-pressed={order === o} onClick={() => choose(o)}>{text}</button>)}
    </div>
  );
}

/** The same, for the albums under an artist: by year, or by name. An album whose songs name
    no year cannot be put in place by it, so the year buttons appear only when some do. */
export function AlbumSortChips({ order, choose, albums, label }: {
  order: AlbumOrder; choose: (o: AlbumOrder) => void; albums: readonly AlbumSortable[]; label?: string;
}) {
  const years = hasAlbumYear(albums);
  const options: [AlbumOrder, string][] = [
    ...(years ? [['old', '发行 ↑'] as [AlbumOrder, string], ['new', '发行 ↓'] as [AlbumOrder, string]] : []),
    ['name', '专辑名 A→Z'],
    ['reverse', '专辑名 Z→A'],
  ];
  return (
    <div className="kind-chips sort-chips" role="group" aria-label={label ? `${label}排序` : '专辑排序'}>
      {label && <span className="chips-for" aria-hidden="true">{label}</span>}
      {options.map(([o, text]) => <button key={o} type="button" aria-pressed={order === o} onClick={() => choose(o)}>{text}</button>)}
    </div>
  );
}
