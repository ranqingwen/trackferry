import type { OnlineSong } from './api';
import { singers as people } from './copy';

/** An artist or an album as one online source has it, with its songs: each song once (the copy
    that can be played first), in the order the platforms gave them. The same singer on 网易云 and
    on 酷狗 are two of these — pages show one source at a time so albums do not mix copies. */
export type Gathered = { id: string; kind: 'artist' | 'album'; name: string; artist?: string; source: OnlineSong['source']; cover?: string; albumId?: string; songs: OnlineSong[] };

export const low = (s: string) => s.toLowerCase().replace(/\s+/g, '');

/** Every word of the search is in the text. */
export const holds = (text: string | undefined, key: string) => { const t = low(text ?? ''); return !!t && key.split(/\s+/).every((w) => t.includes(low(w))); };

/** The artists and albums a page of online songs names, each with its songs, one group per source. */
export function gather(songs: OnlineSong[], key: string, by: 'artist' | 'album'): Gathered[] {
  const groups = new Map<string, Gathered & { seen: Map<string, number>; at: number }>();
  for (const [i, x] of songs.entries()) {
    const lead = people(x.artist)[0];
    const under = by === 'artist' ? people(x.artist).filter((a) => holds(a, key)) : x.album && holds(x.album, key) ? [x.album] : [];
    for (const name of under) {
      const id = `${x.source}\u0000${by === 'artist' ? low(name) : `${low(name)}\u0000${low(lead ?? '')}`}`;
      let g = groups.get(id);
      if (!g) groups.set(id, g = { id, kind: by, name, artist: by === 'album' ? lead : undefined, source: x.source, songs: [], seen: new Map(), at: i });
      const t = `${x.track ?? 0}\u0000${low(x.title)}`;
      const at = g.seen.get(t);
      if (at === undefined) { g.seen.set(t, g.songs.length); g.songs.push(x); } else if (g.songs[at].restricted && !x.restricted) g.songs[at] = x;
      g.cover ||= x.cover;
      g.albumId ||= x.album_id;
    }
  }
  // Sources earlier in the answers first (that is the order the settings list them in); then the
  // fuller one. Only what can be played.
  return [...groups.values()]
    .sort((a, b) => a.at - b.at || b.songs.length - a.songs.length)
    .map(({ seen: _, at: __, ...g }) => g)
    .filter((g) => g.songs.some((x) => !x.restricted));
}

export const listName = (g: Gathered) => (g.kind === 'artist' ? `${g.name}的歌` : `专辑“${g.name}”`);

/** What the search already gathered for a card, kept a few minutes so that its page opens at once. */
const KEPT = 5 * 60_000;
const kept = new Map<string, { at: number; songs: OnlineSong[]; albumId?: string }>();
const keyOf = (kind: 'artist' | 'album', name: string, artist?: string, source?: string) =>
  `${kind}\u0000${low(name)}\u0000${low(artist ?? '')}\u0000${low(source ?? '')}`;

export function keepGathered(g: Gathered) {
  if (kept.size >= 20) kept.delete(kept.keys().next().value!);
  kept.set(keyOf(g.kind, g.name, g.artist, g.source), { at: Date.now(), songs: g.songs, albumId: g.albumId });
}

/** The songs kept for this very page; a page of another source of the same name is not kept. */
export function keptGathered(kind: 'artist' | 'album', name: string, artist?: string, source?: string): OnlineSong[] | null {
  const k = kept.get(keyOf(kind, name, artist, source));
  return k && Date.now() - k.at < KEPT ? k.songs : null;
}

/** The platform's own ID of the album this page is about, when the search that led here said it:
    an album page asks for the album itself, which is the only place its track numbers are. */
export function keptAlbumId(kind: 'artist' | 'album', name: string, artist?: string, source?: string): string | undefined {
  const k = kept.get(keyOf(kind, name, artist, source));
  return k && Date.now() - k.at < KEPT ? k.albumId : undefined;
}
