import { lookFor } from './Search';
import { useEffect, useRef, useState, type CSSProperties } from 'react';
import { createPortal } from 'react-dom';
import { api, ApiError, type Album, type Artist, type Device, type FeiniuInfo, type LibraryStatus, type ListEntry, type ListInfo, type ListSummary, type Missing, type NeteaseMineList, type OnlineSong, type Playlist, type Shelf, type Track } from '../api';
import { onlineHere } from '../here';
import { useOnNow } from '../onNow';
import { Cover } from '../components/Cover';
import { Fold } from '../components/Fold';
import { Heart } from '../components/Heart';
import { AlbumSortChips, SortChips } from '../components/SortChips';
import { More, useGrow } from '../components/More';
import { Notice } from '../components/Notice';
import { Play, PlaybackTarget } from '../components/Play';
import { TrackMenu } from '../components/TrackMenu';
import type { ListPlayback } from '../playback';
import { day, length } from '../copy';
import { Singers } from '../components/Singers';
import { href, type Place } from '../nav';
import { songPicture, useBackdrop } from '../stage/Stage';
import { hasAlbumYear, readAlbumOrder, readOrder, sortAlbums, sortSongs, writeAlbumOrder, writeOrder, type AlbumOrder, type SongOrder } from '../sort';

type Nav = (p: Place, from?: Element | null) => void;

export function Library({ place, devices, navigate }: { place: Place; devices: Device[]; navigate: Nav }) {
  if (place.kind === 'missing') return <MissingPage navigate={navigate} />;
  const props = { devices, navigate };
  return <>
    <div className="library-output"><PlaybackTarget devices={devices} /></div>
    {place.kind === 'album' ? <AlbumPage key={place.id} id={place.id!} {...props} />
      : place.kind === 'artist' ? <ArtistPage key={place.id} name={place.id!} {...props} />
      : place.kind === 'favorites' ? <FavoritesPage {...props} />
      : place.kind === 'playlist' ? (fixed(place.id!) ? <FixedListPage key={place.id} id={place.id!} {...props} /> : <PlaylistPage key={place.id} guid={place.id!} {...props} />)
      : place.kind === 'playlists' ? <PlaylistsPage {...props} />
      : <Front {...props} />}
  </>;
}

// Coming back from an album or a singer should find the same page; a new visit gets a new draw, if the last is some minutes old.
let keptShelf: Shelf | null = null;
let keepNext = false;
// What was last known shows at once while it is asked for again.
let keptLib: LibraryStatus | null = null, keptFn: FeiniuInfo | null = null, keptAt = 0;
const DRAW = 10 * 60_000;
const keptAlbums = new Map<string, Album>();
const keep = (as: Album[] | null | undefined) => as?.forEach((a) => keptAlbums.set(a.id, a));

function open(a: Album, e: React.MouseEvent, navigate: Nav) {
  keptAlbums.set(a.id, a);
  e.preventDefault();
  navigate({ page: 'library', kind: 'album', id: a.id }, e.currentTarget.querySelector('img'));
}

function Tile({ a, navigate, big = false }: { a: Album; navigate: Nav; big?: boolean }) {
  return (
    <a className="tile" href={`#/library/album/${a.id}`} onClick={(e) => open(a, e, navigate)}>
      <Cover cover={a.cover} title={a.name} artist={a.artist} size={big ? 1024 : 600} />
      <b>{a.name}</b><small>{a.artist}</small>
    </a>
  );
}

function Wall({ albums, navigate }: { albums: Album[]; navigate: Nav }) {
  const rows = [0, 1, 2].map((r) => albums.filter((_, i) => i % 3 === r));
  return (
    <div className="wall">
      {rows.map((row, r) => (
        <div key={r} className="wall-row" style={{ '--len': row.length, '--dir': r % 2 ? 'reverse' : 'normal' } as CSSProperties}>
          {[...row, ...row].map((a, i) => (
            <a key={i} href={`#/library/album/${a.id}`} tabIndex={i < row.length ? 0 : -1} aria-hidden={i >= row.length || undefined} aria-label={`${a.name}，${a.artist}`} onClick={(e) => open(a, e, navigate)}>
              <Cover cover={a.cover} title={a.name} artist={a.artist} size={600} />
              <span><b>{a.name}</b><small>{a.artist}</small></span>
            </a>
          ))}
        </div>
      ))}
    </div>
  );
}

function Tracks({ tracks, from, devices, numbered = false, showAlbum = false, paged = false, by, navigate }: { tracks: Track[]; from: ListPlayback; devices: Device[]; numbered?: boolean; paged?: boolean; showAlbum?: boolean; by?: string; navigate: Nav }) {
  const on = useOnNow(devices);
  return (
    <ol className={`tracks ${paged ? 'paged' : ''}`}>
      {tracks.map((t, i) => {
        const what = { ...from, start: t.id };
        return (
          <li key={t.id} className={on.has(t.id) ? 'on-now' : undefined} aria-current={on.has(t.id) || undefined}>
            <span className="track-lead">
              {numbered ? <span className="num track-no">{i + 1}</span> : <Cover cover={t.cover} title={t.title} artist={t.artist} />}
              <Play what={what} title={t.title} devices={devices} />
            </span>
            <span className="track-name">
              <b>{on.get(t.id) && <em className="eq" aria-hidden="true"><u /><u /><u /></em>}{t.title}</b>
              <small>
                <Singers name={t.artist} besides={by} to={(a) => `#/library/artist/${encodeURIComponent(a)}`} go={(a) => navigate({ page: 'library', kind: 'artist', id: a })} />
                {showAlbum && t.album && (t.album_id ? <a href={`#/library/album/${t.album_id}`} onClick={(e) => { e.preventDefault(); navigate({ page: 'library', kind: 'album', id: t.album_id }); }}>{t.album}</a> : <span>{t.album}</span>)}
              </small>
            </span>
            <span className="track-tech num">{t.format.toUpperCase()}{t.bits > 16 && t.format !== 'mp3' ? ` ${t.bits}bit` : ''}{t.sample_rate > 48000 ? ` ${t.sample_rate / 1000}k` : ''}</span>
            <Heart trackID={t.id} title={t.title} on={!!t.favorite} />
            <span className="num track-len">{length(t.duration_ms)}</span>
            <TrackMenu track={t} from={what} devices={devices} navigate={navigate} />
          </li>
        );
      })}
    </ol>
  );
}

const more = (p: Place, text: string, navigate: Nav) => <a className="shelf-more" href={href(p)} onClick={(e) => { e.preventDefault(); navigate(p); }}>{text}</a>;

/** Songs of one shelf on the front: pages of four on a phone, to be swiped; six rows on a desktop. */
const FEW = 12;

function Favorites({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  const [fav, setFav] = useState<{ tracks: Track[] | null; total: number } | null>(null);
  useEffect(() => { api.favorites().then(setFav).catch(() => {}); }, []);
  if (!fav?.total) return null;
  const from = { collection: { source: 'favorites' as const }, snapshot: fav.tracks?.length === fav.total ? { list: '我的收藏', tracks: fav.tracks } : undefined };
  return (
    <section className="shelf">
      <header className="shelf-head"><h2>收藏的<small className="num">{fav.total}</small></h2><Play what={from} title="收藏" devices={devices} label="播放收藏" />{fav.total > 4 && more({ page: 'library', kind: 'favorites' }, '看全部', navigate)}</header>
      <Tracks tracks={(fav.tracks ?? []).slice(0, FEW)} from={from} devices={devices} showAlbum paged navigate={navigate} />
    </section>
  );
}

const listHref = (l: Playlist): Place => ({ page: 'library', kind: 'playlist', id: l.guid });

function ListTile({ l, devices, navigate, sub }: { l: Playlist & { coverId?: string }; devices: Device[]; navigate: Nav; sub?: string }) {
  return (
    <li className="list-tile">
      <a className="tile" href={href(listHref(l))} onClick={(e) => { e.preventDefault(); navigate(listHref(l)); }}><Cover cover={l.coverId} title={l.name} /><b>{l.name}</b>{(sub ?? l.from) && <small>{sub ?? l.from}</small>}</a>
      <Play what={{ collection: { source: 'playlist', id: l.guid } }} title={`歌单${l.name}`} devices={devices} />
    </li>
  );
}

function Playlists({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  const [lists, setLists] = useState<ListInfo[]>([]);
  const [error, setError] = useState<string | null>(null);
  // 网易云同步过来的歌单也在这一排，排在自己的后面；添加在「看全部」里。
  useEffect(() => { api.playlists().then((r) => { const ls = r.playlists as ListInfo[]; setLists([...ls.filter((l) => !l.read_only), ...ls.filter((l) => l.read_only)]); }).catch((e) => setError((e as ApiError).message)); }, []);
  if (!lists.length) return error ? <p className="muted">{error}</p> : null;
  return (
    <section className="shelf">
      <header className="shelf-head"><h2>歌单<small className="num">{lists.length}</small></h2>{more({ page: 'library', kind: 'playlists' }, '看全部', navigate)}</header>
      <ul className="rail list-rail">{lists.slice(0, 12).map((l) => <ListTile key={l.guid} l={l} sub={l.read_only ? `网易云 · ${l.trackCount} 首` : undefined} devices={devices} navigate={navigate} />)}</ul>
    </section>
  );
}

/** A Latin name in Chinese text gets a space on each side. */
const pad = (name: string) => /^[A-Za-z]/.test(name) ? ` ${name} ` : name;

function PlaylistsPage({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  useBackdrop();
  const [lists, setLists] = useState<Playlist[] | null>(null);
  const [linked, setLinked] = useState(true);
  const [q, setQ] = useState('');
  const [error, setError] = useState<string | null>(null);
  const { shown, grow } = useGrow();
  useEffect(() => { api.playlists().then((r) => { setLists(r.playlists.filter((l) => !(l as ListInfo).read_only)); setLinked(r.linked !== false); }).catch((e) => setError((e as ApiError).message)); }, []);
  const hit = lists?.filter((l) => l.name.toLowerCase().includes(q.trim().toLowerCase())) ?? [];
  return (
    <article className="artist">
      <Back navigate={navigate} />
      <header className="list-head"><h1>歌单</h1>{lists && <span className="num">{lists.length} 个</span>}</header>
      {error && <Notice tone="error" title={error} />}
      {!lists && !error && <div className="boot"><span className="spinner" /></div>}
      {lists && lists.length > 12 && <Filter q={q} setQ={setQ} label="找歌单" />}
      {lists?.length === 0 && <p className="muted">{linked ? '曲库服务器里还没有歌单。' : '歌单来自曲库服务器；只用音乐文件夹时没有歌单。'}</p>}
      {lists && lists.length > 0 && !hit.length && <p className="muted">没有叫这个名字的歌单。</p>}
      <ul className="list-grid">{hit.slice(0, shown).map((l) => <ListTile key={l.guid} l={l} devices={devices} navigate={navigate} />)}</ul>
      {hit.length > shown && <More onMore={grow} />}
      <NeteaseShelf devices={devices} navigate={navigate} all />
    </article>
  );
}

function Filter({ q, setQ, label }: { q: string; setQ: (q: string) => void; label: string }) {
  return <label className="filter"><svg viewBox="0 0 20 20" width="17" height="17" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6" fill="none" stroke="currentColor" strokeWidth="1.8" /><path d="M13 13l5 5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg><input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder={label} aria-label={label} autoComplete="off" /></label>;
}

const within = (ts: Track[], q: string) => { const k = q.trim().toLowerCase(); return k ? ts.filter((t) => `${t.title} ${t.artist} ${t.album}`.toLowerCase().includes(k)) : ts; };

function FavoritesPage({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  useBackdrop();
  const [tracks, setTracks] = useState<Track[] | null>(null);
  const [total, setTotal] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const load = async (from: number) => {
    setBusy(true);
    try {
      const r = await api.favorites(from);
      setTracks((cur) => { const had = from ? cur ?? [] : []; const ids = new Set(had.map((t) => t.id)); return [...had, ...(r.tracks ?? []).filter((t) => !ids.has(t.id))]; });
      setTotal(r.tracks?.length ? r.total : Math.min(r.total, from));
      setError(null);
    } catch (e) { setError((e as ApiError).message); } finally { setBusy(false); }
  };
  useEffect(() => { load(0); }, []);
  const from = { collection: { source: 'favorites' as const }, snapshot: tracks?.length === total ? { list: '我的收藏', tracks } : undefined };
  return (
    <article className="artist">
      <Back navigate={navigate} />
      <header className="list-head"><h1>收藏的</h1>{tracks && <span className="num">{total.toLocaleString('zh-CN')} 首</span>}{total > 0 && <Play what={from} title="收藏" devices={devices} label="播放收藏" />}</header>
      {error && <Notice tone="error" title={error} />}
      {tracks ? <Tracks tracks={tracks} from={from} devices={devices} showAlbum navigate={navigate} /> : !error && <div className="boot"><span className="spinner" /></div>}
      {tracks && tracks.length < total && (error ? <p className="center"><button className="btn btn-quiet" disabled={busy} onClick={() => load(tracks.length)}>重试</button></p> : <More busy={busy} onMore={() => load(tracks.length)} />)}
      {tracks && total === 0 && <p className="muted">还没有收藏。</p>}
    </article>
  );
}

function PlaylistPage({ guid, devices, navigate }: { guid: string; devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  useBackdrop();
  const [list, setList] = useState<{ name: string; tracks: Track[]; total: number } | null>(null);
  const { shown, grow } = useGrow();
  const [q, setQ] = useState('');
  const [error, setError] = useState<string | null>(null);
  const hit = within(list?.tracks ?? [], q);
  const from = { collection: { source: 'playlist' as const, id: guid }, snapshot: list ? { list: `歌单“${list.name}”`, tracks: list.tracks } : undefined };
  useEffect(() => { api.playlist(guid).then(setList).catch((e) => setError((e as ApiError).message)); }, [guid]);
  return (
    <article className="artist">
      <Back navigate={navigate} />
      {error && <Notice tone="error" title={error} />}
      {!list && !error && <div className="boot"><span className="spinner" /></div>}
      {list && <>
        <header className="list-head"><h1>{list.name}</h1><span className="num">{list.total.toLocaleString('zh-CN')} 首</span>{list.total > 0 && <Play what={from} title={`歌单${list.name}`} devices={devices} label="播放歌单" />}</header>
        {list.tracks.length > 30 && <Filter q={q} setQ={setQ} label="在这个歌单里找" />}
        <Tracks tracks={hit.slice(0, shown)} from={from} devices={devices} showAlbum navigate={navigate} />
        {q.trim() && !hit.length && <p className="muted">这个歌单里没有找到。</p>}
        {shown < hit.length && <More onMore={grow} />}
        {!q && shown >= list.tracks.length && list.total > list.tracks.length && <p className="muted center">只列前 {list.tracks.length} 首，播放时全都会放。</p>}
        {list.total === 0 && <p className="muted">这个歌单里没有曲库能放的歌。</p>}
      </>}
    </article>
  );
}

function Front({ devices, navigate }: { devices: Device[]; navigate: Nav }) {
  const [shelf, setShelf] = useState<Shelf | null>(() => (keepNext || Date.now() - keptAt < DRAW ? keptShelf : null));
  const fresh = useRef(!shelf);
  const [drawing, setDrawing] = useState(false);
  useEffect(() => { keepNext = false; }, []);
  const [lib, setLib] = useState<LibraryStatus | null>(keptLib);
  const [fn, setFn] = useState<FeiniuInfo | null>(keptFn);
  const [error, setError] = useState<string | null>(null);
  const lead = shelf?.newest?.find((a) => a.cover) ?? shelf?.wall?.[0];
  useBackdrop(lead ? songPicture({ title: lead.name, artist: lead.artist, cover: lead.cover }) : undefined);

  const [lack, setLack] = useState(0);
  useEffect(() => { api.missing().then((r) => setLack(r.songs.length)).catch(() => {}); }, []);

  const running = lib?.running ?? false;
  useEffect(() => {
    let on = true;
    const load = async () => {
      try {
        const [l, f] = await Promise.all([api.library(), api.feiniu()]);
        if (!on) return;
        setLib(keptLib = l.library);
        setFn(keptFn = f);
        if (!l.library.running) {
          const s = await api.shelf();
          if (!on) return;
          // Every draw differs; keep the one already on screen.
          if (fresh.current || !keptShelf || keptShelf.albums !== s.albums) {
            fresh.current = false; keptShelf = s; keptAt = Date.now(); setShelf(s); }
          keep(s.newest); keep(s.wall);
        }
        setError(null);
      } catch (e) {
        if (on) setError((e as ApiError).message);
      }
    };
    load();
    const t = setInterval(() => { if (!document.hidden) load(); }, running ? 1500 : 30000);
    return () => { on = false; clearInterval(t); };
  }, [running]);

  const redraw = async () => {
    setDrawing(true);
    try {
      const s = await api.shelf();
      keptShelf = s;
      keptAt = Date.now();
      setShelf(s);
      keep(s.newest); keep(s.wall);
      setError(null);
    } catch (e) {
      setError((e as ApiError).message);
    } finally {
      setDrawing(false);
    }
  };

  if (!lib || !fn) return error ? <Notice tone="error" title={error} /> : <div className="boot"><span className="spinner" /></div>;
  const n = (v: number) => v.toLocaleString('zh-CN');
  const artists = shelf?.artists ?? [];
  const newest = shelf?.newest ?? [];
  // Without the wall, 换一批 only redraws the picks, so it sits in their heading instead of floating alone.
  const wall = !!shelf?.wall && shelf.wall.length > 11;
  const picks = !!shelf?.picks?.length;
  const pills = <>
            {lack > 0 && <a className="pill" href="#/library/missing" onClick={(e) => { e.preventDefault(); navigate({ page: 'library', kind: 'missing' }); }}><svg viewBox="0 0 18 18" width="16" height="16" aria-hidden="true"><circle cx="9" cy="9" r="7.2" fill="none" stroke="currentColor" strokeWidth="1.6" strokeDasharray="3.4 2.25" /><circle cx="9" cy="9" r="1.8" fill="currentColor" /></svg>缺歌<span className="num">{lack}</span></a>}
            {shelf && <button className="pill" disabled={drawing} onClick={redraw}>{drawing ? <span className="spinner spinner-tiny" /> : <svg viewBox="0 0 18 18" width="16" height="16" aria-hidden="true"><path d="M15.5 9a6.5 6.5 0 1 1-2-4.7M15.5 1.5v4h-4" fill="none" stroke="currentColor" strokeWidth="1.6" /></svg>}换一批</button>}
  </>;

  // 曲库的来源，按先后：飞牛音乐、Navidrome、Jellyfin、Emby、音乐文件夹，可以同时开几个。
  const names = (fn.use?.order ?? []).map((k) => k === 'files' ? '音乐文件夹' : fn.use!.servers.find((x) => x.kind === k)?.name ?? k);
  const from = names.length ? names.join('、') : fn.use ? undefined : fn.feiniu.linked ? '飞牛音乐' : undefined;
  const syncing = names.filter((x) => x !== '音乐文件夹');

  return (
    <div className="library">
      <header className="lib-head">
        <h1><span className="num">{n(running ? Math.max(lib.seen, lib.tracks) : lib.tracks)}</span> 首歌</h1>
        <p className="lib-sub">{running ? (syncing.length ? `正在从${pad(syncing.join('、'))}同步` : '正在扫描音乐文件夹') : <>{shelf && shelf.albums > 0 && <>{n(shelf.albums)} 张专辑，</>}{n(lib.artists)} 位歌手{from ? <>，来自{pad(from)}</> : lib.tracks > 0 && <>，来自音乐文件夹</>}</>}</p>
        <a className="lib-search glass" href="#/search" onClick={(e) => { e.preventDefault(); navigate({ page: 'search' }); }}>
          <svg viewBox="0 0 20 20" width="19" height="19" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6" fill="none" stroke="currentColor" strokeWidth="1.8" /><path d="M13 13l5 5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg>
          <span>歌名、歌手、专辑</span>
        </a>
      </header>
      {error && <Notice tone="error" title={error} />}
      {fn.feiniu.expired ? (
        <Notice tone="error" title="飞牛音乐的登录已失效">
          <div className="notice-actions"><button className="btn btn-small" onClick={() => navigate({ page: 'account' })}>重新登录</button></div>
        </Notice>
      ) : !from && !running && lib.tracks === 0 && (
        <Notice tone="warn" title="曲库还是空的">
          <p>连接飞牛音乐、Navidrome、Jellyfin 或 Emby，或者把音乐文件夹只读挂载到容器的 /music。</p>
          <div className="notice-actions"><button className="btn btn-small" onClick={() => navigate({ page: 'account' })}>去设置</button></div>
        </Notice>
      )}

        <>
          {wall && <Wall albums={shelf!.wall!} navigate={navigate} />}
          {(shelf || lack > 0) && (wall || !picks) && <div className="redraw">{pills}</div>}
          <Favorites devices={devices} navigate={navigate} />
          <Playlists devices={devices} navigate={navigate} />
          {shelf?.picks && shelf.picks.length > 0 && (
            <section className="shelf">{wall ? <h2>随手翻到的</h2> : <div className="shelf-head"><h2>随手翻到的</h2><div className="redraw">{pills}</div></div>}<Tracks key={shelf.picks[0].id} tracks={shelf.picks} from={{ picks: { list: '随手翻到的', tracks: shelf.picks } }} devices={devices} showAlbum paged navigate={navigate} /></section>
          )}
          {newest.length > 0 && (
            <section className="shelf">
              <h2>新到的专辑</h2>
              <div className="newest">{newest.slice(0, 15).map((a, i) => <Tile key={a.id} a={a} navigate={navigate} big={i === 0} />)}</div>
            </section>
          )}
          {artists.length > 0 && (
            <section className="shelf">
              <h2>歌手</h2>
              <ul className="artists">
                {artists.map((a: Artist) => (
                  <li key={a.name}><a href={`#/library/artist/${encodeURIComponent(a.name)}`} onClick={(e) => { e.preventDefault(); navigate({ page: 'library', kind: 'artist', id: a.name }, e.currentTarget.querySelector('img')); }}>
                    <Cover cover={a.cover} title={a.name} /><b>{a.name}</b><small className="num">{n(a.tracks)} 首</small>
                  </a></li>
                ))}
              </ul>
            </section>
          )}
        </>

    </div>
  );
}

function Back({ navigate }: { navigate: Nav }) {
  return <button className="back" onClick={() => (history.length > 1 ? history.back() : navigate({ page: 'library' }))}><svg viewBox="0 0 18 14" width="18" height="14" aria-hidden="true"><path d="M17 7H2M8 1L2 7l6 6" fill="none" stroke="currentColor" strokeWidth="2" /></svg>曲库</button>;
}

function AlbumPage({ id, devices, navigate }: { id: string; devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  const { shown, grow } = useGrow();
  const [album, setAlbum] = useState<Album | null>(keptAlbums.get(id) ?? null);
  const [tracks, setTracks] = useState<Track[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [order, setOrder] = useState<SongOrder>(() => readOrder(`album:${id}`));
  const [seed, setSeed] = useState(() => Math.floor(Math.random() * 1e9));
  const chooseOrder = (o: SongOrder) => {
    if (o === 'random') setSeed(Math.floor(Math.random() * 1e9));
    setOrder(o); writeOrder(`album:${id}`, o);
  };
  useBackdrop(album ? songPicture({ title: album.name, artist: album.artist, cover: album.cover }) : undefined);
  useEffect(() => {
    api.album(id).then((r) => { setAlbum(r.album); setTracks(r.tracks); }).catch((e) => setError((e as ApiError).message));
  }, [id]);
  if (!album) return <>{error ? <><Back navigate={navigate} /><Notice tone="error" title={error} /></> : <div className="boot"><span className="spinner" /></div>}</>;
  const total = tracks?.reduce((a, t) => a + t.duration_ms, 0) ?? 0;
  const ordered = sortSongs(tracks ?? [], order, seed);
  const from = { collection: { source: 'album' as const, id }, snapshot: tracks ? { list: `专辑“${album.name}”`, tracks: ordered } : undefined };
  return (
    <article className="album">
      <div className="album-side">
        <Back navigate={navigate} />
        <Cover className="hero" cover={album.cover} title={album.name} artist={album.artist} size={1024} eager />
      </div>
      <div className="album-main">
        <h1>{album.name}</h1>
        <p className="album-by"><Singers name={album.artist} to={(a) => `#/library/artist/${encodeURIComponent(a)}`} go={(a) => navigate({ page: 'library', kind: 'artist', id: a })} /><span className="num">{album.tracks} 首{total > 0 && `，${Math.round(total / 60000)} 分钟`}</span><Play what={from} title={album.name} devices={devices} label="播放专辑" /></p>
        {error && <Notice tone="error" title={error} />}
        {tracks && <SortChips order={order} choose={chooseOrder} songs={ordered} album random label="歌曲" />}
        {tracks && <Tracks tracks={ordered.slice(0, shown)} from={from} devices={devices} numbered by={album.artist} navigate={navigate} />}
        {tracks && shown < tracks.length && <More onMore={grow} />}
      </div>
    </article>
  );
}

function ArtistPage({ name, devices, navigate }: { name: string; devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  const [tracks, setTracks] = useState<Track[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const { shown, grow } = useGrow();
  const [q, setQ] = useState('');
  // A singer's list has no order of its own worth a button: oldest release first, unless asked.
  const [order, setOrder] = useState<SongOrder>(() => { const v = readOrder(`artist:${name}`); return v === 'default' ? 'old' : v; });
  const [seed, setSeed] = useState(() => Math.floor(Math.random() * 1e9));
  const chooseOrder = (o: SongOrder) => {
    if (o === 'random') setSeed(Math.floor(Math.random() * 1e9)); // the same button again draws again
    setOrder(o); writeOrder(`artist:${name}`, o);
  };
  const [albumOrder, setAlbumOrder] = useState<AlbumOrder>(() => readAlbumOrder(`artist:${name}`));
  const chooseAlbumOrder = (o: AlbumOrder) => { setAlbumOrder(o); writeAlbumOrder(`artist:${name}`, o); };
  const ordered = sortSongs(tracks ?? [], order, seed);
  const hit = within(ordered, q);
  const from = { collection: { source: 'artist' as const, name }, snapshot: tracks ? { list: `${name}的歌`, tracks: ordered } : undefined };
  useEffect(() => {
    api.artist(name).then((r) => setTracks(r.tracks ?? [])).catch((e) => setError((e as ApiError).message));
  }, [name]);
  const albums = new Map<string, Album & { year?: number }>();
  for (const t of tracks ?? []) {
    if (!t.album_id || !t.album) continue;
    const a = albums.get(t.album_id) ?? { id: t.album_id, name: t.album, artist: t.artist, cover: '', tracks: 0, added_ms: 0 };
    a.tracks++;
    a.cover ||= t.cover ?? '';
    if (t.year && t.year > 0 && (!a.year || t.year < a.year)) a.year = t.year;
    albums.set(t.album_id, a);
  }
  const byCount = [...albums.values()].sort((a, b) => b.tracks - a.tracks);
  // Albums are shown oldest first; with no year anywhere, by name — the buttons say which.
  const dated = hasAlbumYear(byCount);
  const shownAlbumOrder: AlbumOrder = dated ? albumOrder : 'name';
  const list = sortAlbums(byCount, shownAlbumOrder);
  const lead = list.find((a) => a.cover);
  useBackdrop(tracks ? songPicture({ title: name, cover: lead?.cover }) : undefined);
  return (
    <article className="artist">
      <Back navigate={navigate} />
      <header className="artist-head">
        <Cover key={lead?.cover} className="hero" cover={lead?.cover} title={name} size={600} eager />
        <div><h1>{name}</h1>{tracks && <p className="album-by"><span className="num">{tracks.length.toLocaleString('zh-CN')} 首，{list.length} 张专辑</span>{tracks.length > 0 && <Play what={from} title={`${name}的歌`} devices={devices} label="播放这位歌手" />}</p>}</div>
      </header>
      {error && <Notice tone="error" title={error} />}
      {list.length > 0 && (
        <Fold id={`artist-albums\u0000${name}`} title="专辑" count={list.length}
          aside={<AlbumSortChips order={shownAlbumOrder} choose={chooseAlbumOrder} albums={list} />}>
          <div className="album-grid">{list.map((a) => <Tile key={a.id} a={a} navigate={navigate} />)}</div>
        </Fold>
      )}
      {tracks && tracks.length > 0 && (
        <Fold id={`artist-songs\u0000${name}`} title="歌曲" count={tracks.length}
          aside={<SortChips order={order} choose={chooseOrder} songs={ordered} random defaultChip={false} />}>
          {tracks.length > 30 && <Filter q={q} setQ={setQ} label={`在${name}的歌里找`} />}
          <Tracks tracks={hit.slice(0, shown)} from={from} devices={devices} showAlbum by={name} navigate={navigate} />
          {q.trim() && !hit.length && <p className="muted">没有找到。</p>}
          {shown < hit.length && <More onMore={grow} />}
        </Fold>
      )}
      {tracks && tracks.length === 0 && <p className="muted">曲库里没有这位歌手的歌。</p>}
    </article>
  );
}

function MissingPage({ navigate }: { navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  const { shown, grow } = useGrow();
  const [songs, setSongs] = useState<Missing[] | null>(null);
  const [gone, setGone] = useState<Missing | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => { api.missing().then((r) => setSongs(r.songs)).catch((e) => setError((e as ApiError).message)); }, []);
  useEffect(() => {
    if (!gone) return;
    const t = setTimeout(() => setGone(null), 8000);
    return () => clearTimeout(t);
  }, [gone]);
  const take = async (s: Missing, back = false) => {
    setError(null);
    if (!back) setSongs((l) => l?.filter((x) => x !== s) ?? null);
    try {
      setSongs((await api.dismissMissing(s.title, s.artist, back)).songs);
      setGone(back ? null : s);
    } catch (e) {
      setError((e as ApiError).message);
      api.missing().then((r) => setSongs(r.songs), () => {});
    }
  };
  return (
    <article className="artist">
      <Back navigate={navigate} />
      <header className="lack-head">
        <div><h1>缺歌清单</h1><p>近 180 天从线上放过、曲库里还没有的歌，和同步过来的网易云歌单里曲库没有的歌。补进曲库、同步后自动消失；识别错的、不想要的，移除就好。</p></div>
        {!!songs?.length && <a className="btn" href="/api/library/missing.csv" download>导出表格</a>}
      </header>
      {error && <Notice tone="error" title={error} />}
      {!songs && !error && <div className="boot"><span className="spinner" /></div>}
      {songs?.length === 0 && <p className="muted">点过的歌，曲库里都有。</p>}
      {!!songs?.length && (
        <ol className="hits lacks">
          {[...songs].sort((a, b) => b.plays - a.plays || b.last_ms - a.last_ms).slice(0, shown).map((s) => (
            <li key={`${s.title} ${s.artist} ${s.last_ms}`}>
              <button type="button" className="hit" onClick={() => { lookFor(`${s.title} ${s.artist}`.trim()); navigate({ page: 'search' }); }} aria-label={`在线找${s.title}`}>
                <i><Cover title={s.title} artist={s.artist} /></i>
                <span><b>{s.title}</b><small>{[s.artist || '没有歌手信息', s.plays > 0 && `放过 ${s.plays} 次`, s.last_ms > 0 && day(s.last_ms), s.lists?.length && `在网易云歌单${s.lists.map((l) => `“${l}”`).join('')}里`].filter(Boolean).join('　')}</small></span>
              </button>
              <button type="button" className="lack-x" onClick={() => take(s)} aria-label={`移除${s.title}`} title="移除"><svg viewBox="0 0 16 16" width="13" height="13" aria-hidden="true"><path d="M2 2l12 12M14 2L2 14" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" /></svg></button>
            </li>
          ))}
        </ol>
      )}
      {!!songs && shown < songs.length && <More onMore={grow} />}
      {gone && createPortal(<button type="button" className="play-state ok" onClick={() => take(gone, true)}><span role="status">已移除《{gone.title}》，点这里撤销</span></button>, document.body)}
    </article>
  );
}

/** A list that is not kept here: a 网易云 playlist copied over, or a chart. */
const fixed = (id: string) => id.startsWith('mirror:') || id.startsWith('chart:');
const n = (v: number) => v.toLocaleString('zh-CN');

function ago(ms?: number) {
  if (!ms) return '';
  const m = Math.round((Date.now() - ms) / 60000);
  return m < 1 ? '刚刚' : m < 60 ? `${m} 分钟前` : m < 24 * 60 ? `${Math.round(m / 60)} 小时前` : day(ms);
}

/** 共 100 首 · 曲库有 12 · 在线可放 80 · 暂时放不了 8 */
function SumLine({ s }: { s: ListSummary }) {
  return (
    <p className="list-sum num">
      <span>共 {n(s.total)} 首</span>
      <span className="sum-lib">曲库有 {n(s.library)}</span>
      {s.online > 0 && <span className="sum-on">在线可放 {n(s.online)}</span>}
      {s.missing > 0 && <span className="sum-miss">暂时放不了 {n(s.missing)}</span>}
    </p>
  );
}

/** How much of a list the library has, as a bar. */
function Meter({ s }: { s: ListSummary }) {
  const w = (v: number) => `${s.total ? (v / s.total) * 100 : 0}%`;
  return <span className="list-meter" aria-hidden="true"><i className="m-lib" style={{ width: w(s.library) }} /><i className="m-on" style={{ width: w(s.online) }} /></span>;
}

function NeteaseShelf({ devices, navigate, all = false }: { devices: Device[]; navigate: Nav; all?: boolean }) {
  const [lists, setLists] = useState<ListInfo[] | null>(null);
  const [linked, setLinked] = useState(false);
  const [adding, setAdding] = useState(false);
  const load = () => api.neteaseLists().then((r) => { setLists(r.lists); setLinked(r.linked); }).catch(() => setLists([]));
  useEffect(() => { load(); }, []);
  if (!lists) return null;
  // On the front only once there is something, or an account to take from.
  if (!all && !lists.length && !linked) return null;
  const sub = (l: ListInfo) => l.sync_error ? '上次没刷新成' : `${n(l.trackCount)} 首`;
  return (
    <section className="shelf">
      <header className="shelf-head">
        <h2>网易云歌单{lists.length > 0 && <small className="num">{lists.length}</small>}</h2>
        <button type="button" className="shelf-more" onClick={() => setAdding((v) => !v)} aria-expanded={adding}>{adding ? '收起' : '添加'}</button>
      </header>
      {adding && <FollowNetease linked={linked} onDone={(l) => { load(); if (l) navigate(listHref(l)); }} />}
      {lists.length === 0 && !adding && <p className="muted">把网易云的歌单同步过来：只读，每天自动刷新，曲库有的歌放曲库的。</p>}
      {lists.length > 0 && (all
        ? <ul className="list-grid">{lists.map((l) => <ListTile key={l.guid} l={l} sub={sub(l)} devices={devices} navigate={navigate} />)}</ul>
        : <ul className="rail list-rail">{lists.slice(0, 12).map((l) => <ListTile key={l.guid} l={l} sub={sub(l)} devices={devices} navigate={navigate} />)}</ul>)}
    </section>
  );
}

function FollowNetease({ linked, onDone }: { linked: boolean; onDone: (l?: ListInfo) => void }) {
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [mine, setMine] = useState<NeteaseMineList[] | null>(null);
  useEffect(() => { if (linked) api.neteaseMine().then((r) => setMine(r.lists)).catch((e) => setError((e as ApiError).message)); }, [linked]);
  const follow = async (what: { link: string } | { liked: true }, key: string, open: boolean) => {
    setBusy(key); setError(null);
    try {
      const l = await api.neteaseFollow(what);
      if ('link' in what) setLink('');
      setMine((m) => m?.map((x) => (x.id === key || (key === 'liked' && x.liked) ? { ...x, followed: l.guid } : x)) ?? null);
      onDone(open ? l : undefined);
    } catch (e) { setError((e as ApiError).message); } finally { setBusy(''); }
  };
  return (
    <div className="follow glass">
      <form className="follow-link" onSubmit={(e) => { e.preventDefault(); if (link.trim()) follow({ link: link.trim() }, 'link', true); }}>
        <input type="text" value={link} onChange={(e) => setLink(e.target.value)} placeholder="网易云歌单的分享链接或 ID" aria-label="网易云歌单的分享链接或 ID" autoComplete="off" />
        <button className="btn btn-small" disabled={!link.trim() || !!busy}>{busy === 'link' ? <span className="spinner spinner-tiny" /> : '同步'}</button>
      </form>
      {error && <p className="follow-error" role="alert">{error}</p>}
      {linked ? (
        <>
          <p className="follow-note">已连接的网易云账号里的歌单：</p>
          {!mine && !error && <div className="boot"><span className="spinner" /></div>}
          {mine && <ul className="follow-mine">{mine.map((m) => (
            <li key={m.id}>
              <Cover cover={m.cover} title={m.name} />
              <span><b>{m.liked ? '我喜欢的音乐' : m.name}</b><small className="num">{n(m.count)} 首{!m.mine && m.owner ? `　${m.owner}` : ''}</small></span>
              {m.followed ? <span className="follow-done">已同步</span>
                : <button type="button" className="btn btn-quiet btn-small" disabled={!!busy} onClick={() => follow(m.liked ? { liked: true } : { link: m.id }, m.liked ? 'liked' : m.id, false)}>{busy === (m.liked ? 'liked' : m.id) ? <span className="spinner spinner-tiny" /> : '同步'}</button>}
            </li>
          ))}</ul>}
        </>
      ) : <p className="follow-note">在设置里连上网易云账号，就能直接从账号里挑，也能同步“我喜欢的音乐”。</p>}
      <p className="follow-note">只从网易云单向同步，每天刷新一次；这里只能看、不能改。</p>
    </div>
  );
}

const stateWord = (e: ListEntry) => e.state === 'library' ? '曲库' : e.state === 'online' ? (e.by_name ? '按歌名找' : '在线') : '放不了';

function EntryRow({ e, i, id, devices, ranked, navigate }: { e: ListEntry; i: number; id: string; devices: Device[]; ranked: boolean; navigate: Nav }) {
  const t = e.track;
  const online: OnlineSong | null = e.state === 'online' && e.key ? { key: e.key, source: (e.source ?? 'kuwo') as OnlineSong['source'], title: e.title, artist: e.artist, album: e.album, duration_ms: e.duration_ms ?? 0, restricted: false, cover: e.cover } : null;
  return (
    <li className={`entry is-${e.state}`}>
      {ranked && <span className="entry-rank num">{i + 1}</span>}
      <i className="entry-cover"><Cover cover={t?.cover ?? e.cover} title={e.title} artist={e.artist} /></i>
      <span className="entry-name">
        <b>{e.title}</b>
        <small><Singers name={e.artist} to={(a) => `#/library/artist/${encodeURIComponent(a)}`} go={(a) => { if (!t) { lookFor(`${e.title} ${e.artist}`.trim()); navigate({ page: 'search' }); return; } navigate({ page: 'library', kind: 'artist', id: a }); }} /></small>
      </span>
      <span className={`entry-state st-${e.state}`}>{stateWord(e)}</span>
      <span className="num entry-len">{length(t?.duration_ms ?? e.duration_ms)}</span>
      {t ? <Play what={{ collection: { source: 'playlist', id }, start: t.id }} title={e.title} devices={devices} />
        : online ? <Play what={{ single: { source: 'online', id: online.key, title: e.title, artist: e.artist }, song: onlineHere(online) }} title={e.title} devices={devices} />
        : <button type="button" className="play-btn entry-find" aria-label={`在线找${e.title}`} title="去搜一下" onClick={() => { lookFor(`${e.title} ${e.artist}`.trim()); navigate({ page: 'search' }); }}><svg viewBox="0 0 20 20" width="15" height="15" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6" fill="none" stroke="currentColor" strokeWidth="2" /><path d="M13 13l5 5" stroke="currentColor" strokeWidth="2" strokeLinecap="round" /></svg></button>}
    </li>
  );
}

function FixedListPage({ id, devices, navigate }: { id: string; devices: Device[]; navigate: Nav }) {
  useEffect(() => { keepNext = true; }, []);
  const [d, setD] = useState<{ list: ListInfo; entries: ListEntry[]; tracks: Track[]; summary: ListSummary } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState('');
  const [said, setSaid] = useState<{ text: string; to?: Place } | null>(null);
  const [q, setQ] = useState('');
  const { shown, grow } = useGrow();
  const chart = id.startsWith('chart:');
  const load = () => api.listDetail(id).then((r) => { setD(r); setError(null); }).catch((e) => setError((e as ApiError).message));
  useEffect(() => { load(); }, [id]);
  useBackdrop(d?.list.coverId ? songPicture({ title: d.list.name, cover: d.list.coverId }) : undefined);
  const sync = async () => {
    setBusy('sync'); setSaid(null);
    try { await api.listSync(id); await load(); setSaid({ text: '刷新好了' }); } catch (e) { setSaid({ text: (e as ApiError).message }); await load(); } finally { setBusy(''); }
  };
  const drop = async () => {
    if (!confirm(`不再同步“${d?.list.name}”？只删掉这里的副本，网易云那边不动。`)) return;
    setBusy('drop');
    try { await api.deleteList(id); navigate({ page: 'library', kind: 'playlists' }); } catch (e) { setSaid({ text: (e as ApiError).message }); setBusy(''); }
  };
  const save = async () => {
    const [, p, k] = id.split(':');
    setBusy('save'); setSaid(null);
    try { const r = await api.chartSave(p, k); setSaid({ text: `存好了：歌单“${r.list.name}”，${r.added} 首`, to: listHref(r.list) }); } catch (e) { setSaid({ text: (e as ApiError).message }); } finally { setBusy(''); }
  };
  const k = q.trim().toLowerCase();
  const all = (d?.entries ?? []).map((e, i) => ({ e, i })).filter(({ e }) => !k || `${e.title} ${e.artist} ${e.album ?? ''}`.toLowerCase().includes(k));
  const can = all.filter(({ e }) => e.state !== 'missing'), cannot = all.filter(({ e }) => e.state === 'missing');
  const l = d?.list, s = d?.summary;
  return (
    <article className="artist">
      <Back navigate={navigate} />
      {error && <Notice tone="error" title={error} />}
      {!d && !error && <div className="boot"><span className="spinner" /></div>}
      {l && s && <>
        <header className="fixed-head">
          {!chart && <Cover className="hero" cover={l.coverId} title={l.name} size={600} eager />}
          <div>
            <p className="fixed-kind">{chart ? '榜单 · 只读' : `网易云${l.liked ? ' · 我喜欢的音乐' : ''} · 只读`}</p>
            <h1>{l.name}</h1>
            <SumLine s={s} />
            <Meter s={s} />
            <p className="fixed-when">{chart ? `${ago(l.synced_ms)}读的，半小时更新一次` : `${l.synced_ms ? `${ago(l.synced_ms)}同步` : '还没同步'}，每天自动刷新`}</p>
            <div className="fixed-acts">
              {s.library > 0 && <Play what={{ collection: { source: 'playlist', id }, snapshot: { list: chart ? l.name : `歌单“${l.name}”`, tracks: d!.tracks } }} title={`${l.name}里曲库有的歌`} devices={devices} label={`放曲库里的 ${s.library} 首`} />}
              {!chart && <button type="button" className="btn btn-quiet btn-small" disabled={!!busy} onClick={sync}>{busy === 'sync' ? <span className="spinner spinner-tiny" /> : '现在刷新'}</button>}
              {chart && <button type="button" className="btn btn-quiet btn-small" disabled={!!busy} onClick={save}>{busy === 'save' ? <span className="spinner spinner-tiny" /> : '存成歌单'}</button>}
              {s.library < s.total && <a className="btn btn-quiet btn-small" href={`/api/lists/${encodeURIComponent(id)}/missing.csv`} download>导出曲库没有的</a>}
              {!chart && <button type="button" className="btn btn-quiet btn-small" disabled={!!busy} onClick={drop}>不再同步</button>}
            </div>
          </div>
        </header>
        {l.sync_error && <Notice tone="warn" title="上次刷新没成，先用着之前同步的">{l.sync_error}</Notice>}
        {said && <Notice tone="info" title={said.text}>{said.to && <div className="notice-actions"><button className="btn btn-small" onClick={() => navigate(said.to!)}>去看看</button></div>}</Notice>}
        {s.total > 30 && <Filter q={q} setQ={setQ} label="在这里面找" />}
        <ol className="entries">{can.slice(0, shown).map(({ e, i }) => <EntryRow key={i} e={e} i={i} id={id} ranked={chart} devices={devices} navigate={navigate} />)}</ol>
        {shown < can.length && <More onMore={grow} />}
        {cannot.length > 0 && (
          <details className="entries-out">
            <summary>暂时放不了的 <span className="num">{cannot.length}</span> 首</summary>
            <p className="muted">在线的平台都找不到能放的版本。补进曲库就能放，或者点放大镜去搜一下。</p>
            <ol className="entries">{cannot.map(({ e, i }) => <EntryRow key={i} e={e} i={i} id={id} ranked={chart} devices={devices} navigate={navigate} />)}</ol>
          </details>
        )}
        {k && !all.length && <p className="muted">没有找到。</p>}
      </>}
    </article>
  );
}
