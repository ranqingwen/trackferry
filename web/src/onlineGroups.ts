import type { OnlineSong } from './api';
import { singers as people } from './copy';

/** An artist or an album the words name, with its songs found online: each song once (the copy
    that can be played first), in the order the platforms gave them. */
export type Gathered = { id: string; kind: 'artist' | 'album'; name: string; artist?: string; cover?: string; songs: OnlineSong[] };

export const low = (s: string) => s.toLowerCase().replace(/\s+/g, '');

/** Every word of the search is in the text. */
export const holds = (text: string | undefined, key: string) => { const t = low(text ?? ''); return !!t && key.split(/\s+/).every((w) => t.includes(low(w))); };

/** The artists and albums a page of online songs names, each with its songs. */
export function gather(songs: OnlineSong[], key: string, by: 'artist' | 'album'): Gathered[] {
  const groups = new Map<string, Gathered & { seen: Map<string, number> }>();
  for (const x of songs) {
    const lead = people(x.artist)[0];
    const under = by === 'artist' ? people(x.artist).filter((a) => holds(a, key)) : x.album && holds(x.album, key) ? [x.album] : [];
    for (const name of under) {
      const id = by === 'artist' ? low(name) : `${low(name)}\u0000${low(lead ?? '')}`;
      let g = groups.get(id);
      if (!g) groups.set(id, g = { id, kind: by, name, artist: by === 'album' ? lead : undefined, songs: [], seen: new Map() });
      const at = g.seen.get(low(x.title));
      if (at === undefined) { g.seen.set(low(x.title), g.songs.length); g.songs.push(x); } else if (g.songs[at].restricted && !x.restricted) g.songs[at] = x;
      g.cover ||= x.cover;
    }
  }
  // Only what can be played; the one with most songs first, equal ones as they came.
  const free = (g: Gathered) => g.songs.filter((x) => !x.restricted).length;
  return [...groups.values()].map(({ seen: _, ...g }) => g).filter(free).sort((a, b) => free(b) - free(a));
}

export const listName = (g: Gathered) => (g.kind === 'artist' ? `${g.name}的歌` : `专辑“${g.name}”`);

/** What the search already gathered for a card, kept a few minutes so that its page opens at once. */
const KEPT = 5 * 60_000;
const kept = new Map<string, { at: number; songs: OnlineSong[] }>();
const keyOf = (kind: 'artist' | 'album', name: string, artist?: string) => `${kind}\u0000${low(name)}\u0000${low(artist ?? '')}`;

export function keepGathered(g: Gathered) {
  if (kept.size >= 20) kept.delete(kept.keys().next().value!);
  kept.set(keyOf(g.kind, g.name, g.artist), { at: Date.now(), songs: g.songs });
}

export function keptGathered(kind: 'artist' | 'album', name: string, artist?: string): OnlineSong[] | null {
  const k = kept.get(keyOf(kind, name, artist));
  return k && Date.now() - k.at < KEPT ? k.songs : null;
}
