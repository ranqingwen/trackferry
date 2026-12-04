import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type Device, type HereListed, type OnlineSaved, type OnlineShelf, type OnlineSong, type OnlineSource } from '../api';
import { Cover } from '../components/Cover';
import { Fold } from '../components/Fold';
import { Notice } from '../components/Notice';
import { Play, PlaybackTarget } from '../components/Play';
import { AlbumSortChips, SortChips } from '../components/SortChips';
import { SourceIcon } from '../components/SourceIcon';
import { length, singers as people } from '../copy';
import { href, type Place } from '../nav';
import { useTarget } from '../outputs';
import { playOn } from '../playback';
import { stopLabel } from '../route';
import { readAlbumOrder, readOrder, sortAlbums, sortSongs, writeAlbumOrder, writeOrder, type AlbumOrder, type SongOrder } from '../sort';
import { songPicture, useBackdrop } from '../stage/Stage';

type Nav = (p: Place, from?: Element | null) => void;
/** Pages of the search asked for at once: enough for a first screen, the rest on request. */
const FIRST = 2;
const low = (s: string) => s.trim().toLowerCase();
/** A source as it is written here: 网易云, 我的服务器 — whatever the layer is called. */
const nameOf = (s: string) => (stopLabel as Record<string, string>)[s] ?? s;
const yearOf = (ms?: number) => (ms && ms > 0 ? new Date(ms).getUTCFullYear() : undefined);

/** A song a search turned up, or an album read named: one shape for both. */
type Row = { key: string; source: OnlineSource; title: string; artist: string; album?: string; cover?: string; duration_ms: number; track?: number; year?: number; restricted?: boolean; dead?: string; note?: string };

/** An album on a singer's shelf: the platform's own list when it has one, the songs found when not. */
type Tile = { id: string; name: string; artist: string; cover: string; tracks: number; songs?: number; year?: number; source?: string; albumId?: string };

const ofSong = (s: OnlineSong): Row => ({ key: s.key, source: s.source, title: s.title, artist: s.artist, album: s.album, cover: s.cover, duration_ms: s.duration_ms, restricted: s.restricted, dead: s.dead, note: s.note });
const ofSaved = (s: OnlineSaved): Row => ({ key: `${s.source}:${s.id}`, source: s.source, title: s.title, artist: s.artist, album: s.album, cover: s.cover, duration_ms: s.duration_ms || s.listed_ms, track: s.track, year: s.year });
const listed = (r: Row): HereListed => ({ id: 0, online: r.key, title: r.title, artist: r.artist, album: r.album, cover: r.cover, duration_ms: r.duration_ms, source: r.source });

/** Whether one name is the other, as far as a search goes: equal, or one holding the other.
    Online albums are reached by name — the platforms name an album after its singer, not an id. */
function holds(a: string, b: string) {
  const x = low(a), y = low(b);
  return !!x && !!y && (x === y || x.includes(y) || y.includes(x));
}

/** What makes two finds the same album: its name and the singer it is credited to. */
const albumKey = (album: string, artist: string) => `${low(album)}\u0000${low(people(artist ?? '')[0] ?? '')}`;

/** An artist or an album as the online sources have it: a singer's songs and albums, or one
    album whole. Both are asked for by name; an album that the platform lists whole is shown
    as that list — its own songs only, never the same-named ones a search also brings. */
export function OnlinePage({ place, devices, navigate }: { place: Place; devices: Device[]; navigate: Nav }) {
  const album = place.kind === 'album';
  const name = place.id ?? '';
  const by = place.artist ?? '';
  const src = place.src ?? '';
  const query = album ? [name, by].filter(Boolean).join(' ') : name;
  const listTitle = album ? `专辑“${name}”` : `${name}的歌`;

  const [rows, setRows] = useState<Row[]>([]);
  const [busy, setBusy] = useState(true);
  const [paging, setPaging] = useState(false);
  const [more, setMore] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [shelf, setShelf] = useState<OnlineShelf | null>(null);
  /** The album read whole: its own track list, and nothing else. */
  const [exactRows, setExactRows] = useState<Row[] | null>(null);
  /** Which source that whole list came from: an album read from 网易云 cannot answer for 洛雪. */
  const [exactSrc, setExactSrc] = useState('');
  /** 平台没给出整张专辑时的原因：页上看得见，才知道下面是搜到的歌而不是这张的曲目。 */
  const [exactErr, setExactErr] = useState('');
  /** 平台的歌手条目：它自己的头像，和它名下真实的专辑列表。 */
  const [artistShelf, setArtistShelf] = useState<OnlineShelf | null>(null);
  const [wall, setWall] = useState<OnlineShelf[] | null>(null);
  const [wallMore, setWallMore] = useState(false);
  const [wallBusy, setWallBusy] = useState(false);
  /** 平台列表里缺年份的专辑，退回按专辑名问一次（网易云的老接口就不给年）。 */
  const [facts, setFacts] = useState<Record<string, { year?: number; songs?: number }>>({});

  const orderScope = `${place.kind === 'album' ? 'album' : 'artist'}\u0000${name}\u0000${by}\u0000${src}`;
  const [order, setOrder] = useState<SongOrder>(() => (album ? 'track' : readOrder(orderScope)));
  const [albumOrder, setAlbumOrder] = useState<AlbumOrder>(() => readAlbumOrder(orderScope));
  const chooseOrder = (o: SongOrder) => { setOrder(o); writeOrder(orderScope, o); };
  const chooseAlbumOrder = (o: AlbumOrder) => { setAlbumOrder(o); writeAlbumOrder(orderScope, o); };
  const [only, setOnly] = useState(''); // 音源 chips 选中的那一家；空是全部

  const [target] = useTarget(devices);
  const page = useRef(0);
  const hasMore = useRef(true);
  const turn = useRef(0);
  const wallPage = useRef(0);

  // The album itself, when the platform has it: the only place with the whole track list.
  useEffect(() => {
    setShelf(null);
    setExactRows(null);
    setExactSrc('');
    setExactErr('');
    if (!album) return;
    let on = true;
    void (async () => {
      // The id comes with the card that was tapped; without it, ask who has an album of this name —
      // but the source this page was opened for first: 洛雪 and 网易云 both list a 《JJ陆》,
      // and they are not the same album (14 songs against 7).
      let source = src;
      let id = place.albumId ?? '';
      if (!id) {
        try {
          // 名字搜索会把两家的同名专辑并成一条，所以先只问这一页选定的那一家。
          const found = src
            ? await api.onlineShelves('album', query, 1, src).catch(() => null)
            : null;
          const all = found ?? await api.onlineShelves('album', query);
          const fit = all.items.filter((x) => holds(x.name, name) && (!by || !x.artist || holds(x.artist, by)));
          const hit = fit.find((x) => x.source === src) ?? fit[0];
          if (hit) { source = hit.source; id = hit.id; }
        } catch { /* no catalogue: the search below still has something to show */ }
      }
      if (!id || !source) return;
      try {
        const r = await api.onlineAlbum(source, id);
        if (!on || !r.songs?.length) return;
        setShelf(r.album);
        setExactSrc(source);
        setExactRows(r.songs.map(ofSaved));
      } catch (e) { if (on) setExactErr((e as ApiError).message); /* not listed whole: fall back to the search */ }
    })();
    return () => { on = false; };
  }, [album, name, by, src, query]); // eslint-disable-line react-hooks/exhaustive-deps

  // Page by page, the platforms' answers are added below; a song already shown is not repeated.
  const fill = async (upto: number) => {
    const mine = turn.current;
    if (page.current === 0) setBusy(true); else setPaging(true);
    let stale = 0;
    try {
      while (page.current < upto && hasMore.current) {
        const r = await api.searchOnline(query, page.current + 1);
        if (turn.current !== mine) return;
        page.current += 1;
        hasMore.current = !!r.more;
        const seen = new Set(rows.map((x) => x.key));
        const add = r.songs.filter((s) => !seen.has(s.key));
        if (add.length) { setRows((have) => [...have, ...add.map(ofSong)]); stale = 0; }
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
    if (album && exactRows) return; // the album's own list is the page
    turn.current += 1;
    page.current = 0;
    hasMore.current = true;
    setRows([]);
    setBusy(true); setPaging(false); setMore(false); setError(null);
    void fill(FIRST);
    return () => { turn.current += 1; };
  }, [query, src, exactRows]); // eslint-disable-line react-hooks/exhaustive-deps

  const scoped = useMemo(() => (only ? rows.filter((r) => r.source === only) : rows), [rows, only]);
  /** The sources this page can speak for: all that answered, plus the one the album came from. */
  const sources = useMemo(() => {
    const set = new Set(rows.map((r) => r.source));
    if (exactSrc) set.add(exactSrc as OnlineSource);
    return [...set];
  }, [rows, exactSrc]);
  /** Which source the singer's shelf is asked of: the one picked, else the one this page was opened for. */
  const active = only || (sources.includes(src as OnlineSource) ? src : '') || sources[0] || '';

  // 歌手页的专辑墙要的是平台自己的专辑列表：只有它带封面、发行年和真实曲目数。
  // 从搜到的歌里归堆出来的专辑这两样都没有，同一张专辑在两家下还会被当成一张。
  useEffect(() => {
    setArtistShelf(null);
    setWall(null);
    setWallMore(false);
    wallPage.current = 0;
    if (album || !name) return;
    let on = true;
    void (async () => {
      try {
        // 只问这一家：名字搜索会把「周杰伦」在两家下的条目并成一条，拿到的是先答的那家。
        const found = active
          ? await api.onlineShelves('artist', name, 1, active).catch(() => null)
          : await api.onlineShelves('artist', name);
        if (!on || !found) return;
        const pick = found.items.find((x) => low(x.name) === low(name)) ?? found.items.find((x) => holds(x.name, name));
        if (!pick) return;
        setArtistShelf(pick);
        const p = await api.onlineArtistAlbums(pick.source, pick.id, 1);
        if (!on) return;
        wallPage.current = 1;
        setWall(p.items);
        setWallMore(p.more);
      } catch { /* 平台不给歌手页：专辑墙退回从歌里归堆 */ }
    })();
    return () => { on = false; };
  }, [album, name, active]);

  const moreWall = async () => {
    if (!artistShelf || wallBusy) return;
    setWallBusy(true);
    try {
      const p = await api.onlineArtistAlbums(artistShelf.source, artistShelf.id, wallPage.current + 1);
      wallPage.current += 1;
      setWall((have) => [...(have ?? []), ...p.items]);
      setWallMore(p.more);
    } catch { /* keep what is on screen */ } finally { setWallBusy(false); }
  };

  // 平台列表里缺年份的，按专辑名再问一次；补不上就按名字排。
  useEffect(() => {
    setFacts({});
    if (album || !name) return;
    if (wall && wall.every((x) => yearOf(x.released_ms))) return;
    let on = true;
    void api.onlineShelves('album', name).then((r) => {
      if (!on) return;
      const m: Record<string, { year?: number; songs?: number }> = {};
      for (const x of r.items) {
        const year = yearOf(x.released_ms);
        if (!year && !x.songs) continue;
        m[albumKey(x.name, x.artist ?? '')] = { year, songs: x.songs };
      }
      setFacts(m);
    }).catch(() => { /* 平台不给专辑列表：专辑墙退回按名字排 */ });
    return () => { on = false; };
  }, [album, name, wall]);

  /** The album's own list, as long as the source chosen is the one it was read from. */
  const exact = !!exactRows && (!only || only === exactSrc);

  /** What this page shows: an album's own list when it has one, else the songs that name it. */
  const songs = useMemo(() => {
    if (exact && exactRows) return exactRows;
    if (!album) return scoped;
    // Only songs that name this album: a search also brings the singer's other albums, and
    // other people's albums of the same name (洛雪 has a DJ version of everything).
    return scoped.filter((r) => r.album && holds(r.album, name) && (!by || !r.artist || holds(r.artist, by)));
  }, [exact, exactRows, album, scoped, name, by]);

  /** 从搜到的歌里归堆出来的那一份：曲目数、缺的封面和年份从这里补。 */
  const gathered = useMemo(() => {
    const m = new Map<string, { cover: string; tracks: number; year?: number }>();
    for (const r of scoped) {
      if (!r.album) continue;
      const k = albumKey(r.album, r.artist);
      const had = m.get(k);
      if (had) { had.tracks++; if (!had.cover && r.cover) had.cover = r.cover; continue; }
      m.set(k, { cover: r.cover ?? '', tracks: 1 });
    }
    return m;
  }, [scoped]);

  const albums = useMemo<Tile[]>(() => {
    // 平台自己的名单：封面、发行年、曲目数都是真的。
    if (wall) {
      return sortAlbums(wall.map((x) => {
        const k = albumKey(x.name, x.artist ?? '');
        const got = gathered.get(k);
        return {
          id: k, name: x.name, artist: x.artist ?? '', cover: x.cover || got?.cover || '',
          tracks: got?.tracks ?? 0, songs: x.songs, year: yearOf(x.released_ms) ?? facts[k]?.year,
          source: x.source, albumId: x.id,
        };
      }), albumOrder);
    }
    // 平台没有歌手页：退回从歌里归堆，年份靠另外问的那一次。
    const m = new Map<string, Tile>();
    for (const r of scoped) {
      if (!r.album) continue;
      const k = albumKey(r.album, r.artist);
      const had = m.get(k);
      if (had) { had.tracks++; if (!had.cover && r.cover) had.cover = r.cover; continue; }
      m.set(k, { id: k, name: r.album, artist: r.artist, cover: r.cover ?? '', tracks: 1,
        songs: facts[k]?.songs, year: facts[k]?.year, source: r.source });
    }
    return sortAlbums([...m.values()], albumOrder);
  }, [wall, scoped, gathered, albumOrder, facts]);

  const ordered = sortSongs(songs, album && order === 'default' ? 'track' : order, 1);
  /** The source this page is speaking for: the one picked, else the one the album came from. */
  const speaking = only || (album ? exactSrc : '');
  const lead = album
    ? (shelf?.cover ?? songs.find((x) => x.cover)?.cover)
    : (artistShelf?.cover ?? albums.find((a) => a.cover)?.cover ?? rows.find((r) => r.cover)?.cover);
  const playable = ordered.filter((x) => !x.restricted && !x.dead);
  useBackdrop(songPicture({ title: name, artist: album ? by : undefined, cover: lead }));

  const play = async (r: Row) => {
    const at = playable.findIndex((x) => x.key === r.key);
    try {
      await playOn(target, { rows: { list: listTitle, songs: playable.map(listed) }, start: at >= 0 ? at : 0 }, 'now');
    } catch (e) { setError((e as Error).message); }
  };

  const back = () => (history.length > 1 ? history.back() : navigate({ page: 'search' }));

  const backBtn = (
    <button className="back" onClick={back}><svg viewBox="0 0 18 14" width="18" height="14" aria-hidden="true"><path d="M17 7H2M8 1L2 7l6 6" fill="none" stroke="currentColor" strokeWidth="2" /></svg>搜索</button>
  );

  /** Which source to show: offered when more than one answered — 洛雪 and 网易云 both list 林俊杰. */
  const srcChips = sources.length > 1 && (
    <div className="kind-chips" role="group" aria-label="音源">
      <button type="button" aria-pressed={!only} onClick={() => setOnly('')}>全部音源</button>
      {sources.map((s) => <button key={s} type="button" aria-pressed={only === s} onClick={() => setOnly(s)}>{nameOf(s)}</button>)}
    </div>
  );

  const loadMore = !exact && more ? (
    <p className="center">
      <button type="button" className="btn" disabled={paging} onClick={() => void fill(page.current + 1)}>
        {paging ? <span className="spinner spinner-tiny" /> : '加载更多'}
      </button>
    </p>
  ) : null;

  const moreAlbums = wallMore ? (
    <p className="center">
      <button type="button" className="btn" disabled={wallBusy} onClick={() => void moreWall()}>
        {wallBusy ? <span className="spinner spinner-tiny" /> : '加载更多'}
      </button>
    </p>
  ) : null;

  const meta = (r: Row) => [people(r.artist).join(' / ') || '没有歌手信息', album ? length(r.duration_ms) : r.album,
    sources.length > 1 && !only ? nameOf(r.source) : '', r.dead ? '放不了' : r.restricted ? '要会员' : r.note].filter(Boolean).join('　');

  const songList = (list: Row[]) => (
    <ol className="hits">
      {list.map((r) => {
        const locked = !!r.restricted || !!r.dead;
        return (
          <li key={r.key} className={locked ? 'locked' : undefined}>
            <button type="button" className="hit" disabled={locked} onClick={() => void play(r)} aria-label={`播放${r.title}`}>
              <i>{r.cover ? <Cover cover={r.cover} title={r.title} artist={r.artist} /> : <SourceIcon name={r.source} />}</i>
              <span><b>{album && r.track ? <span className="hit-no num">{r.track}</span> : null}{r.title}</b><small>{meta(r)}</small></span>
            </button>
          </li>
        );
      })}
    </ol>
  );

  const sortSongsChips = (
    <SortChips order={order} choose={chooseOrder} songs={ordered} album={album} noYear={album} random={!album} defaultChip={!album} defaultLabel="热度" label="歌曲" />
  );

  if (album) {
    const count = songs.length;
    // 发行年：平台读专辑时会带上，歌里也各有一份，取对得上的那个。
    const released = yearOf(shelf?.released_ms) ?? songs.find((x) => x.year)?.year;
    return (
      <>
      <div className="library-output"><PlaybackTarget devices={devices} /></div>
      <article className="album">
        <div className="album-side">
          {backBtn}
          {/* 600 而不是 1024：洛雪这类服务器对大的 size 有时直接不给图，歌曲行（160）有封面、
              专辑头图却没有，就是这个原因。 */}
          <Cover className="hero" cover={lead} title={name} artist={by} size={600} eager />
        </div>
        <div className="album-main">
          <h1>{shelf?.name ?? name}</h1>
          <p className="album-by">
            <span className="num">
              {[
                by || shelf?.artist || '没有歌手信息',
                released ? `${released} 年` : undefined,
                speaking ? nameOf(speaking) : '在线源',
                !busy && count ? `${count} 首${exact ? '（专辑完整曲目）' : ''}` : undefined,
              ].filter(Boolean).join('　')}
            </span>
            {playable.length > 0 && <Play what={{ rows: { list: listTitle, songs: playable.map(listed) }, start: 0 }} title={listTitle} devices={devices} label="播放专辑" />}
          </p>

          {error && <Notice tone="error" title={error} />}
          {!busy && !exact && exactErr && <p className="muted">读不到这张专辑的完整曲目：{exactErr}　下面是搜到的歌，数目不一定对。</p>}
          {busy && !count && <div className="boot"><span className="spinner" /></div>}
          {srcChips}

          {count > 0 && (
            <div className="shelf-head sort-head">
              <h2>歌曲</h2>
              {sortSongsChips}
            </div>
          )}
          {count > 0 && songList(ordered)}
          {count > 0 && loadMore}
          {!busy && !count && !error && <p className="muted">在线没有这张专辑的完整曲目。</p>}
        </div>
      </article>
      </>
    );
  }

  return (
    <>
    <div className="library-output"><PlaybackTarget devices={devices} /></div>
    <article className="artist">
      {backBtn}
      <header className="artist-head">
        <Cover className="hero" cover={lead} title={name} artist={by} size={600} eager />
        <div>
          <h1>{name}</h1>
          <p className="album-by">
            <span className="num">
              {[
                speaking ? nameOf(speaking) : sources.length > 1 ? '在线源' : sources.length ? nameOf(sources[0]) : undefined,
                !busy && songs.length ? `${songs.length} 首` : undefined,
                albums.length ? `${albums.length} 张专辑` : undefined,
              ].filter(Boolean).join('　')}
            </span>
            {playable.length > 0 && <Play what={{ rows: { list: listTitle, songs: playable.map(listed) }, start: 0 }} title={listTitle} devices={devices} label="播放全部" />}
          </p>
        </div>
      </header>

      {error && <Notice tone="error" title={error} />}
      {busy && !songs.length && <div className="boot"><span className="spinner" /></div>}

      {srcChips}

      {albums.length > 0 && (
        <Fold id={`online-albums\u0000${albumKey(name, by)}`} title="专辑" count={albums.length}
          aside={<AlbumSortChips order={albumOrder} choose={chooseAlbumOrder} albums={albums} label="专辑" />}>
          <div className="album-grid">
            {albums.map((a) => (
              <a key={`${a.source ?? ''}\u0000${a.id}`} className="tile" href={href({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: a.source || only || undefined, albumId: a.albumId })}
                onClick={(e) => { e.preventDefault(); navigate({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: a.source || only || undefined, albumId: a.albumId }); }}>
                <Cover cover={a.cover} title={a.name} artist={a.artist} size={600} />
                <b>{a.name}</b><small>{[a.artist, `${a.songs || a.tracks} 首`].filter(Boolean).join('　')}</small>
              </a>
            ))}
          </div>
          {moreAlbums}
          {/* 专辑是从搜到的歌里归堆的：再往下翻才有的专辑也在这里 */}
          {loadMore}
        </Fold>
      )}

      {songs.length > 0 && (
        <Fold id={`online-songs\u0000${albumKey(name, by)}`} title="歌曲" count={songs.length} aside={sortSongsChips}>
          {songList(ordered)}
          {loadMore}
        </Fold>
      )}

      {!busy && !songs.length && !error && <p className="muted">在线没有找到这位歌手。</p>}
    </article>
    </>
  );
}
