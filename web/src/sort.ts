/** How a list of songs is shown — and, just as important, played: the play button takes
    the same order the eye sees. Kept per list so an album and a singer remember separately. */
export type SongOrder = 'default' | 'track' | 'random' | 'old' | 'new' | 'pinyin' | 'reverse';

export type Sortable = { title: string; track?: number; year?: number };

const collator = new Intl.Collator('zh-Hans-CN-u-co-pinyin', { numeric: true, sensitivity: 'base' });
const byName = (a: Sortable, b: Sortable) => collator.compare(a.title, b.title);
/** Known track numbers first, in their own order; the ones without a number stay as they came. */
const byTrack = (a: Sortable, b: Sortable) => (a.track || 9999) - (b.track || 9999);
const byOld = (a: Sortable, b: Sortable) => (a.year || 9999) - (b.year || 9999) || byName(a, b);

export const hasTrack = (list: readonly Sortable[]) => list.length > 0 && list.every((s) => (s.track ?? 0) > 0);
export const hasYear = (list: readonly Sortable[]) => list.some((s) => (s.year ?? 0) > 0);

/** A shuffled copy. The seed decides the draw, so the same list keeps its order while it is
    being read; asking for a random order again comes with a new seed. */
export function draw<T>(list: readonly T[], seed: number): T[] {
  const out = [...list];
  let s = (seed >>> 0) || 1;
  for (let i = out.length - 1; i > 0; i--) {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    const at = Math.floor((((t ^ (t >>> 14)) >>> 0) / 4294967296) * (i + 1));
    [out[i], out[at]] = [out[at], out[i]];
  }
  return out;
}

/** A copy in the asked order. Unknown track numbers and years go to the end; ties use pinyin. */
export function sortSongs<T extends Sortable>(list: readonly T[], order: SongOrder, seed = 1): T[] {
  const out = [...list];
  switch (order) {
    case 'track': return out.sort(byTrack);
    case 'random': return draw(out, seed);
    case 'old': return hasYear(list) ? out.sort(byOld) : out;
    case 'new': return hasYear(list) ? out.sort((a, b) => -byOld(a, b)) : out;
    case 'pinyin': return out.sort(byName);
    case 'reverse': return out.sort((a, b) => -byName(a, b));
    default: return out;
  }
}

/** How the albums of one artist are shown: oldest first (the default), newest first, or by
    name — pinyin order for Chinese, the collator's for the rest. */
export type AlbumOrder = 'default' | 'old' | 'new' | 'name' | 'reverse';

export type AlbumSortable = { name: string; year?: number };

const byAlbumName = (a: AlbumSortable, b: AlbumSortable) => collator.compare(a.name, b.name);
/** Dated albums first, oldest to newest; the undated ones after them, by name. */
const byAlbumYear = (a: AlbumSortable, b: AlbumSortable) => {
  const x = a.year || 0, y = b.year || 0;
  if (!x || !y) return (x ? 0 : 1) - (y ? 0 : 1) || byAlbumName(a, b);
  return x - y || byAlbumName(a, b);
};
/** Newest first; the undated ones still last, not first. */
const byAlbumNew = (a: AlbumSortable, b: AlbumSortable) => {
  const x = a.year || 0, y = b.year || 0;
  if (!x || !y) return (x ? 0 : 1) - (y ? 0 : 1) || byAlbumName(a, b);
  return y - x || byAlbumName(a, b);
};

export const hasAlbumYear = (list: readonly AlbumSortable[]) => list.some((a) => (a.year ?? 0) > 0);

/** A copy in the asked order. Albums without a year go last; ties use the name. */
export function sortAlbums<T extends AlbumSortable>(list: readonly T[], order: AlbumOrder): T[] {
  const out = [...list];
  switch (order) {
    case 'old': return hasAlbumYear(list) ? out.sort(byAlbumYear) : out;
    case 'new': return hasAlbumYear(list) ? out.sort(byAlbumNew) : out;
    case 'name': return out.sort(byAlbumName);
    case 'reverse': return out.sort((a, b) => -byAlbumName(a, b));
    default: return out;
  }
}

/** The year an album came out, as its songs tell it: the earliest one any of them names. */
export const albumYear = (years: readonly (number | undefined)[]) => {
  const known = years.filter((y): y is number => !!y && y > 0);
  return known.length ? Math.min(...known) : undefined;
};

const KEY = 'trackferry.song-order.';
const AKEY = 'trackferry.album-order.';

/** The remembered choice for one list; 'default' is what the source gave us. */
export function readOrder(scope: string): SongOrder {
  try {
    const v = localStorage.getItem(KEY + scope);
    return v === 'track' || v === 'random' || v === 'old' || v === 'new' || v === 'pinyin' || v === 'reverse' || v === 'default' ? v : 'default';
  } catch { return 'default'; }
}

export function writeOrder(scope: string, order: SongOrder) {
  try { localStorage.setItem(KEY + scope, order); } catch { /* this visit only */ }
}

/** The remembered album order for one artist: oldest first, unless asked otherwise. */
export function readAlbumOrder(scope: string): AlbumOrder {
  try {
    const v = localStorage.getItem(AKEY + scope);
    return v === 'new' || v === 'name' || v === 'reverse' ? v : 'old';
  } catch { return 'old'; }
}

export function writeAlbumOrder(scope: string, order: AlbumOrder) {
  try { localStorage.setItem(AKEY + scope, order); } catch { /* this visit only */ }
}
