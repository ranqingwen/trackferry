import { useEffect, useState, type FormEvent } from 'react';
import { api, ApiError, type Hook, type HookEvent, type HookResult } from '../api';
import { day } from '../copy';
import { PushIcon, Setting, type Light } from './Setting';

const words: Record<HookEvent | 'test', string> = {
  'song.played': '放了一首歌',
  'song.missing': '有歌放不了',
  command: '音箱上的一句话',
  'list.synced': '网易云歌单刷新了',
  test: '测试',
};

/** Where what happens is sent: addresses, each with its own secret and the events it wants. */
export function HooksCard({ onLight }: { onLight: (l: Light) => void }) {
  const [hooks, setHooks] = useState<Hook[] | null>(null);
  const [events, setEvents] = useState<HookEvent[]>([]);
  const [results, setResults] = useState<HookResult[]>([]);
  const [header, setHeader] = useState('X-TrackFerry-Signature');
  const [error, setError] = useState<string | null>(null);
  const [adding, setAdding] = useState(false);
  const load = () => api.hooks().then((r) => { setHooks((r.hooks ?? []).map((h) => ({ ...h, events: h.events ?? [] }))); setEvents(r.events ?? []); setResults(r.results ?? []); setHeader(r.header); }).catch((e) => setError((e as ApiError).message));
  useEffect(() => {
    load();
    const t = setInterval(() => { if (!document.hidden) load(); }, 15000);
    return () => clearInterval(t);
  }, []);
  const on = hooks?.filter((h) => h.on).length ?? 0;
  const failing = results.length > 0 && !results[0].ok;
  const light: Light = !on ? 'off' : failing ? 'warn' : 'ok';
  useEffect(() => { onLight(light); }, [light, onLight]);
  return (
    <Setting id="hooks" icon={<PushIcon />} title="事件推送" light={light}
      says="放了什么、什么没找到、音箱上说了什么，发到你给的地址（Home Assistant、n8n、自己的服务都行）"
      state={!hooks ? undefined : !hooks.length ? '没有地址' : on ? `${on} 个地址在推` : '都关着'}>
      {hooks?.map((h) => <HookRow key={h.id} h={h} events={events} header={header} onChange={load} />)}
      {adding ? <HookForm events={events} onDone={() => { setAdding(false); load(); }} onCancel={() => setAdding(false)} />
        : hooks && hooks.length < 10 && <div><button className={`btn ${hooks.length ? '' : 'btn-primary'}`} onClick={() => setAdding(true)}>加一个地址</button></div>}
      {results.length > 0 && (
        <details className="hook-log">
          <summary>最近 {results.length} 次推送</summary>
          <ol>{results.map((r, i) => (
            <li key={i} className={r.ok ? 'ok' : 'bad'}>
              <span className="num">{day(r.at_ms)} {new Date(r.at_ms).toLocaleTimeString('zh-CN', { hour12: false })}</span>
              <b>{words[r.event as HookEvent] ?? r.event}</b>
              <span>{r.ok ? `送到了${r.tries > 1 ? `（第 ${r.tries} 次）` : ''}` : `${r.error ?? '没送到'}${r.tries > 1 ? `，试了 ${r.tries} 次` : ''}`}</span>
            </li>
          ))}</ol>
        </details>
      )}
      <details className="hook-help">
        <summary>收到的是什么、怎么验签</summary>
        <p>每个事件是一个 POST，内容是 JSON：<code>{'{"event": "song.played", "at": "…", "data": {…}}'}</code>。头里的 <code>X-TrackFerry-Event</code> 是事件名，<code>{header}</code> 是 <code>sha256=</code> 加上用这个地址的密钥对整个请求体算的 HMAC-SHA256（十六进制）。</p>
        <p>送不到会在 2 秒、10 秒、30 秒后再试，还不行就丢掉；推送在后台排队，不会拖慢放歌。</p>
      </details>
      {error && <p className="field-error" role="alert">{error}</p>}
    </Setting>
  );
}

function Events({ all, value, onChange }: { all: HookEvent[]; value: HookEvent[]; onChange: (v: HookEvent[]) => void }) {
  return (
    <fieldset className="hook-events">
      <legend>推哪些</legend>
      {all.map((e) => (
        <label key={e}><input type="checkbox" checked={value.includes(e)} onChange={(x) => onChange(x.target.checked ? [...value, e] : value.filter((v) => v !== e))} /><span>{words[e]}<small>{e}</small></span></label>
      ))}
    </fieldset>
  );
}

function HookForm({ events, onDone, onCancel }: { events: HookEvent[]; onDone: () => void; onCancel: () => void }) {
  const [url, setUrl] = useState('');
  const [pick, setPick] = useState<HookEvent[]>(events);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true); setError(null);
    try { await api.saveHook({ url: url.trim(), events: pick, on: true }); onDone(); } catch (x) { setError((x as ApiError).message); } finally { setBusy(false); }
  };
  return (
    <form className="form hook-form" onSubmit={submit}>
      <label className="field"><span>地址</span><input type="url" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://…" autoComplete="off" required /></label>
      <Events all={events} value={pick} onChange={setPick} />
      {error && <p className="field-error" role="alert">{error}</p>}
      <div className="card-actions">
        <button className="btn btn-primary" disabled={busy || !url.trim() || !pick.length}>{busy ? '正在保存…' : '保存'}</button>
        <button type="button" className="btn btn-quiet" onClick={onCancel}>取消</button>
      </div>
    </form>
  );
}

function HookRow({ h, events, header, onChange }: { h: Hook; events: HookEvent[]; header: string; onChange: () => void }) {
  const [busy, setBusy] = useState('');
  const [said, setSaid] = useState<{ ok: boolean; text: string } | null>(null);
  const [show, setShow] = useState(false);
  const [asking, setAsking] = useState<'' | 'secret' | 'delete'>('');
  const work = async (what: string, f: () => Promise<unknown>) => {
    setBusy(what); setSaid(null);
    try { await f(); } catch (e) { setSaid({ ok: false, text: (e as ApiError).message }); } finally { setBusy(''); }
  };
  const save = (x: Partial<Hook>) => work('save', async () => { await api.saveHook({ url: h.url, events: h.events, on: h.on, ...x }, h.id); onChange(); });
  const tryIt = () => work('try', async () => { const r = await api.tryHook(h.id); setSaid({ ok: r.ok, text: r.ok ? `送到了，对方回了 HTTP ${r.status}` : r.error ?? '没送到' }); onChange(); });
  const copy = async () => { try { await navigator.clipboard.writeText(h.secret); setSaid({ ok: true, text: '密钥已复制' }); } catch { setShow(true); } };
  return (
    <div className={`hook ${h.on ? '' : 'is-off'}`}>
      <div className="hook-head">
        <code className="hook-url">{h.url}</code>
        <label className="switch"><input type="checkbox" role="switch" checked={h.on} disabled={!!busy} onChange={(e) => save({ on: e.target.checked })} aria-label={`推送到 ${h.url}`} /><span /></label>
      </div>
      <Events all={events} value={h.events} onChange={(v) => save({ events: v })} />
      <div className="hook-secret">
        <span>密钥</span>
        <code>{show ? h.secret : '•'.repeat(16)}</code>
        <button type="button" className="btn btn-quiet btn-small" onClick={() => setShow((v) => !v)}>{show ? '藏起来' : '显示'}</button>
        <button type="button" className="btn btn-quiet btn-small" onClick={copy}>复制</button>
      </div>
      {asking === 'secret' ? <div className="confirm"><p>换新后旧密钥立即失效，那边验签要换成新的。</p><div className="card-actions"><button className="btn btn-danger" disabled={!!busy} onClick={() => work('secret', async () => { await api.hookSecret(h.id); setAsking(''); onChange(); })}>换新</button><button className="btn btn-quiet" onClick={() => setAsking('')}>取消</button></div></div>
        : asking === 'delete' ? <div className="confirm"><p>删掉这个地址？</p><div className="card-actions"><button className="btn btn-danger" disabled={!!busy} onClick={() => work('delete', async () => { await api.deleteHook(h.id); onChange(); })}>删掉</button><button className="btn btn-quiet" onClick={() => setAsking('')}>取消</button></div></div>
        : <div className="card-actions">
            <button className="btn btn-small" disabled={!!busy} onClick={tryIt}>{busy === 'try' ? '正在发…' : '发一条测试'}</button>
            <button className="btn btn-quiet btn-small" disabled={!!busy} onClick={() => setAsking('secret')}>换新密钥</button>
            <button className="btn btn-quiet btn-small" disabled={!!busy} onClick={() => setAsking('delete')}>删掉</button>
          </div>}
      {said && <p className={said.ok ? 'ok-text' : 'field-error'} role="status">{said.text}</p>}
      <p className="hook-sig">验签：{header} = sha256=HMAC(密钥, 请求体)</p>
    </div>
  );
}
