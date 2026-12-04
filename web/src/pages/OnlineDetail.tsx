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
type Row = { key: string; source: OnlineSource; title: string; artist: string; album?: string; albumId?: string; cover?: string; duration_ms: number; track?: number; year?: number; restricted?: boolean; dead?: string; note?: string };

/** An album on a singer's shelf: the platform's own list when it has one, the songs found when not. */
type Tile = { id: string; name: string; artist: string; cover: string; tracks: number; songs?: number; year?: number; source?: string; albumId?: string };

/** One source's shelf of an artist: the artist entry it gave (its own face) and their albums. */
type Wall = { shelf: OnlineShelf; items: OnlineShelf[]; total: number; songs: number; more: boolean; page: number };

const ofSong = (s: OnlineSong): Row => ({ key: s.key, source: s.source, title: s.title, artist: s.artist, album: s.album, albumId: s.album_id, cover: s.cover, duration_ms: s.duration_ms, restricted: s.restricted, dead: s.dead, note: s.note });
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

/** What an album says about itself when it is read whole: when it came out, how many songs it
    really holds, and its cover. A platform's album list often leaves those out — 洛雪 does —
    while the album's own songs carry them. Read once, kept a while, at most a few at a time. */
type Fact = { year?: number; songs?: number; cover?: string };
const FACT_TTL = 10 * 60_000;
const factCache = new Map<string, { at: number; v: Fact | null }>();
const factAsked = new Set<string>();
const factPending = new Map<string, Promise<Fact | null>>();
/** Keyed by source and the album's name, not its id: that is what a shelf shows us. */
const factKey = (source: string, name: string, artist: string) => `${source}\u0000${albumKey(name, artist)}`;

function readFact(source: string, id: string, key: string): Promise<Fact | null> {
  const running = factPending.get(key);
  if (running) return running;
  const job = (async () => {
    try {
      const r = await api.onlineAlbum(source, id);
      const songs = r.songs ?? [];
      const v: Fact = {
        year: yearOf(r.album?.released_ms) ?? songs.find((s) => (s.year ?? 0) > 0)?.year,
        songs: r.album?.songs || songs.length,
        cover: r.album?.cover || songs.find((s) => s.cover)?.cover,
      };
      factCache.set(key, { at: Date.now(), v });
      return v;
    } catch {
      // 这张专辑读不出来：一会儿之内不再问，但不必一直记着
      factCache.set(key, { at: Date.now() - (FACT_TTL - 60_000), v: null });
      return null;
    } finally { factPending.delete(key); }
  })();
  factPending.set(key, job);
  return job;
}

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
  /** 首屏搜到的那批歌：专辑墙从这里归堆。往后「加载更多」只添歌，墙不再跟着长 —— 点歌的
      加载更多，专辑一张张冒出来，看着像按错了按钮。 */
  const [seed, setSeed] = useState<Row[]>([]);
  /** 平台没给这位歌手的专辑名单时（洛雪对有的歌手只给歌，不给专辑），墙上只剩归堆来的
      那些，「加载更多」也无从翻起：这时退回按名字搜他的专辑，翻一页加一页。 */
  const [extra, setExtra] = useState<OnlineShelf[]>([]);
  const [extraPage, setExtraPage] = useState(0);
  const [extraMore, setExtraMore] = useState(false);
  const [extraTried, setExtraTried] = useState(false);
  const [extraBusy, setExtraBusy] = useState(false);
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
  /** 各家的歌手页：一家里有一份，全部音源时是好几份。 */
  const [walls, setWalls] = useState<Record<string, Wall>>({});
  const [wallBusy, setWallBusy] = useState(false);
  /** 专辑自己说的：发行年、真实曲目数、封面（平台的列表不带时靠它）。 */
  const [facts, setFacts] = useState<Record<string, Fact>>({});

  const orderScope = `${place.kind === 'album' ? 'album' : 'artist'}\u0000${name}\u0000${by}\u0000${src}`;
  const [order, setOrder] = useState<SongOrder>(() => (album ? 'track' : readOrder(orderScope)));
  const [albumOrder, setAlbumOrder] = useState<AlbumOrder>(() => readAlbumOrder(orderScope));
  const chooseOrder = (o: SongOrder) => { setOrder(o); writeOrder(orderScope, o); };
  const chooseAlbumOrder = (o: AlbumOrder) => { setAlbumOrder(o); writeAlbumOrder(orderScope, o); };
  /** 音源 chips 选中的那一家；空是全部。从某一家点进来时就是那一家 —— 选了洛雪，进了
      页面却变成「全部音源」，歌和专辑都换成两家的并集，看着像自己点错了。 */
  const [only, setOnly] = useState<string>(src);
  // 换了一页（换了歌手、换了专辑、换了音源）：跟着这一页的来源重新选，别把上一页的选择带过来。
  const at = `${place.kind}\u0000${name}\u0000${by}\u0000${src}`;
  const wasAt = useRef(at);
  useEffect(() => {
    if (wasAt.current === at) return;
    wasAt.current = at;
    setOnly(src);
  }, [at, src]);

  const [target] = useTarget(devices);

  /** 滚过歌手头以后把它缩成一条小条：不然往下翻几屏，既看不见在看谁，也点不到
      「专辑」「歌曲」那行末尾的「加载更多」。看的是歌手头自己的位置，不是它前面
      的哨兵：缩头只挪它下面的内容，它自己的顶边在吸住后纹丝不动 —— 用哨兵的话，
      翻到页面最底下时高度一缩、滚动被顶回去、哨兵又回到眼前，状态来回翻，整页
      就跟着闪。缩了不吸顶之间留十几像素的滞回，处在界上也不抖。 */
  const [stuck, setStuck] = useState(false);
  const headRef = useRef<HTMLElement>(null);
  useEffect(() => {
    if (album) return;
    let raf = 0;
    const measure = () => {
      raf = 0;
      const el = headRef.current;
      if (!el) return;
      const top = el.getBoundingClientRect().top;
      const bar = matchMedia('(max-width: 760px)').matches ? 66 : 62; // --stick-top
      setStuck((was) => (was ? top < bar + 16 : top < bar + 2));
    };
    const onScroll = () => { if (!raf) raf = requestAnimationFrame(measure); };
    addEventListener('scroll', onScroll, { passive: true });
    measure();
    return () => { removeEventListener('scroll', onScroll); if (raf) cancelAnimationFrame(raf); };
  }, [album, name]);
  const page = useRef(0);
  const hasMore = useRef(true);
  const turn = useRef(0);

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
    try {
      while (page.current < upto && hasMore.current) {
        const r = await api.searchOnline(query, page.current + 1);
        if (turn.current !== mine) return;
        page.current += 1;
        hasMore.current = !!r.more;
        const seen = new Set(rows.map((x) => x.key));
        const add = r.songs.filter((s) => !seen.has(s.key));
        if (!add.length) { hasMore.current = false; break; } // 这一页没有一首是新的：再往下也一样
        setRows((have) => [...have, ...add.map(ofSong)]);
        if (page.current === 1) setSeed(add.map(ofSong)); // 首屏的那批，墙只认它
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
    setSeed([]);
    setExtra([]);
    setExtraPage(0);
    setExtraMore(false);
    setExtraTried(false);
    setBusy(true); setPaging(false); setMore(false); setError(null);
    void fill(FIRST);
    return () => { turn.current += 1; };
  }, [query, src, exactRows]); // eslint-disable-line react-hooks/exhaustive-deps

  /** The sources this page can speak for: all that answered, plus the one the album came from. */
  const sources = useMemo(() => {
    const set = new Set(rows.map((r) => r.source));
    if (exactSrc) set.add(exactSrc as OnlineSource);
    return [...set];
  }, [rows, exactSrc]);

  /** 选中的那一家：这次没答（关了、超时了）就不守着一片空白，退回全部。 */
  const pick = only && (!sources.length || sources.includes(only as OnlineSource)) ? only : '';
  const scoped = useMemo(() => (pick ? rows.filter((r) => r.source === pick) : rows), [rows, pick]);

  /** 要问哪几家的歌手页：选了哪家就问哪家，全部音源时把答了的都问一遍 —— 只问一家时，
      「全部音源」看到的其实只是那一家，另一家的专辑一张也不会出现。 */
  const wants = useMemo(() => (pick ? [pick] : sources), [pick, sources]);
  const wantKey = wants.join('\u0000');

  // 歌手页的专辑墙要的是平台自己的专辑列表：只有它带封面、发行年和真实曲目数。
  // 从搜到的歌里归堆出来的专辑这两样都没有，同一张专辑在两家下还会被当成一张。
  useEffect(() => {
    setWalls({});
    setWallBusy(false);
    const list = wantKey ? wantKey.split('\u0000') : [];
    if (album || !name || !list.length) return;
    let on = true;
    void Promise.all(list.map(async (s) => {
      try {
        // 只问这一家：名字搜索会把「周杰伦」在两家下的条目并成一条，拿到的是先答的那家。
        const found = await api.onlineShelves('artist', name, 1, s);
        if (!on) return;
        const pick = found.items.find((x) => low(x.name) === low(name)) ?? found.items.find((x) => holds(x.name, name));
        if (!pick) return;
        const p = await api.onlineArtistAlbums(pick.source, pick.id, 1);
        if (!on) return;
        setWalls((have) => ({ ...have, [pick.source]: { shelf: pick, items: p.items, total: p.total, songs: p.songs ?? 0, more: p.more, page: 1 } }));
      } catch { /* 平台不给歌手页：这一家的专辑墙退回从歌里归堆 */ }
    }));
    return () => { on = false; };
  }, [album, name, wantKey]);

  const wallItems = useMemo(() => [...Object.values(walls).flatMap((w) => w.items), ...extra], [walls, extra]);

  /** 这位歌手一共有多少张专辑：平台说的数，不是这一页看到的数 —— 每页二十张，先给最早的那些。 */
  const wallCount = useMemo(() => Math.max(0, ...Object.values(walls).map((w) => w.total || 0)), [walls]);

  /** 他有多少首歌，也是平台说的数：这一页只读了前几十首，数它只能数出几十。 */
  const wallSongs = useMemo(() => Math.max(0, ...Object.values(walls).map((w) => w.songs || 0)), [walls]);

  const moreWall = async () => {
    const grown = Object.entries(walls).filter(([, w]) => w.more);
    if (!grown.length || wallBusy) return;
    setWallBusy(true);
    try {
      const pages = await Promise.all(grown.map(async ([s, w]) => {
        const p = await api.onlineArtistAlbums(s, w.shelf.id, w.page + 1).catch(() => null);
        return [s, p] as const;
      }));
      setWalls((have) => {
        const next = { ...have };
        for (const [s, p] of pages) {
          const w = next[s];
          if (!p || !w) continue;
          next[s] = { ...w, items: [...w.items, ...p.items], total: p.total || w.total, songs: p.songs || w.songs, more: p.more, page: w.page + 1 };
        }
        return next;
      });
    } catch { /* keep what is on screen */ } finally { setWallBusy(false); }
  };

  // 换了音源，按名字搜出来的那些也是那一家的：留着就成了两家的混排。
  useEffect(() => {
    setExtra([]);
    setExtraPage(0);
    setExtraMore(false);
    setExtraTried(false);
  }, [pick]);

  /** 平台名单里没有他的专辑时（洛雪对有的歌手只给歌），按名字搜：只留署他名的那些。 */
  const moreAlbums = async () => {
    if (extraBusy) return;
    setExtraBusy(true);
    try {
      const one = pick || (sources.length === 1 ? sources[0] : '');
      const p = await api.onlineShelves('album', name, extraPage + 1, one);
      const keep = p.items.filter((x) => !x.artist || holds(x.artist, name));
      setExtra((have) => [...have, ...keep]);
      setExtraPage(extraPage + 1);
      setExtraMore(keep.length > 0 && p.more);
    } catch { /* 搜不到就停在这儿 */ } finally { setExtraTried(true); setExtraBusy(false); }
  };

  // 平台列表缺的年份和封面，从专辑自己那里问：一次最多问几十张，问过就记着。
  useEffect(() => {
    if (album) return;
    const want = asks
      .filter((x) => !factAsked.has(factKey(x.source, x.name, x.artist)))
      .slice(0, 40);
    if (!want.length) return;
    let on = true;
    let at = 0;
    const worker = async () => {
      while (at < want.length) {
        const x = want[at++];
        const k = factKey(x.source, x.name, x.artist);
        if (factAsked.has(k)) continue;
        factAsked.add(k);
        const v = await readFact(x.source, x.id, k);
        if (on && v) setFacts((f) => ({ ...f, [k]: v }));
      }
    };
    void Promise.all([worker(), worker(), worker()]);
    return () => { on = false; };
  }, [wallItems, album]);

  /** The album's own list, as long as the source chosen is the one it was read from. */
  const exact = !!exactRows && (!pick || pick === exactSrc);

  /** What this page shows: an album's own list when it has one, else the songs that name it. */
  const songs = useMemo(() => {
    if (exact && exactRows) return exactRows;
    if (!album) return scoped;
    // Only songs that name this album: a search also brings the singer's other albums, and
    // other people's albums of the same name (洛雪 has a DJ version of everything).
    return scoped.filter((r) => r.album && holds(r.album, name) && (!by || !r.artist || holds(r.artist, by)));
  }, [exact, exactRows, album, scoped, name, by]);

  /** 从搜到的歌里归堆出来的那一份：封面、曲目数、平台的专辑 id 从这里补。
      只认首屏那批歌：再往后加的只是歌单里的歌，不该顺手把专辑墙也撑大。 */
  const gathered = useMemo(() => {
    const m = new Map<string, { name: string; artist: string; cover: string; tracks: number; albumId?: string; source: string }>();
    for (const r of (pick ? seed.filter((x) => x.source === pick) : seed)) {
      if (!r.album) continue;
      const k = albumKey(r.album, r.artist);
      const had = m.get(k);
      if (had) {
        had.tracks++;
        if (!had.cover && r.cover) had.cover = r.cover;
        had.albumId ||= r.albumId;
        continue;
      }
      m.set(k, { name: r.album, artist: r.artist, cover: r.cover ?? '', tracks: 1, albumId: r.albumId, source: r.source });
    }
    return m;
  }, [seed, pick]);

  /** 需要问专辑自己的那些：没年份的（「发行 ↑↓」要用），或者连封面都没有的。
      洛雪这类服务器的名单**封面是它自己画的占位图**、年份倒是给了，就不能只看它说缺不缺。 */
  const asks = useMemo(() => {
    const out: { source: string; id: string; name: string; artist: string }[] = [];
    const seen = new Set<string>();
    const add = (source: string, id: string | undefined, nm: string, ar: string, cover: string, year?: number) => {
      if (!id || (cover && year)) return;
      const k = factKey(source, nm, ar);
      if (seen.has(k)) return;
      seen.add(k);
      out.push({ source, id, name: nm, artist: ar });
    };
    for (const x of wallItems) {
      const ar = x.artist ?? '';
      const got = gathered.get(albumKey(x.name, ar));
      // 平台的 cover 不算「有封面」：洛雪给的是它自己画的占位图，看着有其实不是那张专辑。
      add(x.source, x.id, x.name, ar, got?.cover || '', yearOf(x.released_ms));
    }
    for (const [key, g] of gathered) {
      if (!g.albumId) continue;
      const [nm, ar] = key.split('\u0000');
      add(g.source, g.albumId, nm, ar, g.cover, undefined);
    }
    return out.slice(0, 60);
  }, [wallItems, gathered]);

  const albums = useMemo<Tile[]>(() => {
    const factOf = (source: string, nm: string, ar: string): Fact | undefined => {
      const k = factKey(source, nm, ar);
      return facts[k] ?? factCache.get(k)?.v ?? undefined;
    };
    const m = new Map<string, Tile>();
    // 平台自己的名单：名字、发行年、真实曲目数由它说；封面它常常不给（洛雪给的是服务器
    // 自己画的占位图），所以从搜到的歌里补 —— 歌的封面就是这张专辑的封面。
    for (const x of wallItems) {
      const ar = x.artist ?? '';
      const k = `${x.source}\u0000${albumKey(x.name, ar)}`;
      const got = gathered.get(albumKey(x.name, ar));
      const f = factOf(x.source, x.name, ar);
      m.set(k, {
        id: k, name: x.name, artist: ar,
        cover: got?.cover || f?.cover || x.cover || '',
        tracks: got?.tracks ?? 0, songs: x.songs || f?.songs,
        year: yearOf(x.released_ms) ?? f?.year,
        source: x.source, albumId: x.id,
      });
    }
    // 搜到了、平台的名单里却没有的专辑（它只给一页，或者名单本来不全）：也列出来。
    // 归堆是搜索覆盖到的，一张都不该少 —— 少了就是现在这种「只有 20 张」。
    for (const [key, g] of gathered) {
      const k = `${g.source}\u0000${key}`;
      if (m.has(k)) continue;
      const f = factOf(g.source, g.name, g.artist);
      m.set(k, { id: k, name: g.name, artist: g.artist, cover: g.cover || f?.cover || '',
        tracks: g.tracks, songs: f?.songs, year: f?.year, source: g.source, albumId: g.albumId });
    }
    return sortAlbums([...m.values()], albumOrder);
  }, [wallItems, facts, gathered, albumOrder]);

  /** 头一行说这位歌手有多少张专辑：平台说了总数，就按总数说，哪怕这一页只摆出二十张。 */
  const albumTotal = Math.max(albums.length, wallCount);

  const ordered = sortSongs(songs, album && order === 'default' ? 'track' : order, 1);
  /** The source this page is speaking for: the one picked, else the one the album came from. */
  const speaking = pick || (album ? exactSrc : '');
  /** 这一页的头像：选中的那家的歌手条目，没有就看哪家给了头像。 */
  const artistShelf = walls[pick]?.shelf ?? walls[src]?.shelf
    ?? Object.values(walls).find((w) => w.shelf.cover)?.shelf ?? Object.values(walls)[0]?.shelf;
  /** 头一行说这位歌手有多少首歌：平台自己说了总数（网易云的 musicSize、洛雪的专辑曲目合计），
      这一页只读了搜到的前几十首，数它只能数出几十。 */
  const songsTotal = Math.max(songs.length, wallSongs, artistShelf?.songs ?? 0);
  const lead = album
    ? (songs.find((x) => x.cover)?.cover ?? shelf?.cover)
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
      <button type="button" aria-pressed={!pick} onClick={() => setOnly('')}>全部音源</button>
      {sources.map((s) => <button key={s} type="button" aria-pressed={pick === s} onClick={() => setOnly(s)}>{nameOf(s)}</button>)}
    </div>
  );

  /** 还有没读的：按钮站在「专辑」「歌曲」那一行的最后，和排序按钮一个样式。挂在列表底下时
      它谁也不挨着，有的歌手把那块地方空着，就以为没有更多了。 */
  const moreChip = (busy: boolean, load: () => void) => (
    <div className="kind-chips more-chips">
      <button type="button" disabled={busy} onClick={load}>
        {busy ? <span className="spinner spinner-tiny" /> : '加载更多'}
      </button>
    </div>
  );

  /** 专辑页的曲目底下那一行（搜到的歌，不是专辑自己的曲目）。 */
  const loadMore = !exact && more ? (
    <p className="center">
      <button type="button" className="btn" disabled={paging} onClick={() => void fill(page.current + 1)}>
        {paging ? <span className="spinner spinner-tiny" /> : '加载更多'}
      </button>
    </p>
  ) : null;

  // 专辑区的「加载更多」：平台给了名单就翻名单，名单本身分页；平台没给（洛雪对有些歌手
  // 只给歌不给专辑）就按名字搜他的专辑 —— 无论如何都得有得翻，不能让人以为到头了。
  const wallMore = Object.values(walls).some((w) => w.more);
  const wallList = Object.values(walls).some((w) => w.items.length > 0);
  const albumMore = wallMore
    ? moreChip(wallBusy, () => void moreWall())
    : !wallList && (!extraTried || extraMore)
      ? moreChip(extraBusy, () => void moreAlbums())
      : null;
  const songMore = !exact && more ? moreChip(paging, () => void fill(page.current + 1)) : null;

  const meta = (r: Row) => [people(r.artist).join(' / ') || '没有歌手信息', album ? length(r.duration_ms) : r.album,
    sources.length > 1 && !pick ? nameOf(r.source) : '', r.dead ? '放不了' : r.restricted ? '要会员' : r.note].filter(Boolean).join('　');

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
    <article className={`artist${stuck ? ' stuck' : ''}`}>
      {backBtn}
      <header className="artist-head" ref={headRef}>
        <Cover className="hero" cover={lead} title={name} artist={by} size={600} eager />
        <div>
          <h1>{name}</h1>
          <p className="album-by">
            <span className="num">
              {[
                speaking ? nameOf(speaking) : sources.length > 1 ? '在线源' : sources.length ? nameOf(sources[0]) : undefined,
                !busy && songsTotal ? `${songsTotal} 首` : undefined,
                albumTotal ? `${albumTotal} 张专辑` : undefined,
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
        <Fold id={`online-albums\u0000${albumKey(name, by)}`} title="专辑" count={albumTotal}
          aside={<><AlbumSortChips order={albumOrder} choose={chooseAlbumOrder} albums={albums} label="专辑" />{albumMore}</>}>
          <div className="album-grid">
            {albums.map((a) => (
              <a key={`${a.source ?? ''}\u0000${a.id}`} className="tile" href={href({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: a.source || pick || undefined, albumId: a.albumId })}
                onClick={(e) => { e.preventDefault(); navigate({ page: 'online', kind: 'album', id: a.name, artist: a.artist, src: a.source || pick || undefined, albumId: a.albumId }); }}>
                <Cover cover={a.cover} title={a.name} artist={a.artist} size={600} />
                <b>{a.name}</b>
                <small>{[
                  a.artist && (!name || !holds(a.artist, name)) ? a.artist : '',
                  a.year ? `${a.year} 年` : '',
                  `${a.songs || a.tracks || 0} 首`,
                  sources.length > 1 && !pick && a.source ? nameOf(a.source) : '',
                ].filter(Boolean).join('　')}</small>
              </a>
            ))}
          </div>
        </Fold>
      )}

      {songs.length > 0 && (
        <Fold id={`online-songs\u0000${albumKey(name, by)}`} title="歌曲" count={songsTotal} aside={<>{sortSongsChips}{songMore}</>}>
          {songList(ordered)}
        </Fold>
      )}

      {!busy && !songs.length && !albums.length && !error && <p className="muted">在线没有找到这位歌手。</p>}
    </article>
    </>
  );
}
