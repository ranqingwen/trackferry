import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type Album, type Artist, type Collection, type Device, type OnlineSong, type Track } from '../api';
import { AddToSheet } from '../components/AddTo';
import { Cover } from '../components/Cover';
import { Heart } from '../components/Heart';
import { useOnline } from '../components/Online';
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
import { gather, holds, keepGathered, listName, low, type Gathered } from '../onlineGroups';
import { useAlbumCount } from '../onlineCount';
import { playOn } from '../playback';
import { readOrder, sortSongs, writeOrder, type SongOrder } from '../sort';
import { stopLabel } from '../route';
import { SortChips } from '../components/SortChips';
import { activeTV, useTVOutputs } from '../tv';
import { useBackdrop } from '../stage/Stage';
import { tookNote } from '../took';

type Nav = (p: Place, from?: Element | null) => void;
/** A song that can be sent, wherever it is from. */
type Song = { key: string; title: string; artist: string; track?: Track; online?: OnlineSong };
const ofTrack = (t: Track): Song => ({ key: `t${t.id}`, title: t.title, artist: singer(t.artist), track: t });
const ofOnline = (s: OnlineSong): Song => ({ key: s.key, title: s.title, artist: s.artist, online: s });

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

const playIcon = <svg viewBox="0 0 12 14" width="11" height="13" aria-hidden="true"><path d="M1 1l10 6-10 6z" fill="currentColor" /></svg>;


function dots() { return <svg viewBox="0 0 20 20" width="20" height="20" fill="currentColor" aria-hidden="true"><circle cx="4" cy="10" r="1.7" /><circle cx="10" cy="10" r="1.7" /><circle cx="16" cy="10" r="1.7" /></svg>; }

/** The number found while searching a singer is only a glimpse; ask the album itself. */
function AlbumCount({ g, rough }: { g: Gathered; rough: number }) {
  const n = useAlbumCount(g.name, g.artist ?? '', g.source, rough);
  return <>{n} 首</>;
}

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
  const [all, setAll] = useState(false);
  const [words, setWords] = useState(() => read<string>(WORDS));
  const [sent, setSent] = useState(() => read<Song>(SENT));
  const [artists, setArtists] = useState<Artist[]>([]);
  const [busy, setBusy] = useState('');
  const [more, setMore] = useState<Song | null>(null);
  const [adding, setAdding] = useState<Track | null>(null);
  const [src, setSrc] = useState<OnlineSong['source'] | ''>(''); // 只看一个音源：'' 是全部
  const [order, setOrder] = useState<SongOrder>(() => readOrder('search:online'));
  const chooseOrder = (o: SongOrder) => { setOrder(o); writeOrder('search:online', o); };
  const [toast, say] = useToast();
  const input = useRef<HTMLInputElement>(null);
  const online = useOnline(key, asked.q, asked.turn);

  useEffect(() => { api.shelf().then((s) => setArtists(s.artists ?? [])).catch(() => {}); }, []);
  useEffect(() => { if (!keptQ && matchMedia('(hover: hover)').matches) input.current?.focus(); }, []);
  useEffect(() => {
    keptQ = q;
    setAll(false);
    setSrc('');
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
  const play = async (s: Song, how: 'now' | 'next' | 'last' = 'now') => {
    if (busy) return;
    setBusy(s.key);
    try {
      const result = await playOn(target, s.track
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
  /** An artist's or an album's songs found online, in their order, from one of them. */
  const playGathered = async (g: Gathered, from?: OnlineSong) => {
    if (busy) return;
    const songs = g.songs.filter((x) => !x.restricted);
    const start = from ? songs.findIndex((x) => x.key === from.key) : 0;
    if (!songs.length || start < 0) return;
    setBusy(from ? from.key : g.id);
    try {
      const result = await playOn(target, { online: { list: listName(g), songs }, start });
      if (result && output) say({ tone: 'ok', text: tv ? `${output} 已确认播放` : `${from ? `《${from.title}》` : listName(g)}已送往${output}，接着放${listName(g)}${tookNote()}` });
      if (result && from) remember(ofOnline(from));
    } catch (e) {
      const x = e as ApiError;
      if (x.code === 'gone') ask();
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
  const srcs: OnlineSong['source'][] = [...new Set(songsOnline.map((s) => s.source))]; // the sources that answered, in the order they were asked
  const scoped = src && srcs.includes(src) ? songsOnline.filter((s) => s.source === src) : songsOnline;
  const pickOnline = kind === 'song' ? scoped.filter((x) => holds(x.title, key))
    : kind === 'artist' ? scoped.filter((x) => holds(x.artist, key))
    : kind === 'album' ? scoped.filter((x) => holds(x.album, key)) : scoped;
  // The platforms' own order is their idea of what is hot; it is also what we play.
  const shownOnline = useMemo(() => sortSongs(pickOnline, order), [pickOnline, order]);
  const singersOnline = side === 'online' ? gather(scoped, key, 'artist') : [];
  const albumsOnline = side === 'online' ? gather(scoped, key, 'album') : [];
  const count = side === 'here'
    ? { all: undefined, song: tracks.length, artist: singers.length, album: albums.length }
    : { all: undefined, song: scoped.filter((x) => holds(x.title, key)).length, artist: singersOnline.length, album: albumsOnline.length };
  const gathered = kind === 'artist' ? singersOnline : kind === 'album' ? albumsOnline : [];
  /** An artist or an album found online, as a card: what it is, a page of its own, and a button that plays all of it. */
  const card = (g: Gathered) => {
    const n = g.songs.filter((x) => !x.restricted).length;
    const to: Place = g.kind === 'artist'
      ? { page: 'online', kind: 'artist', id: g.name, src: g.source }
      : { page: 'online', kind: 'album', id: g.name, artist: g.artist, src: g.source };
    const count = g.kind === 'album'
      ? <><AlbumCount g={g} rough={n} />{g.artist ? `　${g.artist}` : ''}</>
      : `${n} 首`;
    const what = <><Cover className={g.kind === 'artist' ? 'round' : undefined} cover={g.cover} title={g.name} artist={g.artist} /><span><b>{g.name}</b><small>{stopLabel[g.source]}　{count}</small></span></>;
    return (
      <li key={g.kind + g.id}>
        <a className="pick" href={href(to)} onClick={(e) => { e.preventDefault(); keepGathered(g); navigate(to, e.currentTarget.querySelector('img')); }}>{what}</a>
        <button type="button" disabled={!!busy || !n} onClick={() => playGathered(g)} aria-label={`按顺序播放${listName(g)}`}>{busy === g.id ? <span className="spinner spinner-tiny" /> : playIcon}</button>
      </li>
    );
  };

  const row = (s: Song, pick?: () => void) => {
    const locked = s.online?.restricted;
    const here = sounds(s);
    return (
      <li key={s.key} className={`${locked ? 'locked' : ''} ${here ? 'here' : ''}`}>
        <button type="button" className="hit" disabled={locked || !!busy} onClick={() => (pick ? pick() : play(s))} aria-label={`播放${s.title}${s.artist ? `，${s.artist}` : ''}`}>
          <i>{s.track || s.online?.cover ? <Cover cover={s.track ? s.track.cover : s.online!.cover} title={s.title} artist={s.artist} /> : <SourceIcon name={s.online!.source} />}{busy === s.key ? <span className="spinner" /> : here ? <em className="eq" aria-hidden="true"><u /><u /><u /></em> : null}</i>
          <span><b>{s.title}</b><small>{[people(s.artist).join(' / ') || '没有歌手信息', s.track ? singer(s.track.album) : stopLabel[s.online!.source], locked ? '要会员' : s.online?.note].filter(Boolean).join('　')}</small></span>
        </button>
        {!locked && <button type="button" className="hit-more" onClick={() => setMore(s)} aria-haspopup="dialog" aria-label={`${s.title}，更多操作`}>{dots()}</button>}
      </li>
    );
  };

  const rows = all || kind === 'song' ? tracks : tracks.slice(0, FEW);
  const showSingers = kind === 'all' ? singers.slice(0, 3) : kind === 'artist' ? singers : [];
  const showAlbums = kind === 'all' ? albums.slice(0, 4) : kind === 'album' ? albums : [];
  const fresh = found?.q === key;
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
            { value: 'here', label: <>曲库{fresh && <small className="num">{tracks.length === 200 ? '200+' : tracks.length}</small>}</> },
            { value: 'online', label: <>在线源{online.busy ? <span className="spinner spinner-tiny" /> : online.res && <small className="num">{songsOnline.length}</small>}</> },
          ]} />
          <div className="kind-chips" role="group" aria-label="只看">
            {KINDS.map(([k, label]) => {
              const n = count[k];
              return <button key={k} type="button" aria-pressed={kind === k} disabled={kind !== k && n === 0 && (side === 'online' ? !!online.res : fresh)} onClick={() => setKind(k)}>{label}{n !== undefined && (side === 'online' ? online.res : fresh) && <small className="num">{n}{k === 'song' && side === 'here' && tracks.length === 200 ? '+' : ''}</small>}</button>;
            })}
          </div>
          {side === 'online' && online.res && srcs.length > 1 && (
            <div className="kind-chips" role="group" aria-label="只看哪个音源">
              <button type="button" aria-pressed={src === ''} onClick={() => setSrc('')}>全部音源</button>
              {srcs.map((s) => <button key={s} type="button" aria-pressed={src === s} onClick={() => setSrc(s)}>{stopLabel[s]}</button>)}
            </div>
          )}
          {side === 'here' && fresh && (showSingers.length > 0 || showAlbums.length > 0) && (
            <ul className="groups">
              {showSingers.map((a) => <li key={`a${a.name}`}><a href={`#/library/artist/${encodeURIComponent(a.name)}`} onClick={(e) => { e.preventDefault(); navigate({ page: 'library', kind: 'artist', id: a.name }); }}><Cover className="round" cover={a.cover} title={a.name} /><span><b>{a.name}</b><small>{a.tracks ? `歌手　${a.tracks} 首` : '歌手'}</small></span></a><button type="button" disabled={!!busy} onClick={() => send({ source: 'artist', name: a.name }, `${a.name}的歌`)} aria-label={`播放${a.name}的歌`}><svg viewBox="0 0 12 14" width="11" height="13" aria-hidden="true"><path d="M1 1l10 6-10 6z" fill="currentColor" /></svg></button></li>)}
              {showAlbums.map((a) => <li key={a.id}><a href={`#/library/album/${a.id}`} onClick={(e) => { e.preventDefault(); navigate({ page: 'library', kind: 'album', id: a.id }); }}><Cover cover={a.cover} title={a.name} artist={a.artist} /><span><b>{a.name}</b><small>专辑　{a.artist}</small></span></a><button type="button" disabled={!!busy} onClick={() => send({ source: 'album', id: a.id }, `专辑“${a.name}”`)} aria-label={`播放专辑${a.name}`}><svg viewBox="0 0 12 14" width="11" height="13" aria-hidden="true"><path d="M1 1l10 6-10 6z" fill="currentColor" /></svg></button></li>)}
            </ul>
          )}
          {side === 'here' && fresh && kind === 'all' && (singers.length > showSingers.length || albums.length > showAlbums.length) && (
            <p className="kind-more">{singers.length > showSingers.length && <button type="button" className="shelf-more" onClick={() => setKind('artist')}>全部 {singers.length} 位歌手</button>}{albums.length > showAlbums.length && <button type="button" className="shelf-more" onClick={() => setKind('album')}>全部 {albums.length} 张专辑</button>}</p>
          )}
          {side === 'here' && fresh && (kind === 'artist' || kind === 'album') && !(kind === 'artist' ? singers : albums).length && <p className="muted">曲库里没有名字带“{key}”的{kind === 'artist' ? '歌手' : '专辑'}。</p>}
          {side === 'here' ? (kind === 'all' || kind === 'song') && <section>
            <header className="search-head">{kind === 'all' && tracks.length > FEW && <button type="button" className="shelf-more" onClick={() => setAll(!all)}>{all ? '收起' : `看全部 ${tracks.length}${tracks.length === 200 ? '+' : ''}`}</button>}</header>
            {fresh && near && <p className="search-near muted">曲库里没有“{key}”，下面是差一个字的，看看是不是要找的</p>}
            {!found && !error ? <span className="spinner" /> : rows.length ? <ol className={`hits ${fresh ? '' : 'stale'}`}>{rows.map((t) => row(ofTrack(t)))}</ol> : fresh && <div className="search-none"><p className="muted">曲库里没有“{key}”</p><button type="button" className="btn ask-online" onClick={() => { setSide('online'); if (!online.res && !online.busy) ask(); }}>在线找</button></div>}
          </section> : <section>
            {online.busy && <p className="center"><span className="spinner" /></p>}
            {!online.res && !online.busy && <button type="button" className="btn ask-online" onClick={() => { ask(); input.current?.blur(); }}>{online.error ? '再搜一次' : `在线搜“${key}”`}</button>}
            {online.error && <p className="field-error" role="alert">{online.error}</p>}
            {kind === 'all' && online.res && !online.busy && (singersOnline.length > 0 || albumsOnline.length > 0) && <ul className="groups">
              {singersOnline.slice(0, 2).map((g) => card(g))}
              {albumsOnline.slice(0, 3).map((g) => card(g))}
            </ul>}
            {gathered.length > 0 && <ul className="groups">{gathered.map((g) => card(g))}</ul>}
            {kind !== 'artist' && kind !== 'album' && pickOnline.length > 0 && <>
              <SortChips order={order} choose={chooseOrder} songs={pickOnline} defaultLabel="平台热度" label="歌曲" />
              <ol className="hits">{shownOnline.map((s) => row(ofOnline(s)))}</ol>
            </>}
            {online.res && !online.busy && songsOnline.length === 0 && <p className="muted">在线源也没有找到。</p>}
            {online.res && !online.busy && songsOnline.length > 0 && (kind === 'artist' || kind === 'album' ? !gathered.length : !pickOnline.length) && <p className="muted">这些结果里没有{kind === 'artist' ? '歌手' : kind === 'album' ? '专辑' : '歌名'}带“{key}”的。</p>}
            {online.res && !online.busy && online.res.more && <p className="center"><button type="button" className="btn btn-quiet load-more" disabled={online.paging} onClick={() => online.more()}>{online.paging ? <><span className="spinner spinner-tiny" />正在加载</> : '加载更多'}</button></p>}
            {!online.busy && online.down.length > 0 && <p className="muted">{online.down.map((s) => stopLabel[s.source as OnlineSong['source']]).join('、')}这次没有回应。<button type="button" className="btn btn-quiet btn-small" onClick={() => ask()}>再搜一次</button></p>}
          </section>}
        </>
      )}

      {more && (
        <Sheet title={more.title} className="track-menu-sheet" onClose={() => setMore(null)}>
          <p className="sheet-by">{[more.artist, more.track ? length(more.track.duration_ms) : more.online && `${stopLabel[more.online.source]}　${length(more.online.duration_ms)}`].filter(Boolean).join('　')}{more.track && <Heart trackID={more.track.id} title={more.title} />}</p>
          {(connected(devices).length > 0 || tvs.some((item) => item.online)) && <div className="track-menu-output"><SpeakerChip devices={devices} value={target} onChange={setTarget} title="播放到" showTitle televisions inline /></div>}
          <div className="send">
            <button type="button" onClick={() => { play(more); setMore(null); }}><svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor" aria-hidden="true"><path d="M8 5.2v13.6L19 12z" /></svg>现在放</button>
            <button type="button" onClick={() => { play(more, 'next'); setMore(null); }}><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" aria-hidden="true"><path d="M4 7h10M4 12h7M4 17h7M15 11.5v7l5.5-3.5z" /></svg>下一首放</button>
          </div>
          <div className="picks plain">
            {more.track && <button type="button" onClick={() => { play(more, 'last'); setMore(null); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.7" aria-hidden="true"><path d="M4 6h16M4 11h16M4 16h6M17 14v7M13.5 17.5h7" /></svg></i><span><b>放到队尾</b></span></button>}
            {more.track && <button type="button" onClick={() => { setAdding(more.track!); setMore(null); }}><i><svg viewBox="0 0 20 20" width="20" height="20" aria-hidden="true"><path d="M2 4.5h13M2 10h9M2 15.5h7M15.5 10.5v8M11.5 14.5h8" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" /></svg></i><span><b>加入歌单</b></span></button>}
            {more.track?.album_id && <button type="button" onClick={() => { setMore(null); navigate({ page: 'library', kind: 'album', id: more.track!.album_id! }); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true"><circle cx="12" cy="12" r="8.5" /><circle cx="12" cy="12" r="2.4" /></svg></i><span><b>看专辑</b><small>{more.track.album}</small></span></button>}
            {!more.track && more.online?.album && <button type="button" onClick={() => { const a = more.online!; setMore(null); navigate({ page: 'online', kind: 'album', id: a.album!, artist: people(a.artist)[0], src: a.source }); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true"><circle cx="12" cy="12" r="8.5" /><circle cx="12" cy="12" r="2.4" /></svg></i><span><b>看专辑</b><small>{more.online.album}</small></span></button>}
            {people(more.artist).map((a) => <button key={a} type="button" onClick={() => { const s = more; setMore(null); if (s.track) navigate({ page: 'library', kind: 'artist', id: a }); else navigate({ page: 'online', kind: 'artist', id: a, src: s.online?.source }); }}><i><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden="true"><circle cx="12" cy="8" r="4" /><path d="M4.5 20c1-4.4 4-6 7.5-6s6.5 1.6 7.5 6" /></svg></i><span><b>{more.track ? '看歌手' : '看这位歌手'}</b><small>{a}</small></span></button>)}
          </div>
        </Sheet>
      )}
      {adding && <AddToSheet trackID={adding.id} title={adding.title} onClose={() => setAdding(null)} say={say} />}
      {toast}
    </div>
  );
}
