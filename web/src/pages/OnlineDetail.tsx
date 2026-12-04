import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type Device, type OnlineAlbum, type OnlineSong } from '../api';
import { Cover } from '../components/Cover';
import { Fold } from '../components/Fold';
import { Play, PlaybackTarget } from '../components/Play';
import { AlbumSortChips, SortChips } from '../components/SortChips';
import { SourceIcon } from '../components/SourceIcon';
import { useToast } from '../components/Toast';
import { deviceTitle, length, singers as people } from '../copy';
import { connected } from '../ear';
import { hereName } from '../here';
import { href, type Place } from '../nav';
import { holds, keepGathered, keptAlbumId, keptGathered, low } from '../onlineGroups';
import { knownAlbum, loadAlbum, useAlbumFacts, useAlbumFactsFor } from '../onlineAlbum';
import { useAlbumCount } from '../onlineCount';
import { useTarget } from '../outputs';
import { playOn } from '../playback';
import { stopLabel } from '../route';
import { hasAlbumYear, readAlbumOrder, readOrder, sortAlbums, sortSongs, writeAlbumOrder, writeOrder, type AlbumOrder, type SongOrder } from '../sort';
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
  const album = kind === 'album';
  const listTitle = album ? `专辑“${name}”` : `${name}的歌`;

  const [songs, setSongs] = useState<OnlineSong[]>(() => keptGathered(kind, name, of, place.src) ?? []);
  const [src, setSrc] = useState<OnlineSong['source'] | ''>((place.src as OnlineSong['source'] | undefined) ?? ''); // which online source this page shows: '' is all of them
  const [busy, setBusy] = useState(true);
  const [paging, setPaging] = useState(false);
  const [more, setMore] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [busyKey, setBusyKey] = useState('');
  const orderScope = `${kind}\u0000${name}\u0000${of ?? ''}\u0000${place.src ?? ''}`;
  const pageKey = `${kind}\u0000${name}\u0000${of ?? ''}`; // the folded state follows the page, not the source chosen on it
  const [order, setOrder] = useState<SongOrder>(() => readOrder(orderScope));
  const chooseOrder = (o: SongOrder) => { setOrder(o); writeOrder(orderScope, o); };
  const [albumOrder, setAlbumOrder] = useState<AlbumOrder>(() => readAlbumOrder(orderScope));
  const chooseAlbumOrder = (o: AlbumOrder) => { setAlbumOrder(o); writeAlbumOrder(orderScope, o); };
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
    held.current = keptGathered(kind, name, of, place.src) ?? [];
    setSongs(held.current);
    setSrc((place.src as OnlineSong['source'] | undefined) ?? '');
    setBusy(true); setPaging(false); setMore(true); setError(null);
    fill(FIRST);
    return () => { turn.current += 1; };
  }, [query, place.src]); // eslint-disable-line react-hooks/exhaustive-deps

  const scoped = useMemo(() => (src ? songs.filter((s) => s.source === src) : songs), [songs, src]);
  const srcs = useMemo<OnlineSong['source'][]>(() => [...new Set(songs.map((s) => s.source))], [songs]); // the sources seen, in the order they answered

  // An album page asks the platform for the album itself: that is the only place the track
  // numbers and the whole track list are. The album's own ID comes from the search that led
  // here; when that has been forgotten (a reload, a page opened later), the songs it found
  // still name the album they are from.
  const keptId = album ? keptAlbumId('album', name, of, place.src) : undefined;
  const guided = album && src
    ? scoped.find((s) => s.source === src && !!s.album_id && (!s.album || holds(s.album, name)))
    : undefined;
  const albumId = keptId ?? guided?.album_id;
  const detailSrc = (keptId ? src : guided?.source ?? src) as OnlineSong['source'] | '';
  const [detail, setDetail] = useState<OnlineAlbum | null>(() => (albumId && detailSrc ? knownAlbum(detailSrc, albumId, false) : null));
  useEffect(() => {
    if (!albumId || !detailSrc) { setDetail(null); return; }
    let on = true;
    const hit = knownAlbum(detailSrc, albumId, false);
    if (hit) setDetail(hit);
    void loadAlbum(detailSrc, albumId, false).then((v) => { if (on && v) setDetail(v); });
    return () => { on = false; };
  }, [albumId, detailSrc]);
  const exact = !!album && !!detail && detail.source === detailSrc && !!detailSrc && !!detail.songs?.length;
  const pool = useMemo(() => {
    if (!exact) return scoped;
    // The album's own list first, in its own order; a song the search found but the album did
    // not list (some servers only list what their own source can resolve) is kept, after them:
    // an album page should hold every song the platform has, not only those it answered with.
    const out = [...detail!.songs!];
    const keys = new Set(out.map((s) => s.key));
    for (const s of scoped) {
      if (s.source !== detailSrc || keys.has(s.key)) continue;
      if (!s.album || !holds(s.album, name)) continue;
      if (out.some((x) => low(x.title) === low(s.title))) continue;
      keys.add(s.key);
      out.push(s);
    }
    return out;
  }, [exact, detail, scoped, detailSrc, name]);

  /** The songs of this very page: what the words name, one copy of a song per source (so the same
     song from 网易云 and from LXServer are both there, each labelled, but copies inside one source
     are not repeated). An album asked for by its ID is taken as it is: the platform listed it. */
  const mine = useMemo(() => {
    const out: OnlineSong[] = [];
    const seen = new Map<string, number>();
    for (const s of pool) {
      // Two artists can put out albums with the same name; a person named in the address
      // must still be one of the artists of the song (洛雪's 十一月的萧邦 by Zayn杨 is not 周杰伦's).
      const byArtist = !of || holds(s.artist, of) || people(s.artist).some((a) => holds(a, of));
      const ok = album ? ((exact || (s.album ? holds(s.album, name) : false)) && byArtist) : people(s.artist).some((a) => holds(a, name));
      if (!ok) continue;
      const k = `${s.source}\u0000${s.track ?? 0}\u0000${low(s.title)}`;
      const at = seen.get(k);
      if (at === undefined) { seen.set(k, out.length); out.push(s); }
      else if (out[at].restricted && !s.restricted) out[at] = s;
    }
    return out;
  }, [pool, name, kind, of, exact]);

  const title = name;
  const cover = mine.find((s) => s.cover)?.cover;
  const where = of ?? (album ? people(mine[0]?.artist ?? '')[0] : name);
  useBackdrop(mine.length ? songPicture({ title, artist: where, cover }, album ? 1024 : 600) : undefined);

  // An album's natural order is its track numbers — the ones without a number stay where the
  // platform put them, at the end. A person's list stays in the order the songs were found.
  const effective: SongOrder = order === 'default' && album ? 'track' : order;
  const ordered = useMemo(() => sortSongs(mine, effective), [mine, effective]);
  const playable = ordered.filter((s) => !s.restricted);
  // An artist's albums, each with the earliest year its songs name, in the order the sources
  // gave them (most songs first); the chips above the shelf reorder what is here. Albums the
  // platform can name by ID are asked for their own year and size: a search answer has neither.
  const albums = useMemo(() => {
    const m = new Map<string, { key: string; name: string; artist: string; source: OnlineSong['source']; cover?: string; count: number; year?: number; albumId?: string }>();
    for (const s of mine) {
      if (!s.album) continue;
      const a = people(s.artist)[0] ?? title;
      const k = `${s.source}\u0000${low(s.album)}\u0000${low(a)}`;
      let g = m.get(k);
      if (!g) m.set(k, g = { key: k, name: s.album, artist: a, source: s.source, cover: undefined, count: 0 });
      g.count += 1;
      g.cover ||= s.cover;
      g.albumId ||= s.album_id;
      if (s.year && s.year > 0 && (!g.year || s.year < g.year)) g.year = s.year;
    }
    return [...m.values()].sort((a, b) => b.count - a.count);
  }, [mine, title]);

  // Asked album by album in the background; the shelf re-sorts itself as the years arrive.
  const facts = useAlbumFactsFor(albums);
  const shelf = useMemo(() => albums.map((a) => {
    const f = facts[a.key];
    return f ? { ...a, year: f.year || a.year, count: f.count || a.count } : a;
  }), [albums, facts]);

  // Albums go oldest first, as the library's do; a source that names no year falls back to
  // names, and its chips say so.
  const datedAlbums = hasAlbumYear(shelf);
  const shownAlbumOrder: AlbumOrder = datedAlbums ? albumOrder : 'name';
  const albumList = useMemo(() => sortAlbums(shelf, shownAlbumOrder), [shelf, shownAlbumOrder]);

  const speaker = connected(devices).find((d) => d.device_id === target);
  const tv = activeTV(target);
  const output = tv?.name ?? (speaker ? deviceTitle(speaker) : hereName);
  const minutes = Math.round(playable.reduce((a, s) => a + (s.duration_ms || 0), 0) / 60000);

  const playFrom = async (from?: OnlineSong) => {
    if (!mine.length || busyKey) return;
    const list = playable;
    const start = from ? list.findIndex((s) => s.key === from.key) : 0;
    if (!list.length || start < 0) return;
    setBusyKey(from?.key ?? 'all');
    try {
      const r = await playOn(target, { online: { list: listTitle, songs: list }, start });
      if (r && output) say({ tone: 'ok', text: tv ? `${output} 已确认播放` : `${from ? `《${from.title}》` : listTitle}已送往${output}${tookNote()}` });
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
        <span><b>{s.title}</b><small>{[s.artist, album ? '' : s.album, src ? '' : stopLabel[s.source], length(s.duration_ms), s.restricted ? '要会员' : s.note].filter(Boolean).join('　')}</small></span>
      </button>
    </li>
  );

  /** Pick a source to show: only offered when more than one answered. */
  const srcChips = srcs.length > 1 && (
    <div className="kind-chips" role="group" aria-label="只看哪个音源">
      <button type="button" aria-pressed={src === ''} onClick={() => setSrc('')}>全部音源</button>
      {srcs.map((s) => <button key={s} type="button" aria-pressed={src === s} onClick={() => setSrc(s)}>{stopLabel[s]}</button>)}
    </div>
  );

  const found = mine.length;
  // Online lists open in the platforms' own order — their idea of what is hot — and the chips
  // sit on the heading of the list they sort, so nothing else can be mistaken for them.
  const songChips = (label?: string) => found > 0 ? <SortChips order={order} choose={chooseOrder} songs={mine} album={album} defaultLabel="平台热度" label={label} /> : null;
  const playAll = found ? { online: { list: listTitle, songs: playable }, start: 0 } : null;
  const retry = <button type="button" className="btn btn-quiet btn-small" onClick={() => fill(page.current + 1)}>再试一次</button>;
  // More songs are out there when the searches have more, and also when the album's own answer
  // is shorter than the album says it is (a server listing only what it can resolve).
  const short = !exact || (detail!.count || 0) > (detail!.songs?.length || 0);
  const again = more && !error && short
    ? <p className="center"><button type="button" className="btn btn-quiet load-more" disabled={paging} onClick={() => fill(page.current + 1)}>{paging ? <><span className="spinner spinner-tiny" />正在加载</> : '加载更多'}</button></p>
    : null;
  const failed = error ? <p className="field-error" role="alert">{error} {retry}</p> : null;

  const nothing = !found && !busy && (
    <p className="muted">{src ? `${stopLabel[src]}里没找到` : '在线源里没找到'}{album ? `这张专辑“${name}”` : `这位歌手“${name}”`}。 {src && <button type="button" className="btn btn-quiet btn-small" onClick={() => setSrc('')}>看全部音源</button>} <button type="button" className="btn btn-quiet btn-small" onClick={() => navigate({ page: 'search' })}>回搜索</button></p>
  );

  if (busy && !found) return <><div className="library-output"><PlaybackTarget devices={devices} /></div><article className="artist"><Back navigate={navigate} /><div className="boot"><span className="spinner" /></div></article></>;

  return <>
    <div className="library-output"><PlaybackTarget devices={devices} /></div>
    {album ? (
      <article className="album">
        <div className="album-side">
          <Back navigate={navigate} />
          <Cover className="hero" cover={cover} title={title} artist={where} size={1024} eager />
        </div>
        <div className="album-main">
          <h1>{title}</h1>
          <p className="album-by">
            <span>{where || '没有歌手信息'}</span>
            <span className="num">{src ? stopLabel[src] : '在线源'}　{found} 首{minutes > 0 && `，${minutes} 分钟`}</span>
            {playAll && playable.length > 0 && <Play what={playAll} title={title} devices={devices} label="播放专辑" />}
          </p>
          {failed}
          {srcChips}
          {found > 0 && (
            <div className="shelf-head sort-head">
              <h2>歌曲</h2>
              {songChips()}
            </div>
          )}
          {nothing}
          {found > 0 && <ol className="hits">{ordered.map((s) => row(s))}</ol>}
          {found > 0 && again}
        </div>
      </article>
    ) : (
      <article className="artist">
        <Back navigate={navigate} />
        <header className="artist-head">
          <Cover key={cover} className="hero" cover={cover} title={title} size={600} eager />
          <div>
            <h1>{title}</h1>
            {found > 0 && <p className="album-by"><span className="num">{src ? stopLabel[src] : '在线源'}　{found} 首，{albums.length} 张专辑</span>{playAll && playable.length > 0 && <Play what={playAll} title={`${title}的歌`} devices={devices} label="播放这位歌手" />}</p>}
          </div>
        </header>
        {failed}
        {srcChips}
        {nothing}
        {albums.length > 0 && (
          <Fold id={`online-albums\u0000${pageKey}`} title="专辑" count={albums.length}
            aside={<AlbumSortChips order={shownAlbumOrder} choose={chooseAlbumOrder} albums={shelf} />}>
            <div className="album-grid">
              {albumList.map((a) => (
                <OnlineAlbumTile key={`${a.source}\u0000${a.name}\u0000${a.artist}`} album={a} songs={mine} src={src} navigate={navigate} />
              ))}
            </div>
            {/* Albums are what the searches have shown so far: there are more of them further in. */}
            {again}
          </Fold>
        )}
        {found > 0 && (
          <Fold id={`online-songs\u0000${pageKey}`} title="歌曲" count={found} aside={songChips()}>
            <ol className="hits">{ordered.map((s) => row(s))}</ol>
            {again}
          </Fold>
        )}
      </article>
    )}
    {toast}
  </>;
}

/** One album of an online artist: small cover, real length, and its own detail page. */
function OnlineAlbumTile({ album, songs, src, navigate }: {
  album: { name: string; artist: string; source: OnlineSong['source']; cover?: string; count: number; albumId?: string };
  songs: OnlineSong[]; src: OnlineSong['source'] | ''; navigate: Nav;
}) {
  const source = src || album.source;
  const tile = useRef<HTMLAnchorElement>(null);
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    const el = tile.current;
    if (!el) return;
    const io = new IntersectionObserver(([entry]) => { if (entry.isIntersecting) { setVisible(true); io.disconnect(); } }, { rootMargin: '240px' });
    io.observe(el);
    return () => io.disconnect();
  }, []);
  // The album's own page says how many songs it holds; only one without an ID falls back to
  // counting what a search found.
  const known = useAlbumFacts(source, album.albumId, !!album.albumId && visible);
  const guessed = useAlbumCount(album.name, album.artist, source, album.count, !album.albumId && visible);
  const count = known?.count ?? guessed;
  const to: Place = { page: 'online', kind: 'album', id: album.name, artist: album.artist, src: source };
  const collected: OnlineSong[] = [];
  const seen = new Set<string>();
  for (const s of songs) {
    if (s.source !== source || !s.album || low(s.album) !== low(album.name)) continue;
    if (!people(s.artist).some((a) => low(a) === low(album.artist))) continue;
    const k = `${s.track ?? 0}\u0000${low(s.title)}`;
    if (seen.has(k)) continue;
    seen.add(k);
    collected.push(s);
  }
  const g = { id: '', kind: 'album' as const, name: album.name, artist: album.artist, source, cover: album.cover, albumId: album.albumId, songs: collected };
  return (
    <a ref={tile} className="tile" href={href(to)} onClick={(e) => { e.preventDefault(); keepGathered(g); navigate(to, e.currentTarget.querySelector('img')); }}>
      <Cover cover={album.cover || known?.cover} title={album.name} artist={album.artist} size={600} />
      <b>{album.name}</b><small>{count} 首</small>
    </a>
  );
}

function Back({ navigate }: { navigate: Nav }) {
  return <button className="back" onClick={() => (history.length > 1 ? history.back() : navigate({ page: 'search' }))}><svg viewBox="0 0 18 14" width="18" height="14" aria-hidden="true"><path d="M17 7H2M8 1L2 7l6 6" fill="none" stroke="currentColor" strokeWidth="2" /></svg>搜索</button>;
}
