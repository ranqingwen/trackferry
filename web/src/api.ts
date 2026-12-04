// Thin client for the TrackFerry management API. Every mutating request carries the
// CSRF header the server requires for cookie sessions.
import { learnSources } from './route';

/** 赞赏进度：仓库里 funding/progress.json 的内容，和它从哪里读到。 */
export interface Funding { raised: number; backers?: number; updated?: string; note?: string; goals: { at: number; title: string; detail?: string }[];
  from: 'github' | 'mirror' | 'saved' | 'builtin'; fetched_ms?: number; error?: string }
export interface UpdateStatus { enabled: boolean; current: string; latest?: string; newer: boolean; url?: string; notes?: string; published?: string; checked_ms?: number; error?: string;
  proxy?: string; installable?: boolean; packaged?: boolean; early?: boolean; image?: string; failed?: string; install?: { phase: 'download' | 'check' | 'restart'; done?: number; total?: number; error?: string } }

export interface TVDevice { id: string; name: string; paired_at: string }

export interface TVRef { id?: number; online?: string; title?: string; artist?: string }
export interface TVTrack extends HereListed { online?: string }
export interface QueueScope { drift?: boolean; list?: string; playlist_id?: string; session_ms?: number }
export interface TVPlayback extends QueueScope { revision: string; entry: string; current: TVRef; index: number; count: number; position_ms: number; duration_ms: number; phase: 'idle' | 'paused' | 'buffering' | 'playing' | 'ended' | 'error'; seekable: boolean; volume?: number; mode: PlayMode; at_ms: number }
export interface TVOutput extends TVDevice { online: boolean; playback: TVPlayback; /** A DLNA or Chromecast device driven as a TV; absent for a TrackFerry TV. */ kind?: CastKind }
export type CastKind = 'dlna' | 'chromecast';
export interface CastDevice { id: string; name: string; kind: CastKind; model?: string; on: boolean; present: boolean; online: boolean }
export interface CastListing { devices: CastDevice[]; scanning: boolean; last_ms?: number; error?: string }
export interface TVSnapshot { playback: TVPlayback; items: TVTrack[] }
export interface TVCommand extends QueueScope { action: 'load' | 'insert' | 'play' | 'pause' | 'stop' | 'next' | 'previous' | 'seek' | 'jump' | 'mode' | 'remove' | 'volume'; items?: TVRef[]; index?: number; position_ms?: number; mode?: PlayMode; volume?: number; revision?: string; entry?: string; queue_mode?: 'next' | 'last'; source?: string; source_id?: string; name?: string; track_id?: number; ref?: string; only?: string; track_ids?: number[] }
export interface TVResult { id: string; state: 'pending' | 'done' | 'failed' | 'superseded'; message?: string }

export interface HomeStatus { enabled: boolean; has_token: boolean; connected: number }
export interface Playing { single: boolean; pool: 'library' | 'favorites'; hours: number }
export type Hush = 'normal' | 'strong' | 'wait';
/** How speakers are listened to: how often Xiaomi is asked what they heard. */
export interface Listening { listen: boolean; interval_ms: number; idle: boolean; idle_ms: number; quiet_min: number; sleep: boolean; sleep_from: string; sleep_to: string; together: boolean; clock?: NasClock }
/** The NAS's clock, which the sleep window is read by. */
export interface NasClock { zone: string; offset_min: number; now_ms: number }
/** One comment from 网易云. */
export interface SongComment { id: number; user: string; text: string; likes: number; at: number }
/** A page of a song's comments; matched is empty when the song was not found. */
export interface CommentsPage { on: boolean; matched?: 'id' | 'original' | 'cover'; by?: string; song?: string; total: number; items: SongComment[]; more: boolean; next?: number }
export interface CommentsPrefs { on: boolean; covers: boolean }
/** A music server people added, as one of the online platforms. */
export type ServerSource = `subsonic-${string}`;
export type OnlineSource = 'kuwo' | 'kugou' | 'migu' | 'netease' | ServerSource;

/** An album or an artist found online: opened, it is the list "album:netease:ID" / "artist:netease:ID". */
export interface OnlineShelf { kind: 'album' | 'artist'; id: string; source: string; name: string; artist?: string; cover?: string; songs?: number; albums?: number; released_ms?: number }
export type ShelfPage = { items: OnlineShelf[]; total: number; songs?: number; more: boolean; page: number };
export const shelfList = (s: OnlineShelf) => `${s.kind}:${s.source}:${s.id}`;
export interface OnlineSong { key: string; source: OnlineSource; title: string; artist: string; album?: string; album_id?: string; cover?: string; duration_ms: number; restricted: boolean; note?: string; dead?: string }
/** A song an album read named, before it has been asked to play. */
export interface OnlineSaved { source: OnlineSource; id: string; title: string; artist: string; duration_ms: number; listed_ms: number; album?: string; cover?: string; track?: number; year?: number }
/** Covers found online for the library: how far it is. */
export interface FillStatus { on: boolean; running: boolean; left: number; asked: number; found: number; last_ms?: number; missing: number }
export interface OnlineOutcome { source: string; state: string; detail?: string }
export interface Playlist { guid: string; name: string; /** 开着不止一个服务器时，歌单在哪一个上。 */ from?: string }
export interface PlaylistSource { id: string; name: string; can_create?: boolean }
export interface PlaylistListening { ordered: boolean; remember: boolean; by_title: boolean }
export interface PlaylistResume { ref: string; track_id?: number; online?: string; title: string; position_ms: number; index: number }
export interface PlaylistProgress { track_id?: number; online?: string; position_ms: number; finished?: boolean; session_ms: number; sampled_ms: number }
export interface WriteTarget extends PlaylistSource { status: 'changed' | 'unchanged' | 'skipped' | 'failed'; message?: string }
export interface FavoriteState { favorite: boolean; locations?: PlaylistSource[] | null; targets?: WriteTarget[] }
/** 网易云的歌单同步过来的（mirror）和榜单（chart）只能看。 */
export interface ListInfo extends Playlist { coverId?: string; trackCount: number; local?: boolean; kind?: 'mirror' | 'chart'; read_only?: boolean; source?: string; liked?: boolean; synced_ms?: number; sync_error?: string; library?: number }
export type EntryState = 'library' | 'online' | 'missing';
/** A song to keep: one of the library, or an online one by its key. */
export type SongRef = { track_id: number; key?: undefined } | { key: string; track_id?: undefined };
/** Where the favourites and playlists are kept: here, or on the library's server. feiniu: a server is linked. */
export interface ListsHome { home: 'local' | 'server'; feiniu: boolean; playlists: ListInfo[]; error?: string }
export interface ListEntry { ref: string; title: string; artist: string; album?: string; duration_ms?: number; state: EntryState; track?: Track; cover?: string; key?: string; source?: string; by_name?: boolean; why?: string; locations?: PlaylistSource[] }
export interface ListSummary { total: number; library: number; online: number; missing: number; by_name: number }
export interface ChartView extends ListInfo { key: string; title: string; summary: ListSummary; error?: string }
export interface ChartPlatform { key: string; name: string; charts: { platform: string; key: string; title: string }[]; plays: boolean }
export interface NeteaseMineList { id: string; name: string; cover?: string; count: number; liked?: boolean; owner?: string; mine?: boolean; followed?: string }
export type HookEvent = 'song.played' | 'song.started' | 'song.finished' | 'song.failed' | 'song.missing' | 'command' | 'list.synced' | 'list.sync_failed';
export type HookProvider = 'generic' | 'dingtalk' | 'feishu' | 'wecom' | 'slack' | 'discord' | 'telegram';
export interface HookConfig {
  url?: string;
  provider: HookProvider;
  name?: string;
  keyword?: string;
  events: HookEvent[];
  on: boolean;
  signing_secret?: string;
  clear_signing_secret?: boolean;
  bot_token?: string;
  chat_id?: string;
  thread_id?: number;
  templates?: Partial<Record<HookEvent, string>>;
}
export interface Hook extends Omit<HookConfig, 'signing_secret' | 'clear_signing_secret' | 'bot_token'> {
  id: string;
  secret?: string;
  target: string;
  has_signing_secret: boolean;
}
export interface HookResult { at_ms: number; hook: string; url: string; event: string; ok: boolean; status?: number; error?: string; tries: number; cancelled?: boolean; sample?: boolean }
export type HookTemplateFields = Partial<Record<HookEvent, string[]>>;
/** What can be sent to a speaker to play. */
export type Collection = { source: 'favorites'; id?: string } | { source: 'playlist' | 'album'; id: string; /** only the library's songs of the list */ only?: 'library' } | { source: 'artist'; name: string };
export type Single = { source: 'track'; track_id: number } | { source: 'online'; id: string; title?: string; artist?: string };
/** Online songs in the order shown, played from one of them: what a search typed as an artist or an album found. */
export type SongList = { source: 'songs'; list: string; songs: { key?: string; track_id?: number; title: string; artist: string }[]; start: number };
export type Sendable = ((Collection | { source: 'picks'; track_ids: number[] }) & { track_id?: number; ref?: string; position_ms?: number }) | Single | SongList;
export type Press = 'play' | 'pause' | 'stop' | 'next' | 'previous' | 'mode' | 'volume' | 'wake' | 'seek';
export type PlayMode = 'loop' | 'shuffle' | 'one' | 'order';
export interface Controls { state: 'playing' | 'paused' | 'idle'; volume: number | null; mode: PlayMode | ''; queue: { list: string; at: number; total: number; next: string[]; by?: string } | null }

/** A song that comes: where it stands on the list, or which wish it is. */
export interface Coming { wish?: number; at: number; id: number; title: string; artist: string; cover?: string; duration_ms?: number }
export interface Queue { on: boolean; list: string; total: number; aside: boolean; mode: PlayMode | ''; wishes: Coming[]; songs: Coming[]; left: number }
export interface HereListed { id: number; online?: string; ref?: string; source?: string; title: string; artist: string; album?: string; cover?: string; duration_ms: number }

export type Mode = 'off' | 'observe' | 'takeover';

export interface Device {
  device_id: string;
  name: string;
  alias: string;
  model: string;
  hardware: string;
  miot_did: string;
  presence: string;
  mode: Mode;
  first_seen_at: string;
  last_seen_at: string;
  in_account: boolean;
  /** config.yaml permits choosing takeover for this speaker. */
  takeover_allowed: boolean;
  /** Wake can be pressed from here. */
  can_wake: boolean;
  /** Xiao AI can be silenced through Mi Home. */
  can_hush: boolean;
  hush: Hush;
  /** Lossless songs reach it as MP3. */
  mp3: boolean;
  /** ffmpeg is there, so mp3 can be turned on. */
  can_mp3: boolean;
  /** A library server (飞牛音乐, Navidrome, Jellyfin, Emby) is linked: it converts its own songs, ffmpeg or not. */
  server_mp3: boolean;
  /** What this model's firmware does differently. */
  notes: { kind: string; text: string }[];
}

export type SyncOutcome = 'ok' | 'empty' | 'relink_required' | 'error';

export interface SyncInfo {
  at: string;
  outcome: SyncOutcome;
  count: number;
  variant?: string;
  error?: string;
  error_kind?: string;
}

export type QRState = 'pending' | 'confirming' | 'linked' | 'expired' | 'failed';

export interface QRStatus {
  id: string;
  state: QRState;
  expires_at: string;
  error?: string;
  error_kind?: string;
  sync?: SyncInfo;
}

export type PasswordState = 'need_captcha' | 'need_verify' | 'linked';

export interface PasswordStatus {
  id: string;
  state: PasswordState;
  account: string;
  message?: string;
  captcha_rev?: number;
  verify_url?: string;
  verify_type?: 'phone' | 'email';
  expires_at: string;
  sync?: SyncInfo;
}

/** What a finished login (QR or password) reports. */
export interface LinkResult {
  sync?: SyncInfo;
}

export interface Account {
  linked: boolean;
  user_id?: string;
  linked_at?: string;
  token_obtained_at?: string;
  relink_required: boolean;
  last_sync?: SyncInfo;
}

export type NativeNote = '' | 'silent' | 'spoke' | 'playing';

export interface Command {
  id: number;
  device_id: string;
  device_name: string;
  query: string;
  answer: string;
  answer_types: string[];
  upstream_ms: number;
  prev_poll_ms: number;
  seen_ms: number;
  stale: boolean;
  intent_kind: 'song' | 'version' | 'favorite' | 'list' | 'artist' | 'random' | 'control';
  intent_title?: string;
  intent_artist?: string;
  intent_control?: string;
  stage: string;
  native_note: NativeNote;
  /** null until routed (or recorded before routing existed). */
  route: Route | null;
}

/** Online audio: about 128 kbps, or 320 kbps where the platform has it. */
export type Quality = 'standard' | 'high';

export type LayerName = 'library' | 'kuwo' | 'kugou' | 'migu' | 'netease' | 'xiaomi' | ServerSource;
export type LayerState = 'hit' | 'miss' | 'ambiguous' | 'restricted' | 'error' | 'timeout' | 'disabled' | 'open' | 'skipped' | 'asking';

export interface Candidate {
  title: string;
  artist: string;
  detail?: string;
  duration_ms?: number;
  cover?: string;
}

export interface Layer {
  name: LayerName;
  state: LayerState;
  ms: number;
  opinion?: boolean;
  detail?: string;
  candidates: Candidate[];
}

/** What a song really plays as, read from the file or the stream. */
/** from: the original's label when this is a smaller copy made of it for the web player. */
export interface SongTech { format: string; kbps?: number; sample_rate?: number; bits?: number; tier: 'hires' | 'lossless' | 'high' | 'standard' | ''; label: string; known: boolean; from?: string; origin?: 'folder' | 'feiniu' | 'server'; origin_name?: string; brand?: string }
/** One copy of the song: a file of the library or one platform's. */
export interface SongVersion { track_id?: number; online?: string; source: NonNullable<Route['source']>; title: string; artist: string; album?: string; cover?: string; duration_ms: number; tech: SongTech; error?: string }

export interface Route {
  /** Watch-only: nothing was played. */
  preview: boolean;
  decision: 'local' | 'online' | 'native';
  reason?: string;
  source?: 'library' | OnlineSource;
  title?: string;
  artist?: string;
  path?: string;
  track_id?: number;
  /** Key of the online song, to play it again. */
  online?: string;
  cover?: string;
  album?: string;
  duration_ms?: number;
  /** Other singers of the same title in the library. */
  others?: string[];
  list?: string;
  /** What the decision rests on. */
  basis?: { name: string; text: string }[];
  layers: Layer[];
  ms: number;
}

export interface Track {
  id: number;
  path: string;
  root: string;
  size: number;
  title: string;
  artist: string;
  album: string;
  duration_ms: number;
  format: string;
  sample_rate: number;
  bits: number;
  tagged: boolean;
  cover?: string;
  album_id?: string;
  favorite?: boolean;
  added_ms?: number;
  /** Read from the file's tags: release year and number on the album, absent when unknown. */
  year?: number;
  track?: number;
  /** Found by one misheard character, as nothing matched what was typed. */
  near?: boolean;
}

export interface Album { id: string; name: string; artist: string; cover: string; tracks: number; added_ms: number }
export interface Artist { name: string; cover: string; tracks: number }
export interface CatalogPage<T> { items: T[]; page: number; pages: number; total: number }
export interface Shelf { newest: Album[] | null; wall: Album[] | null; artists: Artist[] | null; favorites: Track[] | null; picks: Track[] | null; albums: number }

export interface FeiniuServer { base: string; name: string; version: string; gate: boolean }
export interface FeiniuDiscovery {
  servers: FeiniuServer[];
  relay: boolean;
  reason?: 'unreachable' | 'unexpected' | 'unavailable';
  http_base?: string;
}

export interface Feiniu {
  code: boolean;
  linked: boolean;
  base?: string;
  user?: string;
  server?: string;
  version?: string;
  linked_at?: string;
  expired?: boolean;
  error?: string;
}
/** 曲库的两个来源各自的开关，存在服务器上。 */
export interface LibrarySources {
  /** 开着的服务器里排在最前的那个（飞牛音乐、Navidrome、Jellyfin、Emby 之一），没有就是空。 */
  server?: LibraryKind;
  /** 开着的来源，排在前面的优先：同一首歌几处都有时显示、先放它的那份。'files' 是音乐文件夹。 */
  order: (LibraryKind | 'files')[];
  servers: { kind: LibraryKind; name: string; linked: boolean; on: boolean }[];
  feiniu: boolean; folder: boolean; linked: boolean; folder_allowed: boolean; folder_why?: 'packaged' | 'not_docker' | 'missing';
}
export type LibraryKind = 'feiniu' | 'navidrome' | 'jellyfin' | 'emby';
/** 除飞牛音乐外能当曲库的服务器。 */
export type MediaKind = Exclude<LibraryKind, 'feiniu'>;
export interface MediaView { kind: MediaKind; name: string; linked: boolean; ready: boolean; url?: string; user?: string; key?: boolean; server_name?: string; server_version?: string; linked_ms?: number; error?: string }
export type MediaStep = 'address' | 'connect' | 'signin' | 'library';
export interface MediaReport { ok: boolean; steps: { name: MediaStep; ok: boolean; detail?: string; ms: number }[]; error?: string; server?: MediaView }
export interface FeiniuInfo { feiniu: Feiniu; suggested: string; use?: LibrarySources }
export interface PublicURL { url: string; ok: boolean; from: '' | 'page' | 'config'; config: string }
export interface PublicURLCheck { url: string; ok: boolean; why?: 'unreachable' | 'other' | 'status'; status?: number; detail?: string; ms: number }

export interface RootReport {
  name: string;
  tracks: number;
  by_name: number;
  unreadable: number;
  damaged: number;
  error?: string;
  samples: string[];
}

export interface ScanReport {
  started_ms: number;
  finished_ms?: number;
  error?: string;
  added: number;
  removed: number;
  /** many：开着不止一个来源，各服务器的报告在 parts 里，文件夹的在 roots 里。 */
  source?: LibraryKind | 'files' | 'off' | 'many';
  total?: number;
  skipped?: number;
  skipped_by?: Record<string, number>;
  skipped_some?: Record<string, string[]>;
  roots: RootReport[];
  parts?: ScanReport[];
}

/** 一次同步里某个来源自己的那份报告；没读它就是 null。 */
export function reportOf(r: ScanReport | null | undefined, source: LibraryKind | 'files'): ScanReport | null {
  if (!r) return null;
  if (r.source === source) return r;
  if (source === 'files') return r.source === 'many' ? { ...r, parts: undefined, total: undefined, skipped: undefined, skipped_by: undefined, skipped_some: undefined } : null;
  return r.parts?.find((p) => p.source === source) ?? null;
}

/** 一份报告读进曲库的歌数（合并重复之前）。 */
export const songsIn = (r: ScanReport | null | undefined) => (r?.roots ?? []).reduce((a, x) => a + x.tracks, 0);

/** The mounted music folder, checked at most once a minute. */
export interface MusicFolder {
  path: string;
  readable: boolean;
  read_only: boolean;
  top_level_entries: number;
  note?: string;
  /** "missing": nothing is mounted there. */
  error?: string;
}

export interface LibraryStatus {
  running: boolean;
  seen: number;
  tracks: number;
  artists: number;
  last: ScanReport | null;
  /** Minutes between two syncs; 0 is never. */
  every_minutes?: number;
  progress?: ScanReport;
  /** The folder has read empty since then (ms) while tracks are still indexed. */
  empty_since?: number;
}

/** A song played from a platform. */
export interface Missing { title: string; artist: string; plays: number; last_ms: number; owned: boolean; /** 在哪些网易云歌单里。 */ lists?: string[] }
export interface CacheStatus {
  mounted: boolean; fallback?: string; folder: string; index: string;
  on: boolean; bytes: number; songs: number; free_bytes?: number; disk_bytes?: number;
  last?: { at_ms: number; ok: boolean; title: string; reason?: string };
}
export type SpaceKind = 'mp3' | 'covers' | 'thumbs' | 'db';
export interface StorageStatus {
  data: { dir: string; free_bytes?: number; disk_bytes?: number };
  songs: CacheStatus | null;
  parts: { kind: SpaceKind; path: string; bytes: number; files: number; clearable: boolean }[];
  /** One for every cache, songs included; -1: none. */
  limit_mb: number;
  used_bytes: number;
}

export interface NeteaseAccount { linked: boolean; name?: string; vip: boolean; linked_ms?: number; expired: boolean }
export interface NeteaseQR { state: 'waiting' | 'scanned' | 'expired' | 'done'; account: NeteaseAccount }

export interface SourceHealth {
  source: OnlineSource;
  /** What people named it: a music server they added. */
  label?: string;
  kind?: 'subsonic';
  /** The software of a music server: navidrome, gonic… */
  brand?: string;
  enabled: boolean;
  ok: number;
  failed: number;
  last_ms: number;
  last_at_ms: number;
  last_error?: string;
  open_until_ms?: number;
}

export interface Intent {
  kind: string;
  title?: string;
  artist?: string;
  control?: string;
}

export type WatchState = 'starting' | 'listening' | 'error' | 'paused' | 'unsupported';

export interface WatchStatus {
  device_id: string;
  name: string;
  state: WatchState;
  last_poll_at?: string;
  last_ok_at?: string;
  error?: string;
  recorded: number;
  ignored: number;
  since: string;
  idle?: boolean;
}

export interface ObserverStatus {
  paused?: string;
  interval_ms: number;
  devices: WatchStatus[];
}

export type RunOutcome = 'running' | 'confirmed' | 'fetched' | 'dispatched' | 'failed' | 'cancelled';

export interface RunStep {
  step: string;
  at_ms: number;
  ok: boolean;
  detail?: string;
}

export interface Guide { verbs: string[]; polite: string[]; tails: string[]; not_music: string[]; controls: Record<string, string[]>; yes: Example[]; no: Example[] }
export interface Example { say: string; then: string; kind: string }
export type Reading = Intent & { verb?: string; word?: string; why: 'song' | 'artist' | 'random' | 'control' | 'version' | 'favorite' | 'list' | 'no_verb' | 'not_music' | 'empty' };

export interface TakeoverRun {
  id: number;
  device_id: string;
  device_name: string;
  command_id?: number;
  kind: 'test' | 'command' | 'push';
  song?: { track_id: number; title: string; artist: string; album?: string; cover?: string; duration_ms?: number; list?: string; online?: string; source?: string; mp3?: boolean };
  source: string;
  started_ms: number;
  upstream_ms?: number;
  finished_ms?: number;
  outcome: RunOutcome;
  detail?: string;
  steps: RunStep[];
}

export interface Session {
  setup_required: boolean;
  /** 飞牛应用包的安装。 */
  packaged?: boolean;
  /** 还没设密码时服务端直接给的初始化码；只有飞牛应用包会给，设好就没了。 */
  setup_code?: string;
  authenticated: boolean;
  build: { version: string; commit: string };
}

/** A music server as the settings page sees it: never its password. */
export interface MusicServer {
  id: string;
  source: ServerSource;
  name: string;
  url: string;
  user: string;
  type?: string;
  server_version?: string;
  added_ms: number;
  /** 服务器不收令牌，只能把密码本身存下来。 */
  password?: boolean;
  /** 听过的歌像平台的歌一样存到本机。 */
  keep: boolean;
  keep_mp3: boolean;
  cast_mp3: boolean;
  health: SourceHealth;
}
export interface ServerDraft { name: string; url: string; user: string; password: string }
export type ServerStep = 'address' | 'connect' | 'signin' | 'library' | 'search';
export interface ServerReport {
  ok: boolean;
  base?: string;
  name?: string;
  info?: { type?: string; server_version?: string; api: string; open_subsonic: boolean; songs?: number; scanning?: boolean; token: boolean };
  steps: { name: ServerStep; ok: boolean; detail?: string; ms: number }[];
  samples: { title: string; artist: string; album?: string; note?: string }[];
  error?: string;
}
export interface MusicServers { servers: MusicServer[]; max: number }

export class ApiError extends Error {
  status: number;
  code: string;
  detail?: string;
  constructor(status: number, code: string, message: string, detail?: string) {
    super(message);
    this.status = status;
    this.code = code;
    this.detail = detail;
  }
}

/** Called when any request finds the session gone, so the app can show the login page. */
let onUnauthorized: () => void = () => {};
export function setUnauthorizedHandler(f: () => void) {
  onUnauthorized = f;
}

async function request<T>(method: string, path: string, body?: unknown, signal?: AbortSignal, cache?: RequestCache): Promise<T> {
  const headers: Record<string, string> = { 'X-Requested-With': 'trackferry' };
  const file = body instanceof Blob ? body : undefined;
  if (body !== undefined) headers['Content-Type'] = file ? file.type || 'application/octet-stream' : 'application/json';
  let res: Response;
  try {
    res = await fetch(path, {
      method,
      headers,
      credentials: 'same-origin',
      signal,
      cache,
      body: file ?? (body === undefined ? undefined : JSON.stringify(body)),
    });
  } catch (error) {
    if (signal?.aborted) throw error;
    throw new ApiError(0, 'offline', '连不上 TrackFerry，请确认 NAS 上的服务在运行');
  }
  if (res.status === 204) return undefined as T;
  let data: any = null;
  try {
    data = await res.json();
  } catch {
    /* non-JSON error page */
  }
  if (!res.ok) {
    if (res.status === 401 && !path.startsWith('/api/login') && !path.startsWith('/api/password') && !path.startsWith('/api/xiaomi/password') && !(path === '/api/feiniu' && method === 'POST')) onUnauthorized();
    throw new ApiError(res.status, data?.error ?? 'http_' + res.status, data?.message ?? `请求失败（HTTP ${res.status}）`, data?.detail);
  }
  if (Array.isArray(data?.sources)) learnSources(data.sources);
  if (Array.isArray(data?.servers)) learnSources(data.servers.map((x: { source?: string; name?: string; type?: string }) => ({ source: x.source ?? '', label: x.name, brand: x.type })));
  return data as T;
}

/** Counts changes to which online sources are on: what they found before is not kept past one. */
export const sources = { turn: 0 };

export const api = {
  tech: (ref: { track?: number; online?: string; kbps?: number }, signal?: AbortSignal) => request<SongTech>('GET', `/api/tech?${ref.track ? `track=${ref.track}${ref.kbps ? `&kbps=${ref.kbps}` : ''}` : `online=${encodeURIComponent(ref.online ?? '')}`}`, undefined, signal),
  versions: (title: string, artist: string, fresh = false, signal?: AbortSignal) => request<{ versions: SongVersion[] }>('GET', `/api/versions?${new URLSearchParams({ title, artist, ...(fresh ? { fresh: '1' } : {}) })}`, undefined, signal),
  speakerHandoff: (id: string, signal?: AbortSignal) => request<QueueScope & { run_id: number; items: TVRef[]; tracks: TVTrack[]; index: number; position_ms: number; mode: PlayMode }>('GET', `/api/devices/${encodeURIComponent(id)}/handoff`, undefined, signal),
  speakerReceive: (id: string, items: TVRef[], index: number, position_ms: number, scope: QueueScope & { mode: PlayMode }, signal?: AbortSignal) => request<{ run_id: number; took?: string }>('POST', `/api/devices/${encodeURIComponent(id)}/handoff`, { items, index, position_ms, ...scope }, signal),
  speakerHandoffPause: (id: string, run_id: number, signal?: AbortSignal) => request<void>('POST', `/api/devices/${encodeURIComponent(id)}/handoff/pause`, { run_id }, signal),
  tvOutputs: (signal?: AbortSignal) => request<{ devices: TVOutput[]; now_ms?: number; pairing?: { id: string; name: string } | null }>('GET', '/api/tv/outputs', undefined, signal),
  tvSnapshot: (id: string, signal?: AbortSignal) => request<TVSnapshot>('GET', `/api/tv/outputs/${encodeURIComponent(id)}/snapshot`, undefined, signal),
  tvCommand: (id: string, command: TVCommand, signal?: AbortSignal) => request<TVResult>('POST', `/api/tv/outputs/${encodeURIComponent(id)}/commands`, command, signal),
  tvCommandStatus: (id: string, command: string, signal?: AbortSignal) => request<TVResult>('GET', `/api/tv/outputs/${encodeURIComponent(id)}/commands/${encodeURIComponent(command)}`, undefined, signal),
  tvCancel: (id: string, command: string) => request<void>('DELETE', `/api/tv/outputs/${encodeURIComponent(id)}/commands/${encodeURIComponent(command)}`),
  castList: (signal?: AbortSignal) => request<CastListing>('GET', '/api/cast', undefined, signal),
  castScan: () => request<CastListing>('POST', '/api/cast/scan'),
  castSet: (id: string, on: boolean) => request<CastListing>('PUT', `/api/cast/${encodeURIComponent(id)}`, { on }),
  tvDevices: (signal?: AbortSignal) => request<{ devices: TVDevice[] }>('GET', '/api/tv/devices', undefined, signal),
  pairTV: (code: string) => request<TVDevice>('POST', '/api/tv/devices', { code }),
  renameTV: (id: string, name: string) => request<TVDevice>('PUT', `/api/tv/devices/${encodeURIComponent(id)}`, { name }),
  revokeTV: (id: string) => request<void>('DELETE', `/api/tv/devices/${encodeURIComponent(id)}`),
  update: () => request<UpdateStatus>('GET', '/api/update'),
  funding: () => request<Funding>('GET', '/api/about/funding'),
  checkUpdate: () => request<UpdateStatus>('POST', '/api/update'),
  updateProxy: (proxy: string) => request<UpdateStatus>('PUT', '/api/update/proxy', { proxy }),
  installUpdate: () => request<UpdateStatus>('POST', '/api/update/install'),
  earlyUpdate: (on: boolean) => request<UpdateStatus>('PUT', '/api/update/early', { on }),
  session: () => request<Session>('GET', '/api/session'),
  setup: (setup_code: string, password: string) => request('POST', '/api/setup', { setup_code, password }),
  publicURL: (fresh = false) => request<PublicURL>('GET', '/api/public-url', undefined, undefined, fresh ? 'no-store' : undefined),
  setPublicURL: (url: string) => request<PublicURL>('PUT', '/api/public-url', { url }),
  clearPublicURL: () => request<PublicURL>('PUT', '/api/public-url', { empty: true }),
  checkPublicURL: (url: string) => request<PublicURLCheck>('POST', '/api/public-url/check', { url }),
  login: (password: string, remember: boolean) => request('POST', '/api/login', { password, remember }),
  logout: () => request('POST', '/api/logout'),
  changePassword: (current: string, next: string) => request('POST', '/api/password', { current, new: next }),

  xiaomi: () => request<{ account: Account; qr?: QRStatus }>('GET', '/api/xiaomi'),
  unlink: () => request<{ account: Account }>('DELETE', '/api/xiaomi'),
  startQR: () => request<QRStatus>('POST', '/api/xiaomi/qr'),
  qr: () => request<QRStatus>('GET', '/api/xiaomi/qr'),
  cancelQR: () => request<void>('DELETE', '/api/xiaomi/qr'),
  startPassword: (account: string, password: string) => request<PasswordStatus>('POST', '/api/xiaomi/password', { account, password }),
  passwordStatus: () => request<PasswordStatus>('GET', '/api/xiaomi/password'),
  cancelPassword: () => request<void>('DELETE', '/api/xiaomi/password'),
  submitCaptcha: (code: string) => request<PasswordStatus>('POST', '/api/xiaomi/password/captcha', { code }),
  refreshCaptcha: () => request<PasswordStatus>('POST', '/api/xiaomi/password/captcha/refresh'),
  submitVerify: (code: string) => request<PasswordStatus>('POST', '/api/xiaomi/password/verify', { code }),

  devices: () => request<{ devices: Device[]; takeover_supported: boolean }>('GET', '/api/devices'),
  sync: () => request<{ sync: SyncInfo; devices: Device[]; takeover_supported: boolean }>('POST', '/api/devices/sync'),
  observer: () => request<ObserverStatus>('GET', '/api/observer'),
  commands: (before = 0, limit = 50) => request<{ commands: Command[] }>('GET', `/api/commands?limit=${limit}${before ? `&before=${before}` : ''}`),
  setNativeNote: (id: number, native_note: NativeNote) => request<Command>('PATCH', `/api/commands/${id}`, { native_note }),
  takeoverRuns: (limit = 10) => request<{ runs: TakeoverRun[]; stream_ready: boolean }>('GET', `/api/takeover/runs?limit=${limit}`),
  takeoverTest: (id: string, source: 'tone' | 'library') => request<TakeoverRun>('POST', `/api/devices/${encodeURIComponent(id)}/takeover-test`, { source }),
  library: () => request<{ library: LibraryStatus; every_minutes: number; sources: SourceHealth[]; quality?: Quality; folder?: MusicFolder; use?: LibrarySources; fill?: FillStatus; ffmpeg?: boolean; server_mp3?: boolean; cast_mp3?: boolean }>('GET', '/api/library'),
  setLibrarySource: (which: 'feiniu' | 'folder', on: boolean) => request<{ sources: LibrarySources }>('PUT', '/api/library/sources', { [which]: on }),
  setLibraryOrder: (order: (LibraryKind | 'files')[]) => request<{ sources: LibrarySources }>('PUT', '/api/library/sources', { order }),
  setLibraryServer: (kind: LibraryKind, on: boolean) => request<{ sources: LibrarySources }>('PUT', '/api/library/sources', { server: { kind, on } }),
  libraryServers: () => request<{ libraries: MediaView[]; sources: LibrarySources }>('GET', '/api/library/servers'),
  /** 用户名加密码登录；Jellyfin、Emby 也可以给 key（控制台里建的 API 密钥），不给密码。 */
  linkLibraryServer: (kind: MediaKind, d: { url: string; user: string; password?: string; key?: string }) => request<{ report: MediaReport; libraries?: MediaView[]; sources?: LibrarySources }>('POST', `/api/library/servers/${kind}`, d),
  unlinkLibraryServer: (kind: MediaKind) => request<{ libraries: MediaView[]; sources: LibrarySources }>('DELETE', `/api/library/servers/${kind}`),
  shelf: () => request<Shelf>('GET', '/api/library/shelf'),
  album: (id: string) => request<{ album: Album; tracks: Track[] }>('GET', `/api/library/albums/${encodeURIComponent(id)}`),
  artist: (name: string) => request<{ artist?: Artist; tracks: Track[] | null }>('GET', `/api/library/artist?name=${encodeURIComponent(name)}`),
  artists: (page: number, sort: 'name' | 'tracks' | 'added', signal: AbortSignal) =>
    request<CatalogPage<Artist>>('GET', `/api/library/artists?page=${page}&sort=${sort}`, undefined, signal),
  albums: (page: number, sort: 'name' | 'tracks' | 'added', signal: AbortSignal) =>
    request<CatalogPage<Album>>('GET', `/api/library/albums?page=${page}&sort=${sort}`, undefined, signal),
  lyrics: (id: number) => request<{ track: Track; lyrics: string; offset_ms?: number; from?: string }>('GET', `/api/library/tracks/${id}/lyrics`),
  comments: (q: { title: string; artist: string; online?: string; tab?: 'hot' | 'new'; offset?: number }, signal?: AbortSignal) => {
    const u = new URLSearchParams({ title: q.title, artist: q.artist, tab: q.tab ?? 'hot', offset: String(q.offset ?? 0) });
    if (q.online) u.set('online', q.online);
    return request<CommentsPage>('GET', `/api/comments?${u}`, undefined, signal);
  },
  commentsSettings: () => request<CommentsPrefs>('GET', '/api/comments/settings'),
  setCommentsSettings: (p: Partial<CommentsPrefs>) => request<CommentsPrefs>('PUT', '/api/comments/settings', p),
  onlineLyrics: (key: string) => request<{ lyrics: string; offset_ms?: number; from?: string }>('GET', `/api/online/lyrics?key=${encodeURIComponent(key)}`),
  setFill: (on: boolean) => request<{ fill: FillStatus }>('PUT', '/api/library/fill', { on }),
  setLyricsOffset: (id: number, offset_ms: number) => request<unknown>('PUT', `/api/library/tracks/${id}/lyrics`, { offset_ms }),
  isFavorite: (id: number) => request<FavoriteState>('GET', `/api/library/tracks/${id}/favorite`),
  favorite: (id: number, on: boolean, targets?: string[]) => request<FavoriteState>('PUT', `/api/library/tracks/${id}/favorite`, { on, targets }),
  feiniu: () => request<FeiniuInfo>('GET', '/api/feiniu'),
  linkFeiniu: (base: string, user: string, password: string, code: string) => request<FeiniuInfo>('POST', '/api/feiniu', { base, user, password, code }),
  discoverFeiniu: (signal?: AbortSignal) => request<FeiniuDiscovery>('GET', '/api/feiniu/discover', undefined, signal),
  unlinkFeiniu: () => request<FeiniuInfo>('DELETE', '/api/feiniu'),
  searchLibrary: (q: string) => request<{ tracks: Track[] | null; artists?: Artist[] | null; albums?: Album[] | null }>('GET', `/api/library/search?q=${encodeURIComponent(q)}`),
  missing: () => request<{ songs: Missing[] }>('GET', '/api/library/missing'),
  dismissMissing: (title: string, artist: string, back = false) => request<{ songs: Missing[] }>('POST', '/api/library/missing/dismiss', { title, artist, back }),
  addToPlaylist: (guid: string, song: SongRef) => request<{ changed: boolean }>('POST', `/api/library/playlists/${encodeURIComponent(guid)}/tracks`, song),
  isOnlineFavorite: (key: string) => request<FavoriteState>('GET', `/api/library/online/favorite?key=${encodeURIComponent(key)}`),
  favoriteOnline: (key: string, on: boolean, targets?: string[]) => request<FavoriteState>('PUT', '/api/library/online/favorite', { key, on, targets }),
  listsHome: () => request<ListsHome>('GET', '/api/lists'),
  setListsHome: (home: ListsHome['home']) => request<{ home: ListsHome['home'] }>('PUT', '/api/lists/home', { home }),
  copyLists: () => request<{ favorites: number; lists: number; songs: number }>('POST', '/api/lists/copy-feiniu'),
  createList: (name: string, source = 'local') => request<ListInfo>('POST', '/api/lists', { name, source }),
  addToPlaylists: (ids: string[], song: SongRef) => request<{ targets: WriteTarget[] }>('POST', '/api/lists/playlist-writes', { ids, song }),
  renameList: (id: string, name: string) => request<{ name: string }>('PATCH', `/api/lists/${encodeURIComponent(id)}`, { name }),
  removeFromList: (id: string, ref: string) => request<{ changed: boolean }>('DELETE', `/api/lists/${encodeURIComponent(id)}/items`, { ref }),
  cache: () => request<CacheStatus>('GET', '/api/cache'),
  setCacheLimit: (limit_mb: number) => request<CacheStatus>('PUT', '/api/cache', { limit_mb }),
  setCacheSongs: (on: boolean) => request<CacheStatus>('PUT', '/api/cache', { on }),
  clearCache: () => request<CacheStatus>('DELETE', '/api/cache'),
  storage: () => request<StorageStatus>('GET', '/api/storage'),
  clearStorage: (kind: SpaceKind | 'songs') => request<StorageStatus>('DELETE', `/api/storage/${kind}`),
  setEvery: (minutes: number) => request<unknown>('PUT', '/api/library/every', { minutes }),
  scanLibrary: () => request<{ started: boolean }>('POST', '/api/library/scan'),
  forgetEmpty: () => request<{ started: boolean }>('POST', '/api/library/forget-empty'),
  guide: () => request<Guide>('GET', '/api/intent'),
  explain: (text: string) => request<Reading>('POST', '/api/intent', { text }),
  tryRoute: (text: string) => request<{ intent: Intent; route: Route }>('POST', '/api/route/try', { text }),
  servers: () => request<MusicServers>('GET', '/api/sources/subsonic'),
  tryServer: (d: ServerDraft, id?: string, signal?: AbortSignal) => request<ServerReport>('POST', '/api/sources/subsonic/try', { ...d, id: id || undefined }, signal),
  saveServer: (d: ServerDraft, id?: string) => request<MusicServers & { server: MusicServer; report: ServerReport }>(id ? 'PUT' : 'POST', id ? `/api/sources/subsonic/${encodeURIComponent(id)}` : '/api/sources/subsonic', d),
  keepServer: (id: string, prefs: { keep?: boolean; mp3?: boolean; cast_mp3?: boolean }) => request<MusicServers>('PUT', `/api/sources/subsonic/${encodeURIComponent(id)}/keep`, prefs),
  deleteServer: (id: string) => request<MusicServers>('DELETE', `/api/sources/subsonic/${encodeURIComponent(id)}`),
  netease: () => request<NeteaseAccount>('GET', '/api/sources/netease/account'),
  neteaseLogout: () => request<NeteaseAccount>('DELETE', '/api/sources/netease/account'),
  neteaseSignIn: (cookie: string) => request<NeteaseAccount>('POST', '/api/sources/netease/account', { cookie }),
  neteaseStart: () => request<{ url: string }>('POST', '/api/sources/netease/qr'),
  neteaseQR: () => request<NeteaseQR>('GET', '/api/sources/netease/qr'),
  neteaseCancel: () => request<void>('DELETE', '/api/sources/netease/qr'),
  /** 自建 NCM-API：地址一直在，开关只管网易云的歌走不走它。 */
  neteaseAPI: () => request<{ api: string; on: boolean }>('GET', '/api/sources/netease/api'),
  setNeteaseAPI: (d: { api?: string; on?: boolean }) => request<{ api: string; on: boolean }>('PUT', '/api/sources/netease/api', d),
  setQuality: (quality: Quality) => request<{ quality: Quality }>('PUT', '/api/sources/quality', { quality }),
  setCastMP3: (mp3: boolean) => request<{ cast_mp3: boolean }>('PUT', '/api/library/cast', { mp3 }),
  setSource: (name: string, enabled: boolean) => { sources.turn++; return request<{ sources: SourceHealth[] }>('PATCH', `/api/sources/${name}`, { enabled }).finally(() => { sources.turn++; }); },
  press: (id: string, action: Press, with_: { volume?: number; mode?: PlayMode; position?: number; run_id?: number } = {}, signal?: AbortSignal) => request<void>('POST', `/api/devices/${encodeURIComponent(id)}/control`, { action, ...with_ }, signal),
  controls: (id: string) => request<Controls>('GET', `/api/devices/${encodeURIComponent(id)}/control`),
  queue: (id: string, from = 0) => request<Queue>('GET', `/api/devices/${encodeURIComponent(id)}/queue?from=${from}`).then((q) => {
    if (!Array.isArray(q?.songs) || !Array.isArray(q.wishes)) throw new ApiError(502, 'bad_answer', '读不到播放列表，TrackFerry 可能要更新');
    return q;
  }),
  queuePlay: (id: string, s: Coming) => request<void>('POST', `/api/devices/${encodeURIComponent(id)}/queue`, { action: 'play', wish: s.wish, at: s.at, id: s.id }),
  queueRemove: (id: string, s: Coming | null) => request<void>('POST', `/api/devices/${encodeURIComponent(id)}/queue`, s ? { action: 'remove', wish: s.wish, at: s.at, id: s.id } : { action: 'remove', now: true }),
  hereList: (what: { source: string; id?: string; name?: string }) => request<{ list: string; songs: HereListed[]; playlist_id?: string; listening?: PlaylistListening }>('GET', `/api/here?${new URLSearchParams(Object.entries(what).filter(([, v]) => v) as [string, string][])}`),
  home: () => request<HomeStatus>('GET', '/api/home'),
  setHome: (enabled: boolean) => request<HomeStatus>('PUT', '/api/home', { enabled }),
  homeToken: () => request<{ token: string }>('POST', '/api/home/token'),
  setHush: (id: string, hush: Hush) => request<Device>('PATCH', `/api/devices/${encodeURIComponent(id)}`, { hush }),
  setMP3: (id: string, mp3: boolean) => request<Device>('PATCH', `/api/devices/${encodeURIComponent(id)}`, { mp3 }),
  play: (id: string, what: Sendable, signal?: AbortSignal) => request<TakeoverRun & { took?: string }>('POST', `/api/devices/${encodeURIComponent(id)}/play`, what, signal),
  queueSong: (id: string, what: Single, where: 'next' | 'last', signal?: AbortSignal) => request<{ queued?: boolean }>('POST', `/api/devices/${encodeURIComponent(id)}/play`, { ...what, [where]: true }, signal),
  playing: () => request<Playing>('GET', '/api/playing'),
  setPlaying: (p: Partial<Playing>) => request<Playing>('PUT', '/api/playing', p),
  listening: () => request<Listening>('GET', '/api/listening'),
  setListening: (p: Partial<Omit<Listening, 'clock'>>) => request<Listening>('PUT', '/api/listening', p),
  me: () => request<{ name: string }>('GET', '/api/me'),
  rename: (name: string) => request<{ name: string }>('PUT', '/api/me', { name }),
  favorites: (from = 0, source = '', limit = 0) => request<{ tracks: Track[] | null; entries?: ListEntry[]; total: number; sources?: PlaylistSource[]; unavailable?: PlaylistSource[] | null }>('GET', `/api/library/favorites?from=${from}&source=${encodeURIComponent(source)}${limit ? `&limit=${limit}` : ''}`),
  playlists: (source?: string) => request<{ playlists: ListInfo[]; sources?: PlaylistSource[]; unavailable?: PlaylistSource[] | null; linked?: boolean; home?: ListsHome['home']; writable?: boolean }>('GET', `/api/library/playlists${source ? `?source=${encodeURIComponent(source)}` : ''}`),
  playlist: (guid: string) => request<{ name: string; coverId?: string; local: boolean; from?: string; tracks: Track[]; entries: ListEntry[]; total: number; random_excluded: boolean; listening: PlaylistListening; resume?: PlaylistResume | null }>('GET', `/api/library/playlists/${encodeURIComponent(guid)}`),
  setPlaylistListening: (id: string, rules: PlaylistListening) => request<PlaylistListening>('PUT', `/api/lists/${encodeURIComponent(id)}/listening`, rules),
  setRandomExcluded: (id: string, exclude: boolean) => request<{ random_excluded: boolean }>('PUT', `/api/lists/${encodeURIComponent(id)}/random-exclusion`, { exclude }),
  listCovers: () => request<{ ids: string[] }>('GET', '/api/lists/covers'),
  listCover: (id: string, file?: File) => request<void>(file ? 'PUT' : 'DELETE', `/api/lists/${encodeURIComponent(id)}/cover`, file),
  listDetail: (id: string) => request<{ list: ListInfo; entries: ListEntry[]; tracks: Track[]; summary: ListSummary; random_excluded: boolean }>('GET', `/api/lists/${encodeURIComponent(id)}`),
  deleteList: (id: string) => request<void>('DELETE', `/api/lists/${encodeURIComponent(id)}`),
  importList: (name: string, items: { title: string; artist: string }[]) => request<{ list: ListInfo; added: number; cut: number; summary: ListSummary }>('POST', '/api/lists/import', { name, items }),
  neteaseLists: () => request<{ lists: ListInfo[]; linked: boolean }>('GET', '/api/lists/netease'),
  neteaseMine: () => request<{ lists: NeteaseMineList[] }>('GET', '/api/lists/netease/mine'),
  neteaseFollow: (what: { link: string } | { liked: true }) => request<ListInfo>('POST', '/api/lists/netease', what),
  listSync: (id: string) => request<ListInfo>('POST', `/api/lists/${encodeURIComponent(id)}/sync`),
  charts: () => request<{ platforms: ChartPlatform[] }>('GET', '/api/charts'),
  chartsOf: (platform: string) => request<{ charts: ChartView[] }>('GET', `/api/charts/${encodeURIComponent(platform)}`),
  chartSave: (platform: string, key: string, name = '') => request<{ list: ListInfo; added: number }>('POST', `/api/charts/${encodeURIComponent(platform)}/${encodeURIComponent(key)}/save`, { name }),
  hooks: () => request<{ hooks: Hook[]; events: HookEvent[]; results: HookResult[]; last: Record<string, HookResult>; header: string; fields: HookTemplateFields; json_fields: HookTemplateFields; json_template_bytes: number }>('GET', '/api/hooks'),
  saveHook: (h: HookConfig, id?: string) => request<Hook>(id ? 'PUT' : 'POST', id ? `/api/hooks/${encodeURIComponent(id)}` : '/api/hooks', h),
  hookPreview: (event: HookEvent, template: string, keyword: string, json: boolean, signal?: AbortSignal) =>
    request<{ text: string }>('POST', '/api/hooks/preview', { event, template, keyword, json }, signal),
  deleteHook: (id: string) => request<void>('DELETE', `/api/hooks/${encodeURIComponent(id)}`),
  hookSecret: (id: string) => request<Hook>('POST', `/api/hooks/${encodeURIComponent(id)}/secret`),
  tryHook: (id: string, event?: HookEvent) =>
    request<HookResult>('POST', `/api/hooks/${encodeURIComponent(id)}/try${event ? `?event=${encodeURIComponent(event)}` : ''}`),
  searchOnline: (q: string, page = 1) => request<{ songs: OnlineSong[]; sources: OnlineOutcome[]; page?: number; more?: boolean }>('GET', `/api/library/online?q=${encodeURIComponent(q)}&page=${page}`),
  onlineShelves: (kind: 'album' | 'artist', q: string, page = 1, source = '') => request<ShelfPage>('GET', `/api/library/online/${kind}s?q=${encodeURIComponent(q)}&page=${page}${source ? `&source=${encodeURIComponent(source)}` : ''}`),
  /** One album as the platform itself lists it: the whole track list, in its own order. */
  onlineAlbum: (source: string, id: string) => request<{ album: OnlineShelf; songs: OnlineSaved[] }>('GET', `/api/library/online/album?source=${encodeURIComponent(source)}&id=${encodeURIComponent(id)}`),
  onlineArtistAlbums: (source: string, id: string, page = 1) => request<ShelfPage>('GET', `/api/library/online/artists/${encodeURIComponent(source)}/${encodeURIComponent(id)}/albums?page=${page}`),
  setMode: (id: string, mode: Mode) => request<Device>('PATCH', `/api/devices/${encodeURIComponent(id)}`, { mode }),
};

export function captchaURL(rev: number) {
  return `/api/xiaomi/password/captcha.png?rev=${rev}`;
}

export function qrImageURL(id: string, backup = false) {
  return `/api/xiaomi/qr.png?id=${encodeURIComponent(id)}${backup ? '&backup=1' : ''}`;
}
