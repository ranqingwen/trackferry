import { useEffect, useMemo, useRef, useState } from 'react';
import { api, ApiError, type Device, type HereListed, type OnlineSaved, type OnlineShelf, type OnlineSong, type OnlineSource } from '../api';
import { Cover } from '../components/Cover';
import { Fold } from '../components/Fold';
import { Notice } from '../components/Notice';
import { Play } from '../components/Play';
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

/** A song a search turned up, or an album read named: one shape for both. */
type Row = { key: string; source: OnlineSource; title: string; artist: string; album?: string; cover?: string; duration_ms: number; restricted?: boolean; dead?: string; note?: string };

const ofSong = (s: OnlineSong): Row => ({ key: s.key, source: s.source, title: s.title, artist: s.artist, album: s.album, cover: s.cover, duration_ms: s.duration_ms, restricted: s.restricted, dead: s.dead, note: s.note });
const ofSaved = (s: OnlineSaved): Row => ({ key: `${s.source}:${s.id}`, source: s.source, title: s.title, artist: s.artist, album: s.album, cover: s.cover, duration_ms: s.duration_ms || s.listed_ms });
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
  /** 专辑的发行年：歌手页的专辑墙是从歌里归堆的，歌上没有年份，另问一次平台的专辑列表补上。 */
  const [years, setYears] = useState<Record<string, number>>({});

  const orderScope = `${place.kind === 'album' ? 'album' : 'artist'}\u0000${name}\u0000${by}\u0000${src}`;
  const [order, setOrder] = useState<SongOrder>(() => (album ? 'track' : readOrder(orderScope)));
  const [albumOrder, setAlbumOrder] = useState<AlbumOrder>(() => readAlbumOrder(orderScope));
  const chooseOrder = (o: SongOrder) => { setOrder(o); writeOrder(orderScope, o); };
  const chooseAlbumOrder = (o: AlbumOrder) => { setAlbumOrder(o); writeAlbumOrder(orderScope, o); };
  const [only, setOnly] = useState(''); // 音源 chips 选中的那一家；空是全部，卡片带进来的源只用来查专辑

  const [target] = useTarget(devices);
  const page = useRef(0);
  const hasMore = useRef(true);
  const turn = useRef(0);

  // The album itself, when the platform has it: the only place with the whole track list.
  useEffect(() => {
    setShelf(null);
    setExactRows(null);
    if (!album) return;
    let on = true;
    void (async () => {
      // The id comes with the card that was tapped; without it, ask who has an album of this name.
      let source = src;
      let id = place.albumId ?? '';
      if (!id) {
        try {
          const found = await api.onlineShelves('album', query);
          const hit = found.items.find((x) => holds(x.name, name) && (!by || !x.artist || holds(x.artist, by)));
          if (hit) { source = hit.source; id = hit.id; }
        } catch { /* no catalogue: the search below still has something to show */ }
      }
      if (!id || !source) return;
      try {
        const r = await api.onlineAlbum(source, id);
        if (!on || !r.songs?.length) return;
        setShelf(r.album);
        setExactRows(r.songs.map(ofSaved));
      } catch { /* not listed whole: fall back to the search */ }
    })();
    return () => { on = false; };
  }, [album, name, by, src, query]); // eslint-disable-line react-hooks/exhaustive-deps

  // 歌手页的专辑墙要按发行年排、要有「发行 ↑↓」按钮，而归堆出来的专辑没有年份。
  // 平台自己的专辑列表带 released_ms，问一次补上，缺的留给「专辑名」排。
  useEffect(() => {
    setYears({});
    if (album) return;
    let on = true;
    void api.onlineShelves('album', name).then((r) => {
      if (!on) return;
      const m: Record<string, number> = {};
      for (const x of r.items) {
        const year = x.released_ms ? new Date(x.released_ms).getFullYear() : 0;
        if (year) m[albumKey(x.name, x.artist ?? '')] = year;
      }
      setYears(m);
    }).catch(() => { /* 平台不给专辑列表：专辑墙退回按名字排 */ });
    return () => { on = false; };
  }, [album, name]);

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
  const sources = useMemo(() => [...new Set(rows.map((r) => r.source))], [rows]);

  /** What this page shows: an album's own list when it has one, else the songs that name it. */
  const songs = useMemo(() => {
    if (exactRows) return exactRows;
    if (!album) return scoped;
    // Only songs that name this album: a search also brings the singer's other albums, and
    // other people's albums of the same name (洛雪 has a DJ version of everything).
    return scoped.filter((r) => r.album && holds(r.album, name) && (!by || !r.artist || holds(r.artist, by)));
  }, [exactRows, album, scoped, name, by]);

  const albums = useMemo(() => {
    const m = new Map<string, { id: string; name: string; artist: string; cover: string; tracks: number; added_ms: number; year?: number }>();
    for (const r of scoped) {
      if (!r.album) continue;
      const k = albumKey(r.album, r.artist);
      const had = m.get(k);
      if (had) { had.tracks++; if (!had.cover && r.cover) had.cover = r.cover; continue; }
      m.set(k, { id: k, name: r.album, artist: r.artist, cover: r.cover ?? '', tracks: 1, added_ms: 0, year: years[k] });
    }
    return sortAlbums([...m.values()], albumOrder);
  }, [scoped, albumOrder, years]);

  const ordered = sortSongs(songs, album && order === 'default' ? 'track' : order, 1);
  const lead = exactRows ? shelf?.cover : albums.find((a) => a.cover)?.cover;
  const playable = ordered.filter((x) => !x.restricted && !x.dead);
  useBackdrop(songPicture({ title: name, artist: album ? by : undefined, cover: lead }));

  const play = async (r: Row) => {
    const at = playable.findIndex((x) => x.key === r.key);
    try {
      await playOn(target, { rows: { list: listTitle, songs: playable.map(listed) }, start: at >= 0 ? at : 0 }, 'now');
    } catch (e) { setError((e as Error).message); }
  };

  const back = () => (history.length > 1 ? history.back() : navigate({ page: 'search' }));

  return (
    <article className="artist">
      <button className="back" onClick={back}><svg viewBox="0 0 18 14" width="18" height="14" aria-hidden="true"><path d="M17 7H2M8 1L2 7l6 6" fill="none" stroke="currentColor" strokeWidth="2" /></svg>搜索</button>
      <header className="artist-head">
        <Cover className="hero" cover={lead} title={name} artist={by} size={600} eager />
        <div>
          <h1>{album ? (shelf?.name ?? name) : name}</h1>
          <p className="album-by">
            <span className="num">
              {[
                album ? by || shelf?.artist : undefined,
                sources.length ? sources.map((s) => (stopLabel as Record<string, string>)[s] ?? s).join(' / ') : undefined,
                !busy && songs.length ? `${songs.length} 首${exactRows ? '（专辑完整曲目）' : ''}` : undefined,
              ].filter(Boolean).join('　')}
            </span>
            {playable.length > 0 && <Play what={{ rows: { list: listTitle, songs: playable.map(listed) }, start: 0 }} title={listTitle} devices={devices} label={album ? '播放专辑' : '播放全部'} />}
          </p>
        </div>
      </header>

      {error && <Notice tone="error" title={error} />}
      {busy && !songs.length && <div className="boot"><span className="spinner" /></div>}

      {!album && sources.length > 1 && (
        <div className="kind-chips" role="group" aria-label="音源">
          <button type="button" aria-pressed={!only} onClick={() => setOnly('')}>全部音源</button>
          {sources.map((s) => <button key={s} type="button" aria-pressed={only === s} onClick={() => setOnly(s)}>{(stopLabel as Record<string, string>)[s] ?? s}</button>)}
        </div>
      )}

      {!album && albums.length > 0 && (
        <Fold id={`online-albums\u0000${albumKey(name, by)}`} title="专辑" count={albums.length}
          aside={<AlbumSortChips order={albumOrder} choose={chooseAlbumOrder} albums={albums} label="专辑" />}>
          <div className="album-grid">
            {albums.map((a) => (
              <a key={a.id} className="tile" href={href({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: only || undefined })}
                onClick={(e) => { e.preventDefault(); navigate({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: only || undefined }); }}>
                <Cover cover={a.cover} title={a.name} artist={a.artist} size={600} />
                <b>{a.name}</b><small>{a.artist}</small>
              </a>
            ))}
          </div>
        </Fold>
      )}

      {songs.length > 0 && (
        <Fold id={`online-songs\u0000${albumKey(name, by)}`} title="歌曲" count={songs.length}
          aside={<SortChips order={order} choose={chooseOrder} songs={ordered} album={album} noYear={album} random={!album} defaultChip={!album} defaultLabel="热度" label="歌曲" />}>
          <ol className="tracks hits">
            {ordered.map((r) => {
              const locked = !!r.restricted || !!r.dead;
              return (
                <li key={r.key} className={locked ? 'locked' : undefined}>
                  <button type="button" className="hit" disabled={locked} onClick={() => void play(r)} aria-label={`播放${r.title}`}>
                    <i>{r.cover ? <Cover cover={r.cover} title={r.title} artist={r.artist} /> : <SourceIcon name={r.source} />}</i>
                    <span>
                      <b>{r.title}</b>
                      <small>{[people(r.artist).join(' / ') || '没有歌手信息', album ? length(r.duration_ms) : r.album, r.dead ? '放不了' : r.restricted ? '要会员' : r.note].filter(Boolean).join('　')}</small>
                    </span>
                  </button>
                </li>
              );
            })}
          </ol>
          {!exactRows && more && (
            <p className="center">
              <button type="button" className="btn" disabled={paging} onClick={() => void fill(page.current + 1)}>
                {paging ? <span className="spinner spinner-tiny" /> : '加载更多'}
              </button>
            </p>
          )}
        </Fold>
      )}

      {!busy && !songs.length && !error && <p className="muted">{album ? '在线没有这张专辑的完整曲目。' : '在线没有找到这位歌手。'}</p>}
    </article>
  );
}
