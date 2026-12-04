import { useEffect, useRef, useState } from 'react';
import { api, ApiError, type Album, type Artist, type Collection, type Device, type HereListed, type OnlineShelf, type OnlineSong, type Track, shelfList } from '../api';
import { AddToSheet } from '../components/AddTo';
import { Cover } from '../components/Cover';
import { Heart } from '../components/Heart';
import { useOnline, useShelves } from '../components/Online';
import { Segments } from '../components/Segments';
import { Sheet } from '../components/Sheet';
import { SourceIcon } from '../components/SourceIcon';
import { SpeakerChip } from '../components/SpeakerChip';
import { useToast } from '../components/Toast';
import { deviceTitle, length, singer, singers as people } from '../copy';
import { connected, HERE } from '../ear';
import { useTarget } from '../outputs';
import { hereSong, onlineHere, trackHere, useHere } from '../here';
import { onDeck, songOf, useLive } from '../live';
import { href, type Place } from '../nav';
import { playOn } from '../playback';
import { stopLabel } from '../route';
import { activeTV, useTVOutputs } from '../tv';
import { useBackdrop } from '../stage/Stage';
import { tookNote } from '../took';

type Nav = (p: Place, from?: Element | null) => void;
/** A song that can be sent, wherever it is from. */
type Song = { key: string; title: string; artist: string; track?: Track; online?: OnlineSong };
const ofTrack = (t: Track): Song => ({ key: `t${t.id}`, title: t.title, artist: singer(t.artist), track: t });
const ofOnline = (s: OnlineSong): Song => ({ key: s.key, title: s.title, artist: s.artist, online: s });
const listed = (s: Song): HereListed => s.track
  ? { id: s.track.id, title: s.track.title, artist: s.track.artist, album: s.track.album, cover: s.track.cover, duration_ms: s.track.duration_ms ?? 0 }
  : { id: 0, online: s.key, title: s.title, artist: s.artist, album: s.online?.album, cover: s.online?.cover, duration_ms: s.online?.duration_ms ?? 0, source: s.online?.source };

const WORDS = 'trackferry.search.words', SENT = 'trackferry.search.sent';
const read = <T,>(k: string): T[] => { try { const v = JSON.parse(localStorage.getItem(k) ?? '[]'); return Array.isArray(v) ? v : []; } catch { return []; } };
const write = (k: string, v: unknown) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* for this visit only */ } };
/** Rows of the library shown before the rest is asked for. */
const FEW = 8;
let keptQ = '', keptAsked = '', keptSide: 'here' | 'online' = 'here';
type Kind = 'all' | 'song' | 'artist' | 'album';
let keptKind: Kind = 'all';
const KINDS: [Kind, string][] = [['all', '全部'], ['song', '歌曲'], ['artist', '歌手'], ['album', '专辑']];

/** What the search page opens with: looked up online already. */
export function lookFor(w: string) { keptQ = keptAsked = w; keptSide = 'online'; }

const low = (s: string) => s.toLowerCase().replace(/\s+/g, '');

/** 出现最多的那张封面：一个人的头像该是他自己的专辑，而不是某张合辑的封面。 */
const commonest = (covers: Map<string, number>) => {
  let best = '', most = 0;
  for (const [cover, n] of covers) if (n > most) { best = cover; most = n; }
  return best || undefined;
};

/** An artist or an album among the results, wherever it is from: a tap opens its page, the button plays all of it. */
type Group = { key: string; kind: 'artist' | 'album'; name: string; sub: string; cover?: string; artist?: string; to: Place; play?: Collection; playName: string };
const playIcon = <svg viewBox="0 0 12 14" width="11" height="13" aria-hidden="true"><path d="M1 1l10 6-10 6z" fill="currentColor" /></svg>;
const from = (x: OnlineShelf) => (stopLabel as Record<string, string>)[x.source] ?? '';
const shelfGroup = (x: OnlineShelf): Group => {
  const id = shelfList(x);
  // A card opens the source's own page for the singer or the album: 1.17's read-only list of
  // what a search happened to find is not one, and shows nothing the library has not heard.
  const to: Place = x.kind === 'artist'
    ? { page: 'online', kind: 'artist', id: x.name, src: x.source }
    : { page: 'online', kind: 'album', id: x.name, artist: x.artist, src: x.source, albumId: x.id };
  return x.kind === 'artist'
    ? { key: id, kind: 'artist', name: x.name, sub: ['歌手', from(x), x.songs ? `${x.songs} 首` : '', x.albums ? `${x.albums} 张专辑` : ''].filter(Boolean).join('　'), cover: x.cover, to, play: { source: 'playlist', id }, playName: `${x.name}的歌` }
    : { key: id, kind: 'album', name: x.name, sub: ['专辑', x.artist, from(x), x.songs ? `${x.songs} 首` : '', x.released_ms ? String(new Date(x.released_ms).getFullYear()) : ''].filter(Boolean).join('　'), cover: x.cover, artist: x.artist, to, play: { source: 'playlist', id }, playName: `专辑“${x.name}”` };
};

function dots() { return <svg viewBox="0 0 20 20" width="20" height="20" fill="currentColor" aria-hidden="true"><circle cx="4" cy="10" r="1.7" /><circle cx="10" cy="10" r="1.7" /><circle cx="16" cy="10" r="1.7" /></svg>; }

/** Find a song, and a tap has it on the speaker. */
export function Search({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  useBackdrop();
  const [target, setTarget] = useTarget(devices);
  const speaker = connected(devices).find((d) => d.device_id === target);
  const tvs = useTVOutputs();
  const tv = activeTV(target);
  const output = tv?.name ?? (speaker ? deviceTitle(speaker) : undefined);
  const { flows } = useLive();
  const mine = hereSong(useHere());
  const [q, setQ] = useState(keptQ);
  const key = q.trim();
  const [found, setFound] = useState<{ q: string; tracks: Track[]; artists: Artist[]; albums: Album[] } | null>(null);
  const [kind, setKind_] = useState<Kind>(keptKind);
  const setKind = (k: Kind) => { keptKind = k; setKind_(k); };
  const [error, setError] = useState<string | null>(null);
  const [asked, setAsked] = useState({ q: keptAsked, turn: 0 });
  const [side, setSide_] = useState(keptSide);
  const setSide = (v: 'here' | 'online') => { keptSide = v; setSide_(v); };
  const [words, setWords] = useState(() => read<string>(WORDS));
  const [sent, setSent] = useState(() => read<Song>(SENT));
  const [artists, setArtists] = useState<Artist[]>([]);
  const [busy, setBusy] = useState('');
  /** 只看一个在线音源：'' 是全部。洛雪和网易云都答了时，才让人挑。 */
  const [onlySrc, setOnlySrc] = useState<OnlineSong['source'] | ''>('');
  const [more, setMore] = useState<Song | null>(null);
  const [adding, setAdding] = useState<Song | null>(null);
  const [toast, say] = useToast();
  const input = useRef<HTMLInputElement>(null);
  const online = useOnline(key, asked.q, asked.turn);
  const askedHere = side === 'online' && !!key && asked.q === key;
  const albumsOnline = useShelves('album', key, askedHere);

  useEffect(() => { api.shelf().then((s) => setArtists(s.artists ?? [])).catch(() => {}); }, []);
  useEffect(() => { setOnlySrc(''); }, [asked.q]);
  useEffect(() => { if (!keptQ && matchMedia('(hover: hover)').matches) input.current?.focus(); }, []);
  useEffect(() => {
    keptQ = q;
    setError(null);
    if (!key) { setFound(null); return; }
    let on = true;
    const t = setTimeout(() => api.searchLibrary(key).then((r) => on && setFound({ q: key, tracks: r.tracks ?? [], artists: r.artists ?? [], albums: r.albums ?? [] }), (e) => on && setError((e as ApiError).message)), 160);
    return () => { on = false; clearTimeout(t); };
  }, [key]); // eslint-disable-line react-hooks/exhaustive-deps

  const ask = (w = key) => {
    if (!w) return;
    keptAsked = w;
    setAsked((a) => ({ q: w, turn: a.turn + 1 }));
    const next = [w, ...words.filter((x) => x !== w)].slice(0, 12);
    setWords(next);
    write(WORDS, next);
  };
  const look = (w: string) => { setQ(w); ask(w); scrollTo(0, 0); };

  const remember = (s: Song) => {
    const next = [s, ...sent.filter((x) => x.key !== s.key)].slice(0, 12);
    setSent(next);
    write(SENT, next);
    if (key) { const w = [key, ...words.filter((x) => x !== key)].slice(0, 12); setWords(w); write(WORDS, w); }
  };
  /** A song alone, or (row) the row it is in, from it: what a tap on a result plays. */
  const play = async (s: Song, how: 'now' | 'next' | 'last' = 'now', row?: Song[]) => {
    if (busy) return;
    setBusy(s.key);
    const songs = (row ?? []).filter((x) => !x.online?.restricted && !x.online?.dead);
    const start = songs.findIndex((x) => x.key === s.key);
    try {
      const result = await playOn(target, how === 'now' && songs.length > 1 && start >= 0
        ? { rows: { list: `搜“${key}”`, songs: songs.map(listed) }, start }
        : s.track
          ? { single: { source: 'track', track_id: s.track.id }, song: trackHere(s.track) }
          : { single: { source: 'online', id: s.key, title: s.title, artist: s.artist }, song: onlineHere(s.online!) }, how);
      if (result === 'queued') say({ tone: 'ok', text: `《${s.title}》已排到${how === 'next' ? '下一首' : '队尾'}` });
      else if (result === 'started' && output) say({ tone: 'ok', text: tv ? `${output} 已确认播放` : `已送往${output}${tookNote()}` });
      if (result) remember(s);
    } catch (e) {
      const x = e as ApiError;
      if (x.code === 'gone' || x.code === 'no_track') look(`${s.title} ${s.artist}`.trim());
      else say({ tone: 'bad', text: x.message });
    } finally {
      setBusy('');
    }
  };
  const send = async (collection: Collection, name: string) => {
    setBusy(name);
    try {
      if (await playOn(target, { collection }) && output) say({ tone: 'ok', text: `${name}已送往${output}${tookNote()}` });
    } catch (e) { say({ tone: 'bad', text: (e as Error).message }); } finally { setBusy(''); }
  };

  const on = target && target !== HERE ? onDeck(flows, target) : null;
  const song = target === HERE ? mine : tv ? { ...tv.playback.current, track_id: tv.playback.current.id } : on && songOf(on);
  const sounds = (s: Song) => !!song && (s.track ? song.track_id === s.track.id : !song.track_id && low(song.title ?? '') === low(s.title) && low(song.artist ?? '') === low(s.artist));

  const tracks = found?.tracks ?? [];
  const near = tracks.some((t) => t.near); // nothing matched as typed: these differ by one character
  // 歌手和专辑按名字在整个曲库里找，不再只从前几首歌里拼；差一个字的结果才退回从歌里拼。
  let singers: { name: string; cover?: string; tracks?: number }[] = found?.artists ?? [];
  let albums: Album[] = found?.albums ?? [];
  if (near || (!singers.length && !albums.length)) {
    const s2: typeof singers = [], a2: Album[] = [];
    for (const t of tracks) {
      if (t.album_id && t.album && low(t.album).includes(low(key)) && !a2.some((a) => a.id === t.album_id)) a2.push({ id: t.album_id, name: t.album, artist: t.artist, cover: t.cover ?? '', tracks: 0, added_ms: 0 });
      for (const a of people(t.artist)) if ( (near || low(a).includes(low(key))) && !s2.some((x) => low(x.name) === low(a))) s2.push({ name: a, cover: t.cover });
    }
    if (!singers.length) singers = s2;
    if (!albums.length) albums = a2;
  }
  const songsOnline = online.res?.songs ?? [];
  const here = side === 'here';
  // 答了的音源，按答的先后排；只有一个时不必让人挑。
  const answering = [...new Set(songsOnline.map((s) => s.source))];
  const only = onlySrc && answering.includes(onlySrc) ? onlySrc : '';
  const pool = only ? songsOnline.filter((s) => s.source === only) : songsOnline;
  // 在线歌手从搜到的歌里归堆，和旧版一样：平台的歌手接口会把一串变体一起交上来
  // （林俊杰u、66、FM…），名字对不上号，点进去还是同一个人的歌。
  // 名字也得和搜的词对得上：搜「周杰伦」时，结果里的翻唱、合唱、DJ 版的人不算歌手。
  const terms = key.split(/\s+/).map(low).filter(Boolean);
  const onlineSingers = (() => {
    type Hit = { name: string; covers: Map<string, number>; sources: OnlineSong['source'][]; songs: number };
    const group = (keep: (a: string) => boolean) => {
      const m = new Map<string, Hit>();
      for (const s of pool) {
        for (const a of people(s.artist)) {
          const k = low(a);
          if (!k || !keep(a)) continue;
          let had = m.get(k);
          if (!had) m.set(k, had = { name: a, covers: new Map(), sources: [], songs: 0 });
          had.songs++;
          if (!had.sources.includes(s.source)) had.sources.push(s.source);
          if (s.cover) had.covers.set(s.cover, (had.covers.get(s.cover) ?? 0) + 1);
        }
      }
      // 头像用登场最多的那张封面：一首合辑里的歌不该决定这个人长什么样。
      return [...m.values()].map((h) => ({ name: h.name, songs: h.songs, sources: h.sources, cover: commonest(h.covers) }));
    };
    // 先要每个词都在名字里；对不上再放宽到有一个词在；搜的是歌名（歌手名完全对不上）时，
    // 退回这些歌的主唱 —— 搜「稻香」也该给出周杰伦。
    const strict = group((a) => { const t = low(a); return !!t && terms.every((w) => t.includes(w)); });
    if (strict.length) return strict;
    const loose = group((a) => { const t = low(a); return !!t && terms.some((w) => t.includes(w)); });
    if (loose.length) return loose;
    const m = new Map<string, { name: string; songs: number; sources: OnlineSong['source'][]; covers: Map<string, number> }>();
    for (const s of pool) {
      if (!terms.some((w) => low(s.title).includes(w))) continue;
      const a = people(s.artist)[0];
      const k = low(a ?? '');
      if (!k) continue;
      let had = m.get(k);
      if (!had) m.set(k, had = { name: a, covers: new Map(), sources: [], songs: 0 });
      had.songs++;
      if (!had.sources.includes(s.source)) had.sources.push(s.source);
      if (s.cover) had.covers.set(s.cover, (had.covers.get(s.cover) ?? 0) + 1);
    }
    return [...m.values()].map((h) => ({ name: h.name, songs: h.songs, sources: h.sources, cover: commonest(h.covers) }));
  })();
  // 两边同一套：歌手、专辑是能点开的卡片，歌是一行行；只是数据从哪来不一样。
  const groupsOf = { artist: here ? singers.map((a): Group => ({ key: `a${a.name}`, kind: 'artist', name: a.name, sub: a.tracks ? `歌手　${a.tracks} 首` : '歌手', cover: a.cover, to: { page: 'library', kind: 'artist', id: a.name }, play: { source: 'artist', name: a.name }, playName: `${a.name}的歌` }))
      : onlineSingers.map((a): Group => ({ key: `a${a.name}`, kind: 'artist', name: a.name, sub: ['歌手', a.sources.map((s) => stopLabel[s]).join('、'), a.songs ? `${a.songs} 首` : ''].filter(Boolean).join('　'), cover: a.cover, to: { page: 'online', kind: 'artist', id: a.name }, playName: `${a.name}的歌` })),
    album: here ? albums.map((a): Group => ({ key: a.id, kind: 'album', name: a.name, sub: `专辑　${a.artist}`, cover: a.cover, artist: a.artist, to: { page: 'library', kind: 'album', id: a.id }, play: { source: 'album', id: a.id }, playName: `专辑“${a.name}”` }))
      : ((albumsOnline.res?.items ?? []).filter((x) => !only || x.source === only)).map(shelfGroup) };
  const totalOf = { artist: here ? singers.length : onlineSingers.length, album: here ? albums.length : albumsOnline.res?.total ?? 0 };
  const songs: Song[] = here ? tracks.map(ofTrack) : pool.map(ofOnline);
  const songsMore = here ? tracks.length === 200 : !!online.res?.more;
  const ready = here ? found?.q === key : !!online.res;
  const count = { all: undefined, song: songs.length, artist: totalOf.artist, album: totalOf.album };
  const shelves = kind === 'album' ? albumsOnline : null;
  const group = (g: Group) => (
    <li key={g.key}>
      <a href={href(g.to)} onClick={(e) => { e.preventDefault(); navigate(g.to); }}><Cover className={g.kind === 'artist' ? 'round' : undefined} cover={g.cover} title={g.name} artist={g.artist} /><span><b>{g.name}</b><small>{g.sub}</small></span></a>
      {g.play && <button type="button" disabled={!!busy} onClick={() => send(g.play!, g.playName)} aria-label={`播放${g.playName}`}>{busy === g.playName ? <span className="spinner spinner-tiny" /> : playIcon}</button>}
    </li>
  );

  const row = (s: Song, pick?: () => void, all?: Song[]) => {
    const locked = s.online?.restricted || !!s.online?.dead;
    const here = sounds(s);
    return (
      <li key={s.key} className={`${locked ? 'locked' : ''} ${here ? 'here' : ''}`}>
        <button type="button" className="hit" disabled={locked || !!busy} onClick={() => (pick ? pick() : play(s, 'now', all))} aria-label={`播放${s.title}${s.artist ? `，${s.artist}` : ''}`}>
          <i>{s.track || s.online?.cover ? <Cover cover={s.track ? s.track.cover : s.online!.cover} title={s.title} artist={s.artist} /> : <SourceIcon name={s.online!.source} />}{busy === s.key ? <span className="spinner" /> : here ? <em className="eq" aria-hidden="true"><u /><u /><u /></em> : null}</i>
          <span><b>{s.title}</b><small>{[people(s.artist).join(' / ') || '没有歌手信息', s.track ? singer(s.track.album) : stopLabel[s.online!.source], s.online?.dead ? '放不了' : locked ? '要会员' : s.online?.note].filter(Boolean).join('　')}</small></span>
        </button>
        {!locked && <button type="button" className="hit-more" onClick={() => setMore(s)} aria-haspopup="dialog" aria-label={`${s.title}，更多操作`}>{dots()}</button>}
      </li>
    );
  };

  const rows = kind === 'song' ? songs : songs.slice(0, FEW);
  const showSingers = kind === 'all' ? groupsOf.artist.slice(0, 3) : kind === 'artist' ? groupsOf.artist : [];
  const showAlbums = kind === 'all' ? groupsOf.album.slice(0, 4) : kind === 'album' ? groupsOf.album : [];
  const fresh = found?.q === key;
  const loading = here ? !found && !error : online.busy;
  const plus = (more: boolean) => (more ? '+' : '');
  const loadMore = (busy: boolean, onMore: () => void) => <p className="center"><button type="button" className="btn btn-quiet load-more" disabled={busy} onClick={onMore}>{busy ? <><span className="spinner spinner-tiny" />正在加载</> : '加载更多'}</button></p>;
  return (
    <div className="search">
      <div className="search-top">
        <header><h1>搜索</h1><SpeakerChip devices={devices} value={target} onChange={setTarget} title="播放到" showTitle televisions /></header>
        <form role="search" className="search-box glass" onSubmit={(e) => { e.preventDefault(); ask(); if (fresh && !tracks.length) setSide('online'); input.current?.blur(); }}>
          <svg viewBox="0 0 20 20" width="19" height="19" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6" fill="none" stroke="currentColor" strokeWidth="1.8" /><path d="M13 13l5 5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg>
          <input ref={input} type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="歌名、歌手、专辑" enterKeyHint="search" autoComplete="off" autoCorrect="off" aria-label="搜索曲库和在线源" maxLength={100} />
          {q && <button type="button" onClick={() => { setQ(''); input.current?.focus(); }} aria-label="清空"><svg viewBox="0 0 16 16" width="12" height="12" aria-hidden="true"><path d="M2 2l12 12M14 2L2 14" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" /></svg></button>}
        </form>
      </div>
      {error && <p className="field-error" role="alert">{error}</p>}

      {!key && (
        <>
          {words.length > 0 && <section><header className="search-head"><h2>最近搜过</h2><button type="button" className="shelf-more" onClick={() => { setWords([]); write(WORDS, []); }}>清空</button></header><div className="word-chips">{words.map((w) => <button key={w} type="button" onClick={() => look(w)}>{w}</button>)}</div></section>}
          {sent.length > 0 && <section><header className="search-head"><h2>最近送过</h2><button type="button" className="shelf-more" onClick={() => { setSent([]); write(SENT, []); }}>清空</button></header><ol className="hits">{sent.map((x) => row(x))}</ol></section>}
          {artists.length > 0 && <section><header className="search-head"><h2>歌手</h2></header><div className="singers">{artists.slice(0, 12).map((a) => <button key={a.name} type="button" onClick={() => look(a.name)}><Cover cover={a.cover} title={a.name} /><b>{a.name}</b></button>)}</div></section>}
          {!words.length && !sent.length && <p className="muted search-tip">搜到后点一下就放。</p>}
        </>
      )}

      {key && (
        <>
          <Segments label="搜哪里" value={side} onChange={(v) => { setSide(v); if (v === 'online' && !online.res && !online.busy) ask(); }} items={[
            { value: 'here', label: <>曲库{fresh && <small className="num">{tracks.length}{plus(tracks.length === 200)}</small>}</> },
            { value: 'online', label: <>在线源{online.busy ? <span className="spinner spinner-tiny" /> : online.res && <small className="num">{songsOnline.length}{plus(!!online.res.more)}</small>}</> },
          ]} />
          <div className="kind-chips" role="group" aria-label="只看">
            {KINDS.map(([k, label]) => {
              const n = count[k];
              const known = k === 'artist' ? (here ? ready : !!online.res) : k === 'album' ? (here ? ready : !!albumsOnline.res) : ready;
              return <button key={k} type="button" aria-pressed={kind === k} disabled={kind !== k && known && n === 0} onClick={() => setKind(k)}>{label}{n !== undefined && known && <small className="num">{n}{k === 'song' ? plus(songsMore) : ''}</small>}</button>;
            })}
          </div>
          {/* 谁答的：洛雪和网易云都答了时，能只看一家 —— 否则不知道哪首歌是哪来的 */}
          {!here && online.res && answering.length > 1 && (
            <div className="kind-chips" role="group" aria-label="音源">
              <button type="button" aria-pressed={!only} onClick={() => setOnlySrc('')}>全部音源</button>
              {answering.map((s) => <button key={s} type="button" aria-pressed={only === s} onClick={() => setOnlySrc(s)}>{stopLabel[s]}</button>)}
            </div>
          )}
          {!here && !online.res && !online.busy && <button type="button" className="btn ask-online" onClick={() => { ask(); input.current?.blur(); }}>{online.error ? '再搜一次' : `在线搜“${key}”`}</button>}
          {!here && online.error && <p className="field-error" role="alert">{online.error}</p>}
          {(showSingers.length > 0 || showAlbums.length > 0) && <ul className="groups">{showSingers.map(group)}{showAlbums.map(group)}</ul>}
          {kind === 'all' && (totalOf.artist > showSingers.length || totalOf.album > showAlbums.length) && (
            <p className="kind-more">{totalOf.artist > showSingers.length && <button type="button" className="shelf-more" onClick={() => setKind('artist')}>全部 {totalOf.artist} 位歌手</button>}{totalOf.album > showAlbums.length && <button type="button" className="shelf-more" onClick={() => setKind('album')}>全部 {totalOf.album} 张专辑</button>}</p>
          )}
          {(kind === 'artist' || kind === 'album') && <>
            {!here && kind === 'album' && shelves?.busy && !shelves.res && <p className="center"><span className="spinner" /></p>}
            {!here && kind === 'album' && shelves?.error && <p className="field-error" role="alert">{shelves.error}</p>}
            {!here && kind === 'album' && shelves?.res?.more && loadMore(shelves.busy, () => void shelves.more())}
            {(here ? fresh : kind === 'artist' ? !!online.res : !!shelves?.res) && !groupsOf[kind].length && <p className="muted">{here ? '曲库里' : '在线'}没有名字带“{key}”的{kind === 'artist' ? '歌手' : '专辑'}。</p>}
          </>}
          {(kind === 'all' || kind === 'song') && <section>
            {kind === 'all' && songs.length > FEW && <header className="search-head"><h2>歌曲</h2><button type="button" className="shelf-more" onClick={() => setKind('song')}>看全部 {songs.length}{plus(songsMore)}</button></header>}
            {here && fresh && near && <p className="search-near muted">曲库里没有“{key}”，下面是差一个字的，看看是不是要找的</p>}
            {loading ? <p className="center"><span className="spinner" /></p> : rows.length ? <ol className={`hits ${here && !fresh ? 'stale' : ''}`}>{rows.map((x) => row(x, undefined, songs))}</ol>
              : here ? fresh && <div className="search-none"><p className="muted">曲库里没有“{key}”</p><button type="button" className="btn ask-online" onClick={() => { setSide('online'); if (!online.res && !online.busy) ask(); }}>在线找</button></div>
              : online.res && <p className="muted">在线源也没有找到。</p>}
            {kind === 'song' && !here && online.res?.more && loadMore(online.paging, () => void online.more())}
          </section>}
          {!here && !online.busy && online.down.length > 0 && <p className="muted">{online.down.map((s) => stopLabel[s.source as OnlineSong['source']]).join('、')}这次没有回应。<button type="button" className="btn btn-quiet btn-small" onClick={() => ask()}>再搜一次</button></p>}
        </>
      )}

      {more && (
        <Sheet title={more.title} className="track-menu-sheet" onClose={() => setMore(null)}>
          <p className="sheet-by">{[more.artist, more.track ? length(more.track.duration_ms) : more.online && `${stopLabel[more.online.source]}　${length(more.online.duration_ms)}`].filter(Boolean).join('　')}{(more.track || more.online && !more.online.restricted && !more.online.dead) && <Heart trackID={more.track?.id} online={more.online?.key} title={more.title} />}</p>
          {(connected(devices).length > 0 || tvs.some((item) => item.online)) && <div className="track-menu-output"><SpeakerChip devices={devices} value={target} onChange={setTarget} title="播放到" showTitle televisions inline /></div>}
          <div className="send">
            <button type="button" onClick={() => { play(more); setMore(null); }}><svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor" aria-hidden="true"><path d="M8 5.2v13.6L19 12z" /></svg>现在放</button>
            <button type="button" onClick={() => { play(more, 'next'); setMore(null); }}><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" aria-hidden="true"><path d="M4 7h10M4 12h7M4 17h7M15 11.5v7l5.5-3.5z" /></svg>下一首放</button>
          </div>
          <div className="picks plain">
            {more.track && <button type="button" onClick={() => { play(more, 'last'); setMore(null); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.7" aria-hidden="true"><path d="M4 6h16M4 11h16M4 16h6M17 14v7M13.5 17.5h7" /></svg></i><span><b>放到队尾</b></span></button>}
            {(more.track || more.online && !more.online.restricted && !more.online.dead) && <button type="button" onClick={() => { setAdding(more); setMore(null); }}><i><svg viewBox="0 0 20 20" width="20" height="20" aria-hidden="true"><path d="M2 4.5h13M2 10h9M2 15.5h7M15.5 10.5v8M11.5 14.5h8" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" /></svg></i><span><b>加入歌单</b></span></button>}
            {more.track?.album_id && <button type="button" onClick={() => { setMore(null); navigate({ page: 'library', kind: 'album', id: more.track!.album_id! }); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true"><circle cx="12" cy="12" r="8.5" /><circle cx="12" cy="12" r="2.4" /></svg></i><span><b>看专辑</b><small>{more.track.album}</small></span></button>}
            {people(more.artist).map((a) => <button key={a} type="button" onClick={() => { const s = more; setMore(null); if (s.track) navigate({ page: 'library', kind: 'artist', id: a }); else look(a); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden="true"><circle cx="12" cy="8" r="4" /><path d="M4.5 20c1-4.4 4-6 7.5-6s6.5 1.6 7.5 6" /></svg></i><span><b>{more.track ? '看歌手' : '搜这位歌手'}</b><small>{a}</small></span></button>)}
          </div>
        </Sheet>
      )}
      {adding && <AddToSheet song={adding.track ? { track_id: adding.track.id } : { key: adding.key }} title={adding.title} onClose={() => setAdding(null)} say={say} />}
      {toast}
    </div>
  );
}
