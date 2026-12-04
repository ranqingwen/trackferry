import { useEffect, useMemo, useState, type CSSProperties } from 'react';
import { api, ApiError, type ChartPlatform, type ChartView, type Device, type ListEntry, type ListInfo, type ListSummary, type OnlineSong, type Track } from '../api';
import { onlineHere } from '../here';
import { Cover } from '../components/Cover';
import { More, useGrow } from '../components/More';
import { Notice } from '../components/Notice';
import { Play } from '../components/Play';
import { length, singer, singers } from '../copy';
import { Singers } from '../components/Singers';
import { href, type Place } from '../nav';
import { songPicture, useBackdrop } from '../stage/Stage';
import { lookFor } from './Search';

type Nav = (p: Place, from?: Element | null) => void;
type Detail = { list: ListInfo; entries: ListEntry[]; tracks: Track[]; summary: ListSummary };
type Show = 'all' | 'library' | 'plays';

const LAST = 'trackferry.charts';

function ago(ms?: number) {
  if (!ms) return '';
  const m = Math.round((Date.now() - ms) / 60000);
  return m < 1 ? '刚刚' : m < 60 ? `${m} 分钟前` : `${Math.round(m / 60)} 小时前`;
}

/** Where to start: the address, else where one was last, else 网易云热歌榜. */
function start(at?: string): [string, string] {
  let [p, k] = (at ?? '').split('/');
  if (!p) try { [p, k] = (localStorage.getItem(LAST) ?? '').split('/'); } catch { /* none kept */ }
  return [p || 'netease', k || ''];
}

const word = (e: ListEntry) => e.state === 'library' ? '曲库有' : e.state === 'online' ? (e.by_name ? '按歌名找' : '在线') : '放不了';
const coverOf = (e: ListEntry) => e.track?.cover ?? e.cover;
const two = (n: number) => String(n).padStart(2, '0');

function onlineOf(e: ListEntry): OnlineSong | null {
  return e.state === 'online' && e.key ? { key: e.key, source: (e.source ?? 'kuwo') as OnlineSong['source'], title: e.title, artist: e.artist, album: e.album, duration_ms: e.duration_ms ?? 0, restricted: false, cover: e.cover } : null;
}

/** The button a song has: play it from the library or online, or go and look for it. */
function Act({ e, id, devices, navigate }: { e: ListEntry; id: string; devices: Device[]; navigate: Nav }) {
  const o = onlineOf(e);
  if (e.track) return <Play what={{ collection: { source: 'playlist', id }, start: e.track.id }} title={e.title} devices={devices} />;
  if (o) return <Play what={{ single: { source: 'online', id: o.key, title: e.title, artist: e.artist }, song: onlineHere(o) }} title={e.title} devices={devices} />;
  return (
    <button type="button" className="play-btn bd-find" aria-label={`去搜${e.title}`} title="去搜一下" onClick={() => { lookFor(`${e.title} ${e.artist}`.trim()); navigate({ page: 'search' }); }}>
      <svg viewBox="0 0 20 20" width="15" height="15" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6" fill="none" stroke="currentColor" strokeWidth="2" /><path d="M13 13l5 5" stroke="currentColor" strokeWidth="2" strokeLinecap="round" /></svg>
    </button>
  );
}

function Who({ e, navigate }: { e: ListEntry; navigate: Nav }) {
  if (!singer(e.artist) || !e.track) return <span className="bd-who">{singers(e.artist).join(' / ') || '没有歌手信息'}</span>;
  return <Singers className="bd-who" name={e.artist} to={(a) => href({ page: 'library', kind: 'artist', id: a })} go={(a) => navigate({ page: 'library', kind: 'artist', id: a })} />;
}

/** A title; one the library has is gone over with the marker. */
const Title = ({ e }: { e: ListEntry }) => <b className="bd-title">{e.state === 'library' ? <mark>{e.title}</mark> : e.title}</b>;

function Row({ e, rank, id, devices, navigate, onLook }: { e: ListEntry; rank: number; id: string; devices: Device[]; navigate: Nav; onLook: () => void }) {
  return (
    <li className={`bd-row is-${e.state} ${rank <= 3 ? `bd-top bd-top${rank}` : ''}`} style={{ '--d': `${Math.min(rank, 14) * 35}ms` } as CSSProperties} onMouseEnter={onLook} onFocus={onLook}>
      <span className="bd-rank num">{two(rank)}</span>
      <Cover cover={coverOf(e)} title={e.title} artist={e.artist} />
      <span className="bd-name"><Title e={e} /><Who e={e} navigate={navigate} /></span>
      <span className={`bd-state bd-st-${e.state}`}>{word(e)}</span>
      <span className="num bd-len">{length(e.track?.duration_ms ?? e.duration_ms)}</span>
      <Act e={e} id={id} devices={devices} navigate={navigate} />
    </li>
  );
}

export function Charts({ at, devices, navigate }: { at?: string; devices: Device[]; navigate: Nav }) {
  const [first] = useState(() => start(at));
  const [ps, setPs] = useState<ChartPlatform[] | null>(null);
  const [plat, setPlat] = useState(first[0]);
  const [key, setKey] = useState(first[1]);
  const [views, setViews] = useState<Record<string, ChartView[]>>({});
  const [d, setD] = useState<Detail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [show, setShow] = useState<Show>('all');
  const [look, setLook] = useState(0); // the row the pointer is on: its cover stands on the left
  const [busy, setBusy] = useState(false);
  const [said, setSaid] = useState<{ text: string; to?: Place } | null>(null);
  const { shown, grow } = useGrow();

  useEffect(() => { api.charts().then((r) => setPs(r.platforms)).catch((e) => setError((e as ApiError).message)); }, []);
  const p = ps?.find((x) => x.key === plat) ?? ps?.[0];
  const charts = p?.charts ?? [];
  const k = charts.some((c) => c.key === key) ? key : charts[0]?.key ?? '';
  const id = p && k ? `chart:${p.key}:${k}` : '';

  // How many of each chart the library has: read once per platform.
  useEffect(() => {
    if (!p || views[p.key]) return;
    api.chartsOf(p.key).then((r) => setViews((v) => ({ ...v, [p.key]: r.charts }))).catch(() => {});
  }, [p?.key]);

  useEffect(() => {
    if (!id) return;
    let live = true;
    setD(null); setError(null); setSaid(null); setShow('all'); setLook(0);
    api.listDetail(id).then((r) => { if (live) setD(r); }).catch((e) => { if (live) setError((e as ApiError).message); });
    const there = `${p!.key}/${k}`;
    history.replaceState(null, '', href({ page: 'charts', id: there }));
    try { localStorage.setItem(LAST, there); } catch { /* not kept */ }
    return () => { live = false; };
  }, [id]);

  const top = d?.entries[0];
  useBackdrop(top ? songPicture({ title: top.title, artist: top.artist, cover: coverOf(top) }) : undefined);

  const rows = useMemo(() => {
    const all = (d?.entries ?? []).map((e, i) => ({ e, rank: i + 1 }));
    if (show === 'library') return all.filter(({ e }) => e.state === 'library');
    if (show === 'plays') return all.filter(({ e }) => e.state !== 'missing');
    return all;
  }, [d, show]);

  const save = async () => {
    if (!p || !k) return;
    setBusy(true); setSaid(null);
    try {
      const r = await api.chartSave(p.key, k);
      setSaid({ text: `存好了：歌单“${r.list.name}”，${r.added} 首`, to: { page: 'library', kind: 'playlist', id: r.list.guid } });
    } catch (e) { setSaid({ text: (e as ApiError).message }); } finally { setBusy(false); }
  };

  const title = charts.find((c) => c.key === k)?.title ?? '';
  const s = d?.summary;
  const counts = views[p?.key ?? ''];
  const f = d?.entries[look];

  return (
    <article className="board">
      <header className="bd-head">
        {ps && (
          <nav className="bd-plats" aria-label="平台">
            {ps.map((x) => <button key={x.key} type="button" aria-pressed={x.key === p?.key} onClick={() => { setPlat(x.key); setKey(''); }}>{x.name}</button>)}
          </nav>
        )}
        {charts.length > 0 && (
          <nav className="bd-charts" aria-label="榜单" style={{ '--w': charts.reduce((n, c) => n + [...c.title].length + 1.2, 0) } as CSSProperties}>
            {charts.map((c) => {
              const v = counts?.find((x) => x.key === c.key);
              const mine = v && !v.error ? v.summary.library : 0;
              return (
                <button key={c.key} type="button" aria-pressed={c.key === k} onClick={() => setKey(c.key)}>
                  {c.title}{mine > 0 && <sup className="num" title={`曲库有 ${mine} 首`}>{mine}</sup>}
                </button>
              );
            })}
          </nav>
        )}
      </header>

      {error && <Notice tone="error" title={error} />}
      {!d && !error && <div className="bd-wait"><span className="spinner" /><small>正在读{p?.name ?? ''}{title}</small></div>}

      {d && s && (
        <div className="bd-sheet">
          <aside className="bd-side">
            {f && (
              <div className="bd-focus">
                <figure key={f.ref + look}>
                  <Cover cover={coverOf(f)} title={f.title} artist={f.artist} size={600} eager />
                  <span className="bd-focus-no num">{look + 1}</span>
                </figure>
                <div className="bd-focus-say">
                  <span className="bd-name"><Title e={f} /><Who e={f} navigate={navigate} /></span>
                  <Act e={f} id={id} devices={devices} navigate={navigate} />
                </div>
              </div>
            )}
            <p className="bd-lede">这 {s.total} 首里，你的曲库有 <mark className="num">{s.library}</mark> 首{s.online > 0 && <>，另有 {s.online} 首在线能放</>}。</p>
            <div className="bd-acts">
              {s.library > 0 && <Play what={{ collection: { source: 'playlist', id }, snapshot: { list: `${p?.name}${title}`, tracks: d.tracks } }} title={`${title}里曲库有的歌`} devices={devices} label={`按名次放曲库里的 ${s.library} 首`} />}
              <button type="button" className="bd-link" disabled={busy} onClick={save}>{busy ? '正在存…' : '存成歌单'}</button>
              {s.library < s.total && <a className="bd-link" href={`/api/lists/${encodeURIComponent(id)}/missing.csv`} download>导出曲库没有的</a>}
            </div>
            <p className="bd-when num">{p?.name} · {ago(d.list.synced_ms)}读的 · 每半小时一读</p>
            {p && !p.plays && <p className="bd-when">QQ 音乐的歌这里放不了：曲库没有的，按歌名到开着的平台上找。</p>}
            {said && <Notice tone="info" title={said.text}>{said.to && <div className="notice-actions"><button className="btn btn-small" onClick={() => navigate(said.to!)}>去看看</button></div>}</Notice>}
          </aside>

          <section className="bd-main">
            <div className="bd-filter">
              {([['all', '全榜'], ['library', '只看曲库有的'], ['plays', '只看能放的']] as [Show, string][]).map(([v, l]) => (
                <button key={v} type="button" aria-pressed={show === v} onClick={() => setShow(v)}>{l}</button>
              ))}
            </div>
            <ol key={id + show} className="bd-list">
              {rows.slice(0, shown).map(({ e, rank }) => <Row key={rank} e={e} rank={rank} id={id} devices={devices} navigate={navigate} onLook={() => setLook(rank - 1)} />)}
            </ol>
            {shown < rows.length && <More onMore={grow} />}
            {!rows.length && <p className="muted bd-none">{show === 'library' ? '这张榜上的歌，曲库里一首都还没有。' : '没有。'}</p>}
          </section>
        </div>
      )}
    </article>
  );
}
