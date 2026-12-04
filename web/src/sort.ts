/** How a list of songs is shown — and, just as important, played: the play button takes
    the same order the eye sees. Kept per list so an album and a singer remember separately. */
export type SongOrder = 'default' | 'track' | 'old' | 'new' | 'pinyin' | 'reverse';

export type Sortable = { title: string; track?: number; year?: number };

const collator = new Intl.Collator('zh-Hans-CN-u-co-pinyin', { numeric: true, sensitivity: 'base' });
const byName = (a: Sortable, b: Sortable) => collator.compare(a.title, b.title);
const byTrack = (a: Sortable, b: Sortable) => (a.track || 9999) - (b.track || 9999) || byName(a, b);
const byOld = (a: Sortable, b: Sortable) => (a.year || 9999) - (b.year || 9999) || byName(a, b);

export const hasTrack = (list: readonly Sortable[]) => list.length > 0 && list.every((s) => (s.track ?? 0) > 0);
export const hasYear = (list: readonly Sortable[]) => list.some((s) => (s.year ?? 0) > 0);

/** A copy in the asked order. Unknown track numbers and years go to the end; ties use pinyin. */
export function sortSongs<T extends Sortable>(list: readonly T[], order: SongOrder): T[] {
  const out = [...list];
  switch (order) {
    case 'track': return hasTrack(list) ? out.sort(byTrack) : out;
    case 'old': return hasYear(list) ? out.sort(byOld) : out;
    case 'new': return hasYear(list) ? out.sort((a, b) => -byOld(a, b)) : out;
    case 'pinyin': return out.sort(byName);
    case 'reverse': return out.sort((a, b) => -byName(a, b));
    default: return out;
  }
}

const KEY = 'trackferry.song-order.';

/** The remembered choice for one list; 'default' is what the source gave us. */
export function readOrder(scope: string): SongOrder {
  try {
    const v = localStorage.getItem(KEY + scope);
    return v === 'track' || v === 'old' || v === 'new' || v === 'pinyin' || v === 'reverse' || v === 'default' ? v : 'default';
  } catch { return 'default'; }
}

export function writeOrder(scope: string, order: SongOrder) {
  try { localStorage.setItem(KEY + scope, order); } catch { /* this visit only */ }
}
