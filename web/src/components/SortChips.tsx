import { hasTrack, hasYear, type SongOrder, type Sortable } from '../sort';

/** One row of choices above a song list. What is not in the data is not offered. */
export function SortChips({ order, choose, songs, album = false }: {
  order: SongOrder; choose: (o: SongOrder) => void; songs: readonly Sortable[]; album?: boolean;
}) {
  const tracks = hasTrack(songs);
  const years = hasYear(songs);
  const options: [SongOrder, string][] = [
    ['default', tracks && album ? '音轨' : '默认'],
    ...(years ? [['old', '发行 ↑'] as [SongOrder, string], ['new', '发行 ↓'] as [SongOrder, string]] : []),
    ['pinyin', '拼音 A→Z'],
    ['reverse', '拼音 Z→A'],
  ];
  return (
    <div className="kind-chips sort-chips" role="group" aria-label="歌曲排序">
      {options.map(([o, label]) => <button key={o} type="button" aria-pressed={order === o} onClick={() => choose(o)}>{label}</button>)}
    </div>
  );
}
