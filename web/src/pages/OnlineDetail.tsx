import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type Device, type OnlineSong } from '../api';
import { Cover } from '../components/Cover';
import { Play, PlaybackTarget } from '../components/Play';
import { SourceIcon } from '../components/SourceIcon';
import { useToast } from '../components/Toast';
import { deviceTitle, length, singers as people } from '../copy';
import { connected } from '../ear';
import { hereName } from '../here';
import { href, type Place } from '../nav';
import { gather, keepGathered, keptGathered, listName, low } from '../onlineGroups';
import { useTarget } from '../outputs';
import { playOn } from '../playback';
import { stopLabel } from '../route';
import { songPicture, useBackdrop } from '../stage/Stage';
import { tookNote } from '../took';
import { activeTV } from '../tv';

type Nav = (p: Place, from?: Element | null) => void;
/** Pages of the search asked for at once: enough for a first screen, the rest on request. */
const FIRST = 2;

/** An artist or an album as the online sources have it: its songs, and the albums it is on. */
export function OnlinePage({ place, devices, navigate }: { place: Place; devices: Device[]; navigate: Nav }) {
  const kind: 'artist' | 'album' = place.kind === 'album' ? 'album' : 'artist';
  const name = place.id ?? '';
  const of = place.artist;
  const query = kind === 'album' ? [name, of].filter(Boolean).join(' ') : name;

  const [songs, setSongs] = useState<OnlineSong[]>(() => keptGathered(kind, name, of) ?? []);
  const [busy, setBusy] = useState(true);
  const [paging, setPaging] = useState(false);
  const [more, setMore] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [busyKey, setBusyKey] = useState('');
  const [toast, say] = useToast();
  const [target] = useTarget(devices);

  const held = useRef<OnlineSong[]>(songs);
  const page = useRef(0);
  const hasMore = useRef(true);
  const turn = useRef(0);

  // Page by page, the platforms' answers are added below; a song already shown is not repeated.
  const fill = async (upto: number) => {
    const mine = turn.current;
    if (page.current === 0) setBusy(true); else setPaging(true);
    setError(null);
    let stale = 0;
    try {
      while (page.current < upto && hasMore.current) {
        const r = await api.searchOnline(query, page.current + 1);
        if (turn.current !== mine) return;
        page.current += 1;
        hasMore.current = !!r.more;
        const seen = new Set(held.current.map((s) => s.key));
        const add = r.songs.filter((s) => !seen.has(s.key));
        if (add.length) { held.current = [...held.current, ...add]; setSongs(held.current); stale = 0; }
        else if (++stale >= 2) break; // two pages without a new song: the rest will not be new either
      }
      setMore(hasMore.current);
    } catch (e) {
      if (turn.current === mine) setError((e as ApiError).message);
    } finally {
      if (turn.current === mine) { setBusy(false); setPaging(false); }
    }
  };

  useEffect(() => {
    turn.current += 1;
    page.current = 0;
    hasMore.current = true;
    held.current = keptGathered(kind, name, of) ?? [];
    setSongs(held.current);
    setBusy(true); setPaging(false); setMore(true); setError(null);
    fill(FIRST);
    return () => { turn.current += 1; };
  }, [query]); // eslint-disable-line react-hooks/exhaustive-deps

  const gathered = useMemo(() => {
    if (!songs.length) return null;
    const groups = gather(songs, name, kind);
    return (of ? groups.find((g) => low(g.artist ?? '') === low(of)) : undefined)
      ?? groups.find((g) => low(g.name) === low(name)) ?? groups[0] ?? null;
  }, [songs, name, kind, of]);

  const title = gathered?.name || name;
  const album = kind === 'album';
  const where = of ?? gathered?.artist;
  useBackdrop(gathered ? songPicture({ title, artist: where, cover: gathered.cover }, album ? 1024 : 600) : undefined);

  const playable = gathered ? gathered.songs.filter((s) => !s.restricted) : [];
  const albums = useMemo(() => {
    const m = new Map<string, { name: string; artist: string; cover?: string; count: number }>();
    for (const s of gathered?.songs ?? []) {
      if (!s.album) continue;
      let a = m.get(low(s.album));
      if (!a) m.set(low(s.album), a = { name: s.album, artist: people(s.artist)[0] ?? title, cover: undefined, count: 0 });
      a.count += 1;
      a.cover ||= s.cover;
    }
    return [...m.values()].sort((a, b) => b.count - a.count);
  }, [gathered, title]);

  const speaker = connected(devices).find((d) => d.device_id === target);
  const tv = activeTV(target);
  const output = tv?.name ?? (speaker ? deviceTitle(speaker) : hereName);
  const minutes = Math.round(playable.reduce((a, s) => a + (s.duration_ms || 0), 0) / 60000);

  const playFrom = async (from?: OnlineSong) => {
    if (!gathered || busyKey) return;
    const list = gathered.songs.filter((s) => !s.restricted);
    const start = from ? list.findIndex((s) => s.key === from.key) : 0;
    if (!list.length || start < 0) return;
    setBusyKey(from?.key ?? 'all');
    try {
      const r = await playOn(target, { online: { list: listName(gathered), songs: list }, start });
      if (r && output) say({ tone: 'ok', text: tv ? `${output} 已确认播放` : `${from ? `《${from.title}》` : listName(gathered)}已送往${output}${tookNote()}` });
    } catch (e) {
      say({ tone: 'bad', text: (e as ApiError).message });
    } finally {
      setBusyKey('');
    }
  };

  const row = (s: OnlineSong) => (
    <li key={s.key} className={s.restricted ? 'locked' : undefined}>
      <button type="button" className="hit" disabled={s.restricted || !!busyKey} onClick={() => playFrom(s)} aria-label={`播放${s.title}${s.artist ? `，${s.artist}` : ''}`}>
        <i>{s.cover ? <Cover cover={s.cover} title={s.title} artist={s.artist} /> : <SourceIcon name={s.source} />}{busyKey === s.key && <span className="spinner" />}</i>
        <span><b>{s.title}</b><small>{[s.artist, album ? '' : s.album, stopLabel[s.source], length(s.duration_ms), s.restricted ? '要会员' : s.note].filter(Boolean).join('　')}</small></span>
      </button>
    </li>
  );

  const found = gathered ? gathered.songs.length : 0;
  const playAll = gathered ? { online: { list: listName(gathered), songs: playable }, start: 0 } : null;
  const retry = <button type="button" className="btn btn-quiet btn-small" onClick={() => fill(page.current + 1)}>再试一次</button>;
  const again = more && !error
    ? <p className="center"><button type="button" className="btn btn-quiet load-more" disabled={paging} onClick={() => fill(page.current + 1)}>{paging ? <><span className="spinner spinner-tiny" />正在加载</> : '加载更多'}</button></p>
    : null;
  const failed = error ? <p className="field-error" role="alert">{error} {retry}</p> : null;

  const nothing = !gathered && !busy && (
    <p className="muted">在线源里没找到{album ? `这张专辑“${name}”` : `这位歌手“${name}”`}。 <button type="button" className="btn btn-quiet btn-small" onClick={() => navigate({ page: 'search' })}>回搜索</button></p>
  );

  if (busy && !gathered) return <><div className="library-output"><PlaybackTarget devices={devices} /></div><article className="artist"><Back navigate={navigate} /><div className="boot"><span className="spinner" /></div></article></>;

  return <>
    <div className="library-output"><PlaybackTarget devices={devices} /></div>
    {album ? (
      <article className="album">
        <div className="album-side">
          <Back navigate={navigate} />
          <Cover className="hero" cover={gathered?.cover} title={title} artist={where} size={1024} eager />
        </div>
        <div className="album-main">
          <h1>{title}</h1>
          <p className="album-by">
            <span>{where || '没有歌手信息'}</span>
            <span className="num">在线源　{found} 首{minutes > 0 && `，${minutes} 分钟`}</span>
            {playAll && playable.length > 0 && <Play what={playAll} title={title} devices={devices} label="播放专辑" />}
          </p>
          {failed}
          {nothing}
          {found > 0 && <ol className="hits">{gathered!.songs.map((s) => row(s))}</ol>}
          {found > 0 && again}
        </div>
      </article>
    ) : (
      <article className="artist">
        <Back navigate={navigate} />
        <header className="artist-head">
          <Cover key={gathered?.cover} className="hero" cover={gathered?.cover} title={title} size={600} eager />
          <div>
            <h1>{title}</h1>
            {gathered && <p className="album-by"><span className="num">在线源　{found} 首，{albums.length} 张专辑</span>{playAll && playable.length > 0 && <Play what={playAll} title={`${title}的歌`} devices={devices} label="播放这位歌手" />}</p>}
          </div>
        </header>
        {failed}
        {nothing}
        {albums.length > 0 && (
          <section className="shelf"><h2>专辑</h2>
            <div className="rail">
              {albums.map((a) => {
                const to = { page: 'online' as const, kind: 'album' as const, id: a.name, artist: a.artist };
                const g = { id: '', kind: 'album' as const, name: a.name, artist: a.artist, cover: a.cover, songs: gathered!.songs.filter((s) => low(s.album ?? '') === low(a.name)) };
                return (
                  <a key={a.name} className="tile" href={href(to)} onClick={(e) => { e.preventDefault(); keepGathered(g); navigate(to, e.currentTarget.querySelector('img')); }}>
                    <Cover cover={a.cover} title={a.name} artist={a.artist} size={600} />
                    <b>{a.name}</b><small>{a.count} 首</small>
                  </a>
                );
              })}
            </div>
          </section>
        )}
        {found > 0 && (
          <section className="shelf"><h2>歌曲</h2>
            <ol className="hits">{gathered!.songs.map((s) => row(s))}</ol>
            {again}
          </section>
        )}
      </article>
    )}
    {toast}
  </>;
}

function Back({ navigate }: { navigate: Nav }) {
  return <button className="back" onClick={() => (history.length > 1 ? history.back() : navigate({ page: 'search' }))}><svg viewBox="0 0 18 14" width="18" height="14" aria-hidden="true"><path d="M17 7H2M8 1L2 7l6 6" fill="none" stroke="currentColor" strokeWidth="2" /></svg>搜索</button>;
}
