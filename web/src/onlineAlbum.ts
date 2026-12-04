import { useEffect, useState } from 'react';
import { api, type OnlineAlbum } from './api';

/** One of a platform's albums, asked for by its own ID. Only the album itself says what a search
    answer leaves out: the track numbers, the release year and how many songs there really are.
    Answers are kept a while, and only a few lookups run at once. */
const TTL = 10 * 60_000;
/** A failed lookup is remembered only a little while: the album itself may be slow, not gone. */
const FAIL = 60_000;
type Entry = { at: number; album: OnlineAlbum | null };
const cache = new Map<string, Entry>();
const pending = new Map<string, Promise<OnlineAlbum | null>>();
let active = 0;
const waiting: (() => void)[] = [];

const keyOf = (source: string, id: string, meta: boolean) => `${source}\u0000${id}\u0000${meta ? 'm' : 's'}`;

async function slot() {
  if (active >= 3) await new Promise<void>((done) => waiting.push(done));
  active++;
}
function free() {
  active--;
  waiting.shift()?.();
}

export function knownAlbum(source: string, id: string, meta: boolean): OnlineAlbum | null {
  const e = cache.get(keyOf(source, id, meta));
  return e && Date.now() - e.at < TTL ? e.album : null;
}

export function loadAlbum(source: string, id: string, meta: boolean): Promise<OnlineAlbum | null> {
  const key = keyOf(source, id, meta);
  const hit = cache.get(key);
  if (hit && Date.now() - hit.at < TTL && hit.album) return Promise.resolve(hit.album);
  const running = pending.get(key);
  if (running) return running;
  const job = (async () => {
    await slot();
    try {
      const album = await api.onlineAlbum(source, id, meta);
      cache.set(key, { at: Date.now(), album });
      return album;
    } catch {
      cache.set(key, { at: Date.now() - (TTL - FAIL), album: null });
      return null;
    } finally {
      free();
      pending.delete(key);
    }
  })();
  pending.set(key, job);
  return job;
}

/** What is known of one album: the year it came out, and how many songs it holds. */
export function useAlbumFacts(source: string, id: string | undefined, enabled = true) {
  const [a, setA] = useState<OnlineAlbum | null>(() => (id ? knownAlbum(source, id, true) : null));
  useEffect(() => {
    if (!id || !enabled) return;
    let on = true;
    const hit = knownAlbum(source, id, true);
    if (hit) setA(hit);
    void loadAlbum(source, id, true).then((v) => { if (on && v) setA(v); });
    return () => { on = false; };
  }, [source, id, enabled]);
  return a;
}

/** The albums of a shelf, each asked for its year and size in turn: at most 40 lookups, so a
    singer with a hundred albums does not send a hundred requests. */
export function useAlbumFactsFor(list: { key: string; source: string; albumId?: string }[]) {
  const [facts, setFacts] = useState<Record<string, { year?: number; count?: number }>>({});
  const ids = list.map((a) => `${a.key}\u0000${a.albumId ?? ''}`).join('\n');
  useEffect(() => {
    let on = true;
    let at = 0;
    const queue = list.filter((a) => a.albumId).slice(0, 40);
    const worker = async () => {
      while (at < queue.length) {
        const x = queue[at++];
        if (!x.albumId) continue;
        const got = await loadAlbum(x.source, x.albumId, true);
        if (!on || !got) continue;
        setFacts((f) => ({ ...f, [x.key]: { year: got.year, count: got.count } }));
      }
    };
    void Promise.all([worker(), worker(), worker()]);
    return () => { on = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ids]);
  return facts;
}
