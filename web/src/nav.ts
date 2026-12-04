import { flushSync } from 'react-dom';

export type Page = 'welcome' | 'home' | 'search' | 'flow' | 'say' | 'library' | 'speakers' | 'account' | 'more' | 'tv' | 'charts' | 'online';
/** `artist` is who an online album is by: the platforms name albums after the singer, not with an id.
    `src` is which online source a page shows, as one singer is a different page per source. */
export interface Place { page: Page; kind?: 'album' | 'artist' | 'playlist' | 'favorites' | 'playlists' | 'missing'; id?: string; artist?: string; src?: string }

const pages: Page[] = ['welcome', 'home', 'search', 'flow', 'say', 'library', 'speakers', 'account', 'more', 'tv', 'charts', 'online'];

export function readPlace(): Place | null {
  const [p, kind, ...rest] = location.hash.replace(/^#\/?/, '').split('/');
  const page = p === 'commands' ? 'home' : (p as Page);
  if (!pages.includes(page)) return null;
  // 榜单 had been under 曲库: those links still lead there.
  if (page === 'library' && kind === 'charts') return { page: 'charts', id: /^[a-z]+$/.test(rest[0] ?? '') ? rest[0] : undefined };
  if (page === 'charts') {
    const at = [kind, rest[0]].filter((x) => x && /^[a-z0-9]+$/.test(x)).join('/');
    return at ? { page, id: at } : { page };
  }
  if (page === 'library' && (kind === 'album' || kind === 'artist' || kind === 'playlist') && rest.length) {
    try { return { page, kind, id: decodeURIComponent(rest.join('/')) }; } catch { return { page }; }
  }
  if (page === 'library' && (kind === 'missing' || kind === 'favorites' || kind === 'playlists')) return { page, kind };
  // An artist or an album as the online sources have it: #/online/album/<album>/<artist>/<source>
  if (page === 'online' && (kind === 'artist' || kind === 'album') && rest.length) {
    try {
      const place: Place = { page, kind, id: decodeURIComponent(rest[0]) };
      if (kind === 'album' && rest[1]) place.artist = decodeURIComponent(rest[1]);
      const tail = kind === 'album' ? rest[2] : rest[1];
      if (tail) place.src = decodeURIComponent(tail);
      return place;
    } catch { return { page }; }
  }
  if (page === 'tv' && /^[a-f0-9]{32}$/.test(kind ?? '')) return { page: 'home', id: kind };
  if (page === 'flow' && /^r?\d+$/.test(kind ?? '')) return { page, id: kind };
  return { page };
}

export function href(p: Place) {
  if (p.page === 'flow' && p.id) return `#/flow/${p.id}`;
  if (p.page === 'charts' && p.id) return `#/charts/${p.id}`; // 平台/榜单，都是小写字母
  if (p.page === 'online' && p.id) {
    const mid = p.kind === 'album' && p.artist ? `/${encodeURIComponent(p.artist)}` : '';
    return `#/online/${p.kind ?? 'artist'}/${encodeURIComponent(p.id)}${mid}${p.src ? `/${encodeURIComponent(p.src)}` : ''}`;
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
