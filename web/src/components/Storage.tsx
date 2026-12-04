import { useCallback, useEffect, useState, type ReactNode } from 'react';
import { api, ApiError, type SpaceKind, type StorageStatus } from '../api';
import { timeAgo } from '../copy';
import { Pick } from './Pick';
import { DiskIcon, Setting, type Light } from './Setting';

export function size(bytes: number) {
  const mb = bytes / 2 ** 20;
  if (mb < 1) return bytes ? '不到 1 MB' : '0 MB';
  return mb < 1024 ? `${Math.round(mb)} MB` : `${+(mb / 1024).toFixed(1)} GB`;
}

/** The cache's limit that is none. */
export const NO_LIMIT = -1;

const parts: Record<SpaceKind, { name: string; what: string }> = {
  mp3: { name: '转码的 MP3', what: '无损的歌送到只认 MP3 的音箱前转成的 MP3，曲库和线上的都有。同一首下次直接用，不用再转；清掉只是下次要重新转' },
  covers: { name: '线上封面', what: '线上的歌、补全来的专辑封面图片，原图存一份，页面和音箱都从这里取' },
  thumbs: { name: '曲库小封面', what: '曲库页列表用的缩小图，从歌曲文件里的封面做出来；清掉后翻到时再做' },
  db: { name: '数据库', what: '设置、播放记录、曲库目录、收藏和歌单都在这一个文件里。不是缓存，不算进上限，不能清' },
};

const GB = 1024;
const limits = [512, GB, 2 * GB, 4 * GB, 5 * GB, 10 * GB, 20 * GB, 50 * GB];

/**
 * 数据目录里存了哪些东西、各占多少、放在哪块盘：线上听过的歌、转码、封面、缩略图、数据库。
 * 除数据库外都是缓存，共用一个上限：超了先删最久没用的，不分是哪一种。
 * 线上歌能单独挂一块盘，挂没挂上、为什么没用上都在这里说清楚。
 */
export function StorageCard({ onLight }: { onLight: (l: Light) => void }) {
  const [s, setS] = useState<StorageStatus | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [sure, setSure] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => api.storage().then(setS).catch((e) => setError((e as ApiError).message)), []);
  useEffect(() => { load(); }, [load]);
  const songs = s?.songs ?? null;
  const light: Light | null = !s ? null : songs?.fallback ? 'warn' : 'ok';
  useEffect(() => { if (light) onLight(light); }, [light, onLight]);

  const run = async (by: Promise<unknown>) => {
    setBusy(true);
    try {
      await by;
      setSure(null);
      setError(null);
      await load();
    } catch (e) {
      setError((e as ApiError).message);
    } finally {
      setBusy(false);
    }
  };
  const clear = (kind: SpaceKind | 'songs', has: boolean): ReactNode => !has ? null : sure === kind
    ? <span className="kept-sure"><button className="btn btn-small btn-danger" disabled={busy} onClick={() => run(api.clearStorage(kind))}>清空</button><button className="btn btn-small btn-quiet" onClick={() => setSure(null)}>取消</button></span>
    : <button className="btn btn-small btn-quiet" onClick={() => setSure(kind)}>清空</button>;

  if (!s) return <Setting id="storage" icon={<DiskIcon />} title="缓存与空间">{error ? <p className="field-error">{error}</p> : <span className="spinner" />}</Setting>;

  const total = (songs?.bytes ?? 0) + s.parts.reduce((a, p) => a + p.bytes, 0);
  const n = (v: number) => v.toLocaleString('zh-CN');
  const off = !songs || !songs.on;
  const last = songs?.last;
  const limitChoices = [...new Set([...limits, ...(s.limit_mb > 0 ? [s.limit_mb] : [])])].sort((a, b) => a - b);

  return (
    <Setting id="storage" icon={<DiskIcon />} title="缓存与空间" light={light ?? 'off'} state={`共 ${size(total)}`}
      says={songs?.fallback ? '缓存盘挂上了但写不进去，线上的歌暂时存在数据目录' : `缓存用了 ${size(s.used_bytes)}，${s.limit_mb === NO_LIMIT ? '不限' : `上限 ${size(s.limit_mb * 2 ** 20)}`}`}>
      <dl className="kv store-where">
        <div><dt>数据目录</dt><dd><code>{s.data.dir}</code>{s.data.disk_bytes ? <small>这块盘剩 {size(s.data.free_bytes ?? 0)}，共 {size(s.data.disk_bytes)}</small> : null}</dd></div>
        {songs && <div><dt>线上歌放在</dt><dd><code>{songs.folder}</code><small>{songs.mounted ? '挂载的缓存盘' : '数据目录里'}{songs.mounted && songs.disk_bytes ? `，这块盘剩 ${size(songs.free_bytes ?? 0)}，共 ${size(songs.disk_bytes)}` : ''}</small></dd></div>}
        {songs?.fallback && <div><dt>缓存盘</dt><dd className="bad">{songs.fallback}</dd></div>}
        {songs && !songs.mounted && !songs.fallback && <div><dt>缓存盘</dt><dd><small>没有挂载。想把线上歌放到别的盘，给容器多挂一个目录到 <code>/cache</code>，重启后自动用上</small></dd></div>}
      </dl>

      <div className="store-part store-total">
        <div className="store-head"><b>缓存一共</b><span className="num">{size(s.used_bytes)}</span></div>
        {s.limit_mb > 0 && <Meter used={s.used_bytes} limit={s.limit_mb * 2 ** 20} />}
        <p className="store-what">下面除数据库外都是缓存：线上听过的歌、转码的 MP3、线上封面、曲库小封面共用这一个上限。超了先删最久没用的，不分是哪一种；十分钟内刚用过的不删。{s.limit_mb === NO_LIMIT ? '不限大小，线上歌在磁盘只剩 1 GB 时不再存新的。' : ''}</p>
        <div className="store-acts">
          <Pick label="缓存上限" value={s.limit_mb} onPick={(mb) => run(api.setCacheLimit(mb))}
            choices={[...limitChoices, NO_LIMIT].map((m) => ({ value: m, label: m === NO_LIMIT ? '不限' : `最多 ${size(m * 2 ** 20)}` }))} />
        </div>
      </div>

      {songs && (
        <div className="store-part">
          <div className="store-head"><b>线上听过的歌</b><span className="num">{off ? '不存' : `${n(songs.songs)} 首 · ${size(songs.bytes)}`}</span></div>
          <p className="store-what">音箱放线上平台的歌，放满 20 秒后整首存一份；以后同一句话点到同一首，直接从这里放，不再上网取。只存线上平台的 MP3：曲库和 Subsonic 服务器的歌本来就在家里，不存；网页里试听的也不存。关掉后已存的会清掉，每次都从线上取。</p>
          {last && !off && <p className={`store-last ${last.ok ? '' : 'warn'}`}>最近一次（{timeAgo(new Date(last.at_ms).toISOString())}）：{last.ok ? `存下了《${last.title}》` : `《${last.title}》没存，${last.reason}`}</p>}
          {!last && !off && <p className="store-last">这次启动后还没有要存的歌</p>}
          <div className="store-acts">
            <Pick label="线上歌留一份" value={off ? 'off' : 'on'} onPick={(v) => run(api.setCacheSongs(v === 'on'))}
              choices={[{ value: 'on', label: '存' }, { value: 'off', label: '不存' }]} />
            {clear('songs', songs.songs > 0)}
          </div>
          {!off && <p className="hint cache-note">缓存只为自家音箱少走一趟网络，存下的歌请只在家里自己听，不要拷出去传播或用作他途。登录网易云后靠会员放的歌也会留一份，会员到期后这些缓存仍在本地，是否继续保留请自行斟酌。音乐版权归词曲作者、唱片公司和平台所有，请尊重版权、支持正版。</p>}
        </div>
      )}

      {s.parts.map((p) => (
        <div key={p.kind} className="store-part">
          <div className="store-head"><b>{parts[p.kind].name}</b><span className="num">{p.kind === 'db' ? size(p.bytes) : `${n(p.files)} 个 · ${size(p.bytes)}`}</span></div>
          <p className="store-what">{parts[p.kind].what}。在 <code>{p.path}</code></p>
          {p.clearable && p.files > 0 && <div className="store-acts">{clear(p.kind, true)}</div>}
        </div>
      ))}
      {error && <p className="field-error">{error}</p>}
    </Setting>
  );
}

function Meter({ used, limit }: { used: number; limit: number }) {
  const pct = Math.min(100, used / limit * 100);
  return <div className="store-meter" role="meter" aria-valuemin={0} aria-valuemax={limit} aria-valuenow={used} aria-label={`已用 ${size(used)}，上限 ${size(limit)}`}><span><i style={{ width: `${pct}%` }} /></span><small className="num">上限 {size(limit)}</small></div>;
}
