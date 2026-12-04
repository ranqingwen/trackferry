import { api, type Collection, type HereListed, type OnlineSong, type Single } from './api';
import { HERE } from './ear';
import { commandTV, tvID } from './tv';
import { setTook } from './took';
import { cancelPendingList, listHere, playHere, playListHere, playOnlineHere, type HereSong } from './here';

type Snapshot = { list: string; tracks: HereListed[] };
export type ListPlayback =
  | { collection: Collection; start?: number; snapshot?: Snapshot }
  | { picks: Snapshot; start?: number };
/** Online songs that belong together, in their order: an artist's or an album's, from a typed search. */
export type OnlinePlayback = { online: { list: string; songs: OnlineSong[] }; start: number };
export type Playback = ListPlayback | OnlinePlayback | { single: Single; song: Omit<HereSong, 'n'> };

let sending: AbortController | undefined;

/** The same selection drives both outputs. A newer play supersedes an unresolved one. */
export async function playOn(output: string, what: Playback, how: 'now' | 'next' | 'last' = 'now'): Promise<'started' | 'queued' | undefined> {
  sending?.abort();
  setTook();
  sending = undefined;
  cancelPendingList();
  if (output === HERE) {
    if ('online' in what) { playOnlineHere(what.online.list, what.online.songs, what.start); return 'started'; }
    if ('single' in what) return playHere(what.song, how) ? 'queued' : 'started';
    if ('picks' in what) playListHere(what.picks.list, what.picks.tracks, what.start, true);
    else if (what.snapshot) playListHere(what.snapshot.list, what.snapshot.tracks, what.start);
    else if (!await listHere(what.collection, what.start)) return;
    return 'started';
  }

  const controller = new AbortController();
  sending = controller;
  try {
    const tv = tvID(output);
    if (tv) {
      if ('online' in what) {
        await commandTV(tv, { action: 'load', items: what.online.songs.map((x) => ({ online: x.key, title: x.title, artist: x.artist })), index: what.start }, controller.signal);
      } else if ('single' in what) {
        const item = what.single.source === 'track' ? { id: what.single.track_id } : { online: what.single.id, title: what.song.title, artist: what.song.artist };
        await commandTV(tv, { action: how === 'now' ? 'load' : 'insert', items: [item], queue_mode: how === 'now' ? undefined : how }, controller.signal);
      } else {
        const selection = 'picks' in what ? { source: 'picks', track_ids: what.picks.tracks.map((t) => t.id) } : {
          source: what.collection.source,
          source_id: 'id' in what.collection ? what.collection.id : undefined,
          name: 'name' in what.collection ? what.collection.name : undefined,
        };
        await commandTV(tv, { action: 'load', ...selection, track_id: what.start }, controller.signal);
      }
      return how === 'now' ? 'started' : 'queued';
    }
    if ('online' in what) {
      const r = await api.play(output, { source: 'songs', list: what.online.list, songs: what.online.songs.map((x) => ({ key: x.key, title: x.title, artist: x.artist })), start: what.start }, controller.signal);
      if (controller.signal.aborted) return;
      setTook(r.took);
    } else if ('single' in what && how !== 'now') {
      const r = await api.queueSong(output, what.single, how, controller.signal);
      if (controller.signal.aborted) return;
      if (r.queued) return 'queued';
    } else {
      const send = 'single' in what ? what.single
        : { ...('collection' in what ? what.collection : { source: 'picks' as const, track_ids: what.picks.tracks.map((t) => t.id) }), track_id: what.start };
      const r = await api.play(output, send, controller.signal);
      if (controller.signal.aborted) return;
      setTook(r.took);
    }
    return 'started';
  } catch (error) {
    if (!controller.signal.aborted) throw error;
  } finally {
    if (sending === controller) sending = undefined;
  }
}
