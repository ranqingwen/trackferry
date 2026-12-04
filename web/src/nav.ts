import { flushSync } from 'react-dom';

export type Page = 'welcome' | 'home' | 'search' | 'flow' | 'say' | 'library' | 'speakers' | 'account' | 'more' | 'tv' | 'charts' | 'online';
export type CatalogKind = 'artists' | 'albums';
export type CatalogSort = 'name' | 'tracks' | 'added';
export interface Place {
  page: Page;
  kind?: 'album' | 'artist' | CatalogKind | 'playlist' | 'favorites' | 'playlists' | 'missing';
  id?: string;
  catalogPage?: number;
  sort?: CatalogSort;
  /** An online album's singer: the platforms name albums after the singer, not with an id. */
  artist?: string;
  /** Which online source a page shows: one singer is a different page per source. */
  src?: string;
  /** The platform's own album id, when the search that led here knew it. */
  albumId?: string;
}

export function catalogSort(kind: CatalogKind, sort?: string): CatalogSort {
  return sort === 'name' || sort === 'tracks' ? sort : kind === 'artists' ? 'tracks' : 'added';
}

export function isLibraryCatalog(place: Place | null) {
  return place?.page === 'library' && (place.kind === 'artists' || place.kind === 'albums');
}

const pages: Page[] = ['welcome', 'home', 'search', 'flow', 'say', 'library', 'speakers', 'account', 'more', 'tv', 'charts', 'online'];

export function readPlace(): Place | null {
  const hash = location.hash.replace(/^#\/?/, '');
  const catalog = /^library\/(artists|albums)(?:\?(.*))?$/.exec(hash);
  if (catalog) {
    const kind = catalog[1] as CatalogKind;
    const query = new URLSearchParams(catalog[2]);
    const rawPage = query.get('page') ?? '';
    const page = Number(rawPage);
    return { page: 'library', kind, catalogPage: /^\d+$/.test(rawPage) && Number.isSafeInteger(page) && page > 0 ? page : 1, sort: catalogSort(kind, query.get('sort') ?? undefined) };
  }
  const [p, kind, ...rest] = hash.split('/');
  const page = p === 'commands' ? 'home' : (p as Page);
  if (!pages.includes(page)) return null;
  // 榜单 had been under 曲库: those links still lead there.
  if (page === 'library' && kind === 'charts') return { page: 'charts', id: /^[a-z]+$/.test(rest[0] ?? '') ? rest[0] : undefined };
  if (page === 'charts') {
    const at = [kind, rest[0]].filter((x) => x && /^[a-z0-9]+$/.test(x)).join('/');
    return at ? { page, id: at } : { page };
  }
  // An artist or an album as the online sources have it: #/online/album/<album>/<artist>/<source>
  // and #/online/artist/<artist>/<source>. The last part is always the source.
  if (page === 'online' && (kind === 'artist' || kind === 'album') && rest.length) {
    try {
      // 专辑页还会带上平台自己的 ID（?id=）：没有它，页一刷新就只剩歌名可猜，
      // 而网易云和洛雪的《JJ陆》不是同一张，猜错就翻出别人家的曲目。
      const last = rest[rest.length - 1];
      const cut = last.indexOf('?');
      const tail = cut >= 0 ? last.slice(0, cut) : last;
      const albumId = cut >= 0 ? new URLSearchParams(last.slice(cut + 1)).get('id') ?? undefined : undefined;
      const parts = [...rest.slice(0, -1), tail].map(decodeURIComponent);
      const src = parts.length > 1 ? parts[parts.length - 1] : undefined;
      const body = parts.length > 1 ? parts.slice(0, -1) : parts;
      const [name, artist] = kind === 'album' ? [body[0], body[1]] : [body[0], undefined];
      if (!name) return { page: 'search' };
      return { page, kind, id: name, artist, src, albumId };
    } catch { return { page: 'search' }; }
  }
  if (page === 'library' && (kind === 'album' || kind === 'artist' || kind === 'playlist') && rest.length) {
    try { return { page, kind, id: decodeURIComponent(rest.join('/')) }; } catch { return { page }; }
  }
  if (page === 'library' && (kind === 'missing' || kind === 'favorites' || kind === 'playlists')) return { page, kind };
  if (page === 'tv' && /^[a-f0-9]{32}$/.test(kind ?? '')) return { page: 'home', id: kind };
  if (page === 'flow' && /^r?\d+$/.test(kind ?? '')) return { page, id: kind };
  return { page };
}

export function href(p: Place) {
  if (p.page === 'online' && p.id) {
    const parts = [encodeURIComponent(p.id)];
    if (p.kind === 'album' && p.artist) parts.push(encodeURIComponent(p.artist));
    if (p.src) parts.push(encodeURIComponent(p.src) + (p.albumId ? `?id=${encodeURIComponent(p.albumId)}` : ''));
    else if (p.albumId) parts.push(`?id=${encodeURIComponent(p.albumId)}`);
    return `#/online/${p.kind === 'album' ? 'album' : 'artist'}/${parts.join('/')}`;
  }
  if (p.page === 'flow' && p.id) return `#/flow/${p.id}`;
  if (p.page === 'charts' && p.id) return `#/charts/${p.id}`; // 平台/榜单，都是小写字母
  if (p.page === 'library' && (p.kind === 'artists' || p.kind === 'albums')) {
    const query = new URLSearchParams();
    const sort = catalogSort(p.kind, p.sort);
    if (sort !== catalogSort(p.kind)) query.set('sort', sort);
    if (p.catalogPage && p.catalogPage > 1) query.set('page', String(p.catalogPage));
    return `#/library/${p.kind}${query.size ? `?${query}` : ''}`;
  }
  return `#/${p.page}${p.kind ? `/${p.kind}${p.id ? `/${encodeURIComponent(p.id)}` : ''}` : ''}`;
}

type VT = Document & { startViewTransition?: (f: () => void) => { finished: Promise<void>; ready: Promise<void>; updateCallbackDone: Promise<void> } };

/** Runs a state change as a view transition; `from` morphs into the element named "hero". */
export function morph(change: () => void, from?: Element | null) {
  const d = document as VT;
  const el = from as HTMLElement | null | undefined;
  // On a phone a transition freezes the whole screen to photograph it; only a cover that flies is worth that.
  // The press is painted first, then the page changes.
  if (!el && matchMedia('(max-width: 760px)').matches && !document.hidden) {
    let done = false;
    const go = () => { if (!done) { done = true; flushSync(change); } };
    requestAnimationFrame(() => setTimeout(go));
    setTimeout(go, 80); // frames may be held back
    return;
  }
  if (!d.startViewTransition || document.hidden || matchMedia('(prefers-reduced-motion: reduce)').matches) return change();
  if (el) el.style.viewTransitionName = 'hero';
  const t = d.startViewTransition(() => {
    if (el) el.style.viewTransitionName = '';
    flushSync(change);
  });
  for (const p of [t.ready, t.finished, t.updateCallbackDone]) p.catch(() => {});
}
