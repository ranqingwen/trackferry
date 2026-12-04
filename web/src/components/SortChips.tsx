import { hasAlbumYear, hasTrack, hasYear, type AlbumOrder, type AlbumSortable, type SongOrder, type Sortable } from '../sort';

/** One row of choices above a song list. What is not in the data is not offered.
    Online lists keep the platforms' own order first: that is their idea of what is hot.
    `label` says whose order this is, for the lists that have no heading of their own. */
export function SortChips({ order, choose, songs, album = false, defaultLabel = '默认', label }: {
  order: SongOrder; choose: (o: SongOrder) => void; songs: readonly Sortable[]; album?: boolean; defaultLabel?: string; label?: string;
}) {
  const tracks = hasTrack(songs);
  const years = hasYear(songs);
  const options: [SongOrder, string][] = [
    ['default', tracks && album ? '音轨' : defaultLabel],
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

/** The same, for the albums under an artist: by songs, by year, or by name. */
export function AlbumSortChips({ order, choose, albums, label }: {
  order: AlbumOrder; choose: (o: AlbumOrder) => void; albums: readonly AlbumSortable[]; label?: string;
}) {
  const years = hasAlbumYear(albums);
  const options: [AlbumOrder, string][] = [
    ['default', '歌曲数'],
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
