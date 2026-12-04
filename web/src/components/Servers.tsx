import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import { api, ApiError, type MediaView, type MusicServer, type MusicServers, type NeteaseAccount, type ServerDraft, type ServerReport, type ServerStep } from '../api';
import { clock, timeAgo } from '../copy';
import { ms } from '../route';
import { Setting, type Light } from './Setting';
import { Sheet } from './Sheet';
import { ServerLogo, SourceIcon } from './SourceIcon';
import './servers.css';

/** Servers that speak the Subsonic API, with the port each listens on out of the box. */
const KINDS = [
  { name: 'Navidrome', port: 4533, brand: 'navidrome' },
  { name: 'Gonic', port: 4747, brand: 'gonic' },
  { name: 'Airsonic', port: 4040, brand: 'airsonic' },
  { name: 'Funkwhale', port: 5000, brand: 'funkwhale' },
  { name: 'LMS', port: 5082, brand: '' },
];

const stepName: Record<ServerStep, string> = { address: '地址', connect: '连接', signin: '登录', library: '曲库', search: '搜歌' };
const order: ServerStep[] = ['address', 'connect', 'signin', 'library', 'search'];

/** What to check when a step fails. */
const fix: Partial<Record<ServerStep, string>> = {
  address: '地址要像 http://192.168.1.10:4533，或者服务器的域名。',
  connect: 'TrackFerry 在容器里时，localhost 指的是容器自己：填服务器在局域网里的地址和端口。反向代理加了子路径的，把子路径也写上。',
  signin: '用在服务器网页上登录的用户名和密码。只开了单点登录、没有设本地密码的账号接不进来。',
  search: '服务器连上了，但搜索没有回应：等它扫完曲库再试。',
};

/** The root the server will be asked at, as the server cleans it: shown while it is typed. */
function rootOf(raw: string): string | null {
  let s = raw.trim();
  if (!s) return null;
  if (!s.includes('://')) s = 'http://' + s;
  try {
    const u = new URL(s);
    if ((u.protocol !== 'http:' && u.protocol !== 'https:') || !u.hostname || u.username) return null;
    let p = u.pathname.replace(/\/+$/, '');
    if (/\/rest$/i.test(p)) p = p.slice(0, -5);
    return `${u.protocol}//${u.host}${p}`;
  } catch {
    return null;
  }
}

const kindName = (t?: string) => KINDS.find((k) => k.name.toLowerCase() === t?.toLowerCase())?.name ?? (t ? t[0].toUpperCase() + t.slice(1) : '');

/** Counts up to n once it shows, for the number of songs a server holds. */
export function useCount(n: number) {
  const [v, setV] = useState(0);
  useEffect(() => {
    if (!n || matchMedia('(prefers-reduced-motion: reduce)').matches) { setV(n); return; }
    let raf = 0;
    const start = performance.now();
    const tick = (t: number) => {
      const f = Math.min(1, (t - start) / 900);
      setV(Math.round(n * (1 - (1 - f) ** 3)));
      if (f < 1) raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [n]);
  return v;
}

/** The music servers people added: Navidrome and the like, asked as one of the online platforms. */
export function ServersCard({ onLight }: { onLight: (l: Light) => void }) {
  const [data, setData] = useState<MusicServers | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState<MusicServer | 'new' | null>(null);
  const [dropping, setDropping] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const load = useCallback(() => api.servers().then((d) => { setData(d); setError(null); }).catch((e) => setError((e as ApiError).message)), []);
  // 曲库里连着的服务器：同一台既当曲库又加在这里，就是多问一遍。
  const [libs, setLibs] = useState<{ view: MediaView; on: boolean }[]>([]);
  useEffect(() => {
    api.libraryServers().then((r) => setLibs(r.libraries.filter((v) => v.linked).map((v) => ({ view: v, on: !!r.sources.servers.find((x) => x.kind === v.kind)?.on })))).catch(() => {});
  }, []);
  const twin = (s: MusicServer) => libs.find((l) => rootOf(l.view.url ?? '') === rootOf(s.url) && (l.view.user ?? '') === s.user);
  useEffect(() => {
    load();
    const t = setInterval(() => { if (!document.hidden) load(); }, 20000);
    return () => clearInterval(t);
  }, [load]);

  const servers = data?.servers ?? [];
  const down = (s: MusicServer) => s.health.enabled && ((s.health.open_until_ms ?? 0) > Date.now() || !!s.health.last_error);
  const on = servers.filter((s) => s.health.enabled).length;
  const light: Light = !servers.length ? 'off' : servers.some(down) ? 'warn' : on ? 'ok' : 'off';
  useEffect(() => { if (data) onLight(light); }, [data, light, onLight]);

  const flip = async (s: MusicServer, next: boolean) => {
    setBusy(s.id);
    setData((d) => d && { ...d, servers: d.servers.map((x) => x.id === s.id ? { ...x, health: { ...x.health, enabled: next } } : x) });
    try { await api.setSource(s.source, next); await load(); } catch (e) { setError((e as ApiError).message); await load(); } finally { setBusy(null); }
  };
  const keep = async (s: MusicServer, next: boolean) => {
    setBusy(s.id);
    setData((d) => d && { ...d, servers: d.servers.map((x) => x.id === s.id ? { ...x, keep: next } : x) });
    try { setData(await api.keepServer(s.id, next)); } catch (e) { setError((e as ApiError).message); await load(); } finally { setBusy(null); }
  };
  const drop = async (s: MusicServer) => {
    setBusy(s.id);
    try { setData(await api.deleteServer(s.id)); setDropping(null); } catch (e) { setError((e as ApiError).message); } finally { setBusy(null); }
  };
  const full = !!data && servers.length >= data.max;

  return (
    <Setting id="servers" icon={<ServerLogo brand="subsonic" />} title="Subsonic 服务器" light={light}
      state={servers.length ? (on ? `${on} 台在用` : '都关着') : undefined}
      says={servers.length ? '算作线上音源一起问，排在所有平台前面' : 'Gonic、Airsonic 这类服务器上的歌，不当曲库也能搜、能点、能放'}
      actions={servers.length && !full ? <button className="btn" onClick={() => setEditing('new')}>添加</button> : undefined}>
      {!data ? (error ? <p className="field-error">{error}</p> : <span className="spinner" />) : !servers.length ? (
        <div className="srv-empty">
          <div className="srv-kinds" aria-label="支持的服务器">{KINDS.map((k, i) => <span key={k.name} style={{ animationDelay: `${i * 70}ms` }}>{k.brand && <ServerLogo brand={k.brand} />}{k.name}</span>)}<span className="srv-more" style={{ animationDelay: `${KINDS.length * 70}ms` }}><ServerLogo brand="subsonic" />及其他 Subsonic 服务器</span></div>
          <p>填上地址和账号就能用：TrackFerry 先连上试一遍，能搜到歌才加进来。它和曲库不同，歌不读进曲库，点歌时现搜：曲库里没有的歌，和线上音源一起问，它排在各平台前面（先后在“线上音源”里看）。原文件给浏览器和放得了无损的音箱，其余由服务器转成 MP3。Navidrome、Jellyfin、Emby 想整个当曲库用，在上面的“曲库”里连。</p>
          <div className="card-actions"><button className="btn btn-primary" onClick={() => setEditing('new')}>添加服务器</button></div>
        </div>
      ) : (
        <ul className="srv-list">
          {servers.map((s, i) => {
            const h = s.health, all = h.ok + h.failed;
            const paused = h.enabled && (h.open_until_ms ?? 0) > Date.now();
            let host = s.url;
            try { host = new URL(s.url).host + new URL(s.url).pathname.replace(/\/$/, ''); } catch { /* shown as kept */ }
            return (
              <li key={s.id} className={`srv ${h.enabled ? '' : 'off'} ${dropping === s.id ? 'dropping' : ''}`} style={{ animationDelay: `${i * 60}ms` }}>
                <ServerLogo brand={s.type} />
                <div className="srv-main">
                  <b>{s.name}{s.type && kindName(s.type) !== s.name && <em>{kindName(s.type)}</em>}</b>
                  <small><span className="mono">{host}</span> · {s.user}{s.server_version && ` · ${s.server_version}`}{s.password && ' · 存了密码'}</small>
                  {twin(s) && <small className="srv-twin">和曲库里的 {twin(s)!.view.name} 是同一台、同一个账号{twin(s)!.on ? '：它的歌已经都在曲库里，点歌先问曲库，这里再问一遍找不到别的，可以移除' : '；曲库里它关着，这里照常问'}</small>}
                  <small className={`srv-health ${!h.enabled ? '' : paused || h.last_error ? 'bad' : h.last_at_ms ? 'ok' : ''}`}>
                    <i aria-hidden="true" />
                    {!h.enabled ? '关着，不问它' : paused ? `连续失败，${clock(h.open_until_ms!).slice(0, 5)} 后再试` : h.last_error ? `上次出错：${h.last_error}` : h.last_at_ms ? `${timeAgo(new Date(h.last_at_ms).toISOString())}用过 · ${ms(h.last_ms)}` : `${timeAgo(new Date(s.added_ms).toISOString())}加入，还没搜过`}
                  </small>
                  <label className="srv-keep">
                    <input type="checkbox" checked={s.keep} disabled={busy === s.id} onChange={(e) => keep(s, e.target.checked)} />
                    <span>听过的存到本机<small>{s.keep ? '和平台的歌一样：放满 20 秒存一份 MP3，再放从本机出，服务器关机也能听；算进缓存上限' : '不存：每次从服务器现取，放得了原文件的设备拿原文件'}</small></span>
                  </label>
                </div>
                <span className="srv-rate" title={all ? `成功 ${h.ok} 次，共 ${all} 次` : undefined}>{all > 0 && <><i><i style={{ width: `${h.ok / all * 100}%` }} /></i><small className="num">{Math.round(h.ok / all * 100)}%</small></>}</span>
                <span className="srv-acts">
                  <button className="btn btn-small btn-quiet" onClick={() => setEditing(s)}>编辑</button>
                  <button className="btn btn-small btn-quiet" onClick={() => setDropping(dropping === s.id ? null : s.id)}>移除</button>
                </span>
                <label className="switch"><input type="checkbox" role="switch" checked={h.enabled} disabled={busy === s.id} onChange={(e) => flip(s, e.target.checked)} aria-label={`使用${s.name}`} /><span /></label>
                {dropping === s.id && (
                  <div className="srv-confirm">
                    <p>移除后不再问「{s.name}」，保存的令牌或密码一并删掉。服务器上的歌不受影响；收藏和歌单里它的歌会显示为暂时放不了。</p>
                    <span><button className="btn btn-small btn-danger" disabled={busy === s.id} onClick={() => drop(s)}>移除</button><button className="btn btn-small btn-quiet" onClick={() => setDropping(null)}>取消</button></span>
                  </div>
                )}
              </li>
            );
          })}
        </ul>
      )}
      {data && <p className="hint srv-note">收令牌的服务器只存由密码算出的令牌，不存密码；不收令牌的（标着“存了密码”）只能把密码存下来。两者都在这台 NAS 的私有目录里，只有 TrackFerry 读得到，页面上不再显示。搜歌只发歌名和歌手。歌经 TrackFerry 中转给音箱和浏览器，服务器地址和账号不会交给它们。{full && ` 最多加 ${data.max} 台。`}</p>}
      {error && data && <p className="field-error" role="alert">{error}</p>}
      {editing && <ServerSheet server={editing === 'new' ? null : editing} onClose={() => setEditing(null)} onSaved={(d) => { setData(d); setEditing(null); }} />}
    </Setting>
  );
}

/** 别的协议：NCM-API 说的是网易云那套接口，不是 Subsonic，所以不和服务器混在一栏。
    一栏一张卡，和 Subsonic 服务器平级：一个开关说网易云这一路走不走它，地址填了就留着，
    关了也还在，下次打开还是它。 */
export function OtherAPICard({ onLight }: { onLight?: (l: Light) => void }) {
  const [acc, setAcc] = useState<NeteaseAccount | null>(null);
  const [editing, setEditing] = useState(false);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  useEffect(() => {
    api.netease().then((a) => { setAcc(a); setText(a.api ?? ''); }, () => setAcc({ linked: false, vip: false, expired: false }));
  }, []);
  const saved = acc?.api ?? '';
  const on = !!acc?.api_on && !!saved;
  const light: Light = !saved ? 'off' : on ? 'ok' : 'off';
  useEffect(() => { if (acc) onLight?.(light); }, [acc, light, onLight]);

  const put = async (addr: string, use: boolean) => {
    setBusy(true);
    setMsg(null);
    try {
      const a = await api.neteaseSetApi(addr, use);
      setAcc(a);
      setText(a.api ?? '');
      setEditing(false);
      setMsg({ ok: true, text: !a.api ? '地址已清掉，网易云照旧用自己的接口' : a.api_on ? `现在网易云的搜索和取歌都走 ${a.api}` : '已关掉，网易云照旧用自己的接口；地址留着，随时可以再打开' });
    } catch (e) {
      setMsg({ ok: false, text: (e as ApiError).message });
    } finally {
      setBusy(false);
    }
  };
  const flip = async (next: boolean) => {
    if (!saved) { setEditing(true); setMsg({ ok: false, text: '先填上 NCM-API 的地址，才能打开这个开关' }); return; }
    await put(saved, next);
  };

  if (!acc) return null;
  const addr = saved
    ? <p className="srv-other-now">地址：<span className="mono">{saved}</span>{on ? '，正在用' : '，开关关着，没在用'}</p>
    : <p className="srv-other-now">还没有填地址。填上你本机跑的那个 NCM-API，再打开开关，网易云的搜索和取歌就从它走。</p>;
  return (
    <Setting id="other-api" icon={<SourceIcon name="netease" />} title="其他接口"
      light={light} state={saved ? (on ? '自建接口' : '官方接口') : undefined}
      says="开关只干一件事：网易云这一路走哪儿。开着，搜歌取歌都问你填的 NCM-API；关了，回网易云官方接口，地址留着。"
      aside={addr}
      toggle={{
        on, label: on ? '网易云正在走自建的 NCM-API：关掉就用自己的接口' : '网易云正在用官方接口：打开就走填的 NCM-API',
        onToggle: (next) => void flip(next), busy, expand: !saved || editing || !on, disabled: busy,
      }}>
      <p className="hint">NCM-API 不在 Subsonic 那一栏：它用的是网易云自己那套接口（<span className="mono">/cloudsearch</span>、<span className="mono">/song/url</span>），不是 <span className="mono">/rest/*</span>，所以单独一张卡。开着时，搜歌、取歌、歌单、扫码登录都用你那台的限额；关着时问官方接口（同一个 IP 请求多了会被限流）。关掉不会删地址。</p>
      {saved && !editing && <div className="card-actions"><button className="btn btn-small btn-quiet" onClick={() => { setText(saved); setMsg(null); setEditing(true); }}>修改地址</button></div>}
      {(editing || !saved) && (
        <form className="srv-other-form" onSubmit={(e) => { e.preventDefault(); void put(text.trim(), true); }}>
          <label className="field"><span>NCM-API 地址</span>
            <input value={text} onChange={(e) => setText(e.target.value)} placeholder="http://192.168.1.10:3000" inputMode="url" autoCapitalize="off" spellCheck={false} autoFocus />
            <small>带 http:// 和端口。保存后这个开关会打开，网易云就走它。</small>
          </label>
          <div className="card-actions">
            <button className="btn btn-primary" disabled={busy}>{busy ? '正在保存…' : '保存并打开'}</button>
            <button type="button" className="btn btn-quiet" disabled={busy} onClick={() => { setEditing(false); setText(saved); setMsg(null); }}>{saved ? '取消' : '先不填'}</button>
            {!!saved && <button type="button" className="btn btn-quiet" disabled={busy} onClick={() => void put('', false)}>清掉地址</button>}
          </div>
        </form>
      )}
      {msg && <p className={msg.ok ? 'ok-text' : 'field-error'} role="status">{msg.text}</p>}
    </Setting>
  );
}

type Probe = { state: 'idle' } | { state: 'asking'; at: number } | { state: 'done'; report: ServerReport; shown: number };

/** Adds a server or changes one: tried as it is typed, added only once it answers. */
function ServerSheet({ server, onClose, onSaved }: { server: MusicServer | null; onClose: () => void; onSaved: (d: MusicServers) => void }) {
  const [d, setD] = useState<ServerDraft>({ name: server?.name ?? '', url: server?.url ?? '', user: server?.user ?? '', password: '' });
  const [reveal, setReveal] = useState(false);
  const [probe, setProbe] = useState<Probe>({ state: 'idle' });
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const abort = useRef<AbortController | null>(null);
  const root = rootOf(d.url);
  const ready = !!root && !!d.user.trim() && (!!d.password || !!server);
  // Only a change of where or as whom asks the server again; a new name does not.
  const key = `${root}\n${d.user.trim()}\n${d.password}`;
  const unchanged = !!server && root === server.url && d.user.trim() === server.user && !d.password;

  const run = useCallback(async () => {
    abort.current?.abort();
    const c = new AbortController();
    abort.current = c;
    setError(null);
    setProbe({ state: 'asking', at: performance.now() });
    try {
      const report = await api.tryServer(d, server?.id, c.signal);
      if (!c.signal.aborted) setProbe({ state: 'done', report, shown: 0 });
    } catch (e) {
      if (!c.signal.aborted) { setProbe({ state: 'idle' }); setError((e as ApiError).message); }
    }
  }, [key, server?.id]);

  // Tried by itself once everything is filled in and typing stops.
  useEffect(() => {
    if (!ready || unchanged) { abort.current?.abort(); setProbe({ state: 'idle' }); return; }
    const t = setTimeout(run, 850);
    return () => clearTimeout(t);
  }, [key, ready, unchanged, run]);
  useEffect(() => () => abort.current?.abort(), []);

  // The steps come in one after another, as if walked.
  useEffect(() => {
    if (probe.state !== 'done' || probe.shown >= probe.report.steps.length) return;
    const t = setTimeout(() => setProbe((p) => p.state === 'done' ? { ...p, shown: p.shown + 1 } : p), probe.shown ? 150 : 40);
    return () => clearTimeout(t);
  }, [probe]);

  // While asking, the steps light up in turn so the wait reads as work.
  const [tick, setTick] = useState(0);
  useEffect(() => {
    if (probe.state !== 'asking') return;
    setTick(0);
    const t = setInterval(() => setTick((x) => x + 1), 420);
    return () => clearInterval(t);
  }, [probe.state]);

  const report = probe.state === 'done' ? probe.report : null;
  const settled = probe.state === 'done' && probe.shown >= probe.report.steps.length;
  const failed = report && !report.ok ? report.steps.find((s) => !s.ok) : undefined;

  const save = async (e?: FormEvent) => {
    e?.preventDefault();
    if (!ready || saving) return;
    setSaving(true);
    setError(null);
    try {
      onSaved(await api.saveServer(d, server?.id));
    } catch (err) {
      const x = err as ApiError & { report?: ServerReport };
      setError(x.message);
    } finally {
      setSaving(false);
    }
  };

  const here = typeof location !== 'undefined' ? location.hostname : '';
  const steps = order.map((name, i) => {
    const got = report?.steps.find((s) => s.name === name);
    const shownIdx = report ? report.steps.findIndex((s) => s.name === name) : -1;
    const visible = !!got && probe.state === 'done' && shownIdx < probe.shown;
    const state = visible ? (got!.ok ? 'ok' : 'bad') : probe.state === 'asking' ? (i === Math.min(tick, 4) ? 'busy' : i < tick ? 'busy-done' : 'wait') : 'wait';
    return { name, state, detail: visible ? got!.detail : '', ms: visible ? got!.ms : 0 };
  });
  const canSave = ready && (unchanged || (settled && !!report?.ok));
  const songs = useCount(settled && report?.info?.songs ? report.info.songs : 0);

  return (
    <Sheet title={server ? `编辑「${server.name}」` : '添加音乐服务器'} className="srv-sheet" onClose={() => { if (!saving) onClose(); }}
      footer={<footer className="srv-foot">
        <button type="button" className="btn btn-quiet" disabled={!ready || probe.state === 'asking' || unchanged} onClick={run}>{probe.state === 'asking' ? <><span className="spinner spinner-tiny" />正在试</> : report ? '再试一次' : '试一下'}</button>
        <button type="submit" form="srv-form" className="btn btn-primary" disabled={!canSave || saving}>{saving ? <><span className="spinner spinner-tiny" />正在保存</> : server ? '保存' : '加入音源'}</button>
      </footer>}>
      <form id="srv-form" className="srv-form" onSubmit={save} autoComplete="off">
        <label className="field">
          <span>地址</span>
          <input value={d.url} onChange={(e) => setD({ ...d, url: e.target.value })} placeholder="http://192.168.1.10:4533" inputMode="url" autoCapitalize="off" spellCheck={false} autoFocus={!server} />
          <small className="srv-root">{d.url.trim() ? root ? <>会问 <span className="mono">{root}/rest</span></> : <span className="bad">要以 http:// 或 https:// 开头，后面是地址和端口</span> : '服务器网页的地址，带端口；反向代理有子路径的，子路径也写上'}</small>
        </label>
        {!server && here && (
          <div className="srv-quick" aria-label="服务器也在这台 NAS 上">
            <small>也装在这台 NAS 上？</small>
            {KINDS.slice(0, 3).map((k) => {
              const u = `http://${here}:${k.port}`;
              return <button type="button" key={k.name} aria-pressed={rootOf(d.url) === u} onClick={() => setD({ ...d, url: u })}><ServerLogo brand={k.brand} /><b>{k.name}</b><span className="num">:{k.port}</span></button>;
            })}
          </div>
        )}
        <div className="srv-pair">
          <label className="field"><span>用户名</span><input value={d.user} onChange={(e) => setD({ ...d, user: e.target.value })} autoCapitalize="off" spellCheck={false} autoComplete="off" /></label>
          <label className="field srv-pw"><span>密码</span>
            <span className="srv-pw-in">
              <input type={reveal ? 'text' : 'password'} value={d.password} onChange={(e) => setD({ ...d, password: e.target.value })} placeholder={server ? '不改就留空' : ''} autoComplete="new-password" />
              <button type="button" className="srv-eye" aria-pressed={reveal} aria-label={reveal ? '隐藏密码' : '显示密码'} onClick={() => setReveal(!reveal)}>
                <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden="true"><path d="M2.5 12s3.5-6.5 9.5-6.5S21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z" /><circle cx="12" cy="12" r="2.8" />{reveal && <path d="M4 20 20 4" />}</svg>
              </button>
            </span>
          </label>
        </div>
        <label className="field"><span>名字 <small>可不填</small></span><input value={d.name} maxLength={24} onChange={(e) => setD({ ...d, name: e.target.value })} placeholder={report?.name || server?.name || '比如：书房的 Navidrome'} /></label>

        <section className={`srv-probe ${probe.state} ${unchanged ? 'still' : ''} ${report ? (report.ok ? 'is-ok' : 'is-bad') : ''}`} aria-live="polite">
          {!unchanged && <ol className="srv-steps">
            {steps.map((s) => (
              <li key={s.name} className={s.state}>
                <i aria-hidden="true">{s.state === 'ok' ? <svg viewBox="0 0 16 16"><path d="M3.5 8.5l3 3 6-7" /></svg> : s.state === 'bad' ? <svg viewBox="0 0 16 16"><path d="M4.5 4.5l7 7M11.5 4.5l-7 7" /></svg> : null}</i>
                <b>{stepName[s.name]}</b>
                <span>{s.detail}</span>
                {s.ms > 0 && <small className="num">{ms(s.ms)}</small>}
              </li>
            ))}
          </ol>}
          {probe.state === 'idle' && !unchanged && <p className="srv-wait">{ready ? '停下输入就开始试' : '填好地址、用户名和密码，就自动连上试一遍'}</p>}
          {unchanged && <p className="srv-wait">地址和账号没改，只改名字不用再试</p>}
          {settled && failed && <p className="srv-why">{fix[failed.name] ?? failed.detail}</p>}
          {settled && report?.ok && report.info && <Identity report={report} songs={songs} />}
        </section>
        {error && <p className="field-error" role="alert">{error}</p>}
      </form>
    </Sheet>
  );
}

/** Who answered: what kind of server, how big, and a few of its songs. */
function Identity({ report, songs }: { report: ServerReport; songs: number }) {
  const i = report.info!;
  const kind = kindName(i.type) || 'Subsonic';
  const tags = useMemo(() => [`接口 ${i.api}`, i.open_subsonic && 'OpenSubsonic', i.token ? '令牌登录' : '密码登录'].filter(Boolean) as string[], [i]);
  return (
    <div className="srv-id">
      <div className="srv-id-head">
        <div className="srv-id-who">
          <ServerLogo brand={i.type} />
          <div>
            <small>连上了</small>
            <b>{kind}{i.server_version && <span className="num"> {i.server_version}</span>}</b>
            <span className="srv-tags">{tags.map((t) => <em key={t}>{t}</em>)}</span>
          </div>
        </div>
        {i.songs ? <div className="srv-count"><b className="num">{songs.toLocaleString('zh-CN')}</b><small>{i.scanning ? '首，还在扫描' : '首歌'}</small></div> : null}
      </div>
      {report.samples.length > 0 && (
        <ul className="srv-samples" aria-label="服务器里的几首歌">
          {report.samples.map((s, n) => (
            <li key={n} style={{ animationDelay: `${200 + n * 90}ms` }}>
              <b>{s.title}</b><span>{[s.artist, s.album].filter(Boolean).join(' · ')}</span>{s.note && <small>{s.note}</small>}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
