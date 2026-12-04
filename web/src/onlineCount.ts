import { useEffect, useState } from 'react';
import { api, type OnlineSong } from './api';
import { singers as people } from './copy';
import { holds, low } from './onlineGroups';

/** An album's real length, asked for by its own name instead of guessed from a singer search.
    Searching 周杰伦 only brings a few songs of 十一月的萧邦; searching the album itself brings
    the whole list. Result is cached, and at most three of these lookups run at once. */
const TTL = 10 * 60_000;
type Entry = { at: number; value: number | null };
const cache = new Map<string, Entry>();
const pending = new Map<string, Promise<number | null>>();
let active = 0;
const waiting: (() => void)[] = [];

const keyOf = (album: string, artist: string, source: string) => `${low(album)}\u0000${low(artist)}\u0000${low(source)}`;

async function slot() {
  if (active >= 3) await new Promise<void>((done) => waiting.push(done));
  active++;
}
function free() {
  active--;
  waiting.shift()?.();
}

export function knownAlbumCount(album: string, artist: string, source: string): number | null {
  const e = cache.get(keyOf(album, artist, source));
  return e && Date.now() - e.at < TTL ? e.value : null;
}

export function loadAlbumCount(album: string, artist: string, source: string): Promise<number | null> {
  const key = keyOf(album, artist, source);
  const hit = cache.get(key);
  if (hit && Date.now() - hit.at < TTL && hit.value !== null) return Promise.resolve(hit.value);
  const running = pending.get(key);
  if (running) return running;
  const job = (async () => {
    await slot();
    try {
      const r = await api.searchOnline(`${album} ${artist}`.trim(), 1);
      const seen = new Map<string, OnlineSong>();
      for (const s of r.songs) {
        if (source && s.source !== source) continue;
        if (!s.album || !holds(s.album, album)) continue;
        if (artist && !people(s.artist).some((a) => holds(a, artist))) continue;
        const k = `${s.source}\u0000${s.track ?? 0}\u0000${low(s.title)}`;
        if (!seen.has(k)) seen.set(k, s);
      }
      const value = seen.size || null;
      cache.set(key, { at: Date.now(), value });
      return value;
    } catch {
      return null;
    } finally {
      free();
      pending.delete(key);
    }
  })();
  pending.set(key, job);
  return job;
}

/** Live count for one album tile: the count found in this search until the album itself is asked. */
export function useAlbumCount(album: string, artist: string, source: string, rough: number, enabled = true) {
  const [n, setN] = useState<number | null>(() => knownAlbumCount(album, artist, source));
  useEffect(() => {
    if (!enabled) return;
    let on = true;
    setN(knownAlbumCount(album, artist, source));
    loadAlbumCount(album, artist, source).then((v) => { if (on && v !== null) setN(v); });
    return () => { on = false; };
  }, [album, artist, source, enabled]);
  return n ?? rough;
}
