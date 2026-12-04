import { useCallback, useEffect, useState } from 'react';
import { api, ApiError, reportOf, songsIn, type LibrarySources, type LibraryStatus, type MusicFolder } from '../api';
import { SOURCES_CHANGED, sourcesChanged } from './Feiniu';
import { Notice } from './Notice';
import { Pick } from './Pick';
import { Setting, type Light } from './Setting';
import { SourceIcon } from './SourceIcon';
import { clock, day } from '../copy';

/** The mounted music folder: a source of the library, alone or with music servers. */
export function FolderCard({ onLight }: { onLight: (l: Light) => void }) {
  const [lib, setLib] = useState<LibraryStatus | null>(null);
  const [folder, setFolder] = useState<MusicFolder | null>(null);
  const [use, setUse] = useState<LibrarySources | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [flip, setFlip] = useState<boolean | null>(null);

  const load = useCallback(async () => {
    try {
      const l = await api.library();
      setLib({ ...l.library, every_minutes: l.every_minutes });
      setFolder(l.folder ?? null);
      setUse(l.use ?? null);
      setError(null);
    } catch (e) {
      setError((e as ApiError).message);
    }
  }, []);
  const running = lib?.running ?? false;
  useEffect(() => {
    load();
    const t = setInterval(() => { if (!document.hidden) load(); }, running ? 1500 : 20000);
    return () => clearInterval(t);
  }, [load, running]);
  useEffect(() => {
    addEventListener(SOURCES_CHANGED, load);
    return () => removeEventListener(SOURCES_CHANGED, load);
  }, [load]);

  const packaged = use?.folder_why === 'packaged';
  const notDocker = use?.folder_why === 'not_docker';
  const serving = !!use?.folder;
  const missing = !folder || folder.error === 'missing' || use?.folder_why === 'missing';
  const empty = !missing && folder!.readable && folder!.top_level_entries === 0;
  const last = reportOf(lib?.last, 'files');
  const report = running && reportOf(lib?.progress, 'files') || last;
  const many = (use?.order.length ?? 0) > 1;
  const own = many ? songsIn(last) : lib?.tracks ?? 0;
  const problems = (report?.roots ?? []).reduce((a, r) => a + r.unreadable + (r.error ? 1 : 0), 0);
  const light: Light | null = !lib || !use ? null
    : !serving || missing || empty ? 'off'
    : !folder!.readable ? 'bad'
    : problems > 0 || !folder!.read_only ? 'warn' : 'ok';
  useEffect(() => { if (light) onLight(light); }, [light, onLight]);

  if (!lib || !use) return <Setting id="folder" icon={<SourceIcon name="folder" />} title="音乐文件夹">{error ? <Notice tone="error" title={error} /> : <span className="spinner" />}</Setting>;
  const n = (v: number) => v.toLocaleString('zh-CN');
  const scan = async () => {
    setBusy(true);
    try { await api.scanLibrary(); await load(); } catch (e) { setError((e as ApiError).message); } finally { setBusy(false); }
  };
  const forget = async () => {
    if (!confirm(`把曲库里来自文件夹的 ${n(own)} 首歌清掉？文件夹挂回来后重新扫描会再读进来。`)) return;
    setBusy(true);
    try { await api.forgetEmpty(); await load(); } catch (e) { setError((e as ApiError).message); } finally { setBusy(false); }
  };
  const every = async (m: number) => {
    setLib((x) => x && { ...x, every_minutes: m });
    try { await api.setEvery(m); } catch (e) { setError((e as ApiError).message); }
  };
  const toggle = async (next: boolean) => {
    setError(null);
    setFlip(next);
    setBusy(true);
    try {
      await api.setLibrarySource('folder', next);
      await load();
      sourcesChanged();
    } catch (e) {
      setError((e as ApiError).message);
    } finally {
      setFlip(null);
      setBusy(false);
    }
  };
  const on = flip ?? serving;
  // 开不了的三种情况，各说各的原因；开关灰掉，原因就写在标题下面。文件夹可以和服务器一起开。
  const locked = packaged || notDocker || missing;
  const state = packaged ? '应用包里用不了'
    : notDocker ? '仅限 Docker'
    : missing ? '没有挂载'
    : !serving ? '已关'
    : !folder!.readable ? '读不了'
    : empty ? '目录是空的'
    : running ? '正在扫描'
    : `${n(own)} 首`;
  const says = packaged ? '飞牛应用包读不到 NAS 上的文件夹，曲库请用上面的音乐服务器'
    : notDocker ? '音乐文件夹只在 Docker 部署里能用：在 compose.yaml 里挂上音乐目录后打开'
    : missing ? '只有 Docker 部署、在 compose.yaml 里挂上音乐目录后才能打开'
    : !serving ? '打开后扫描挂进来的音乐目录，读标签、封面和歌词'
    : !folder!.readable ? '目录在，但程序没有读取权限'
    : empty ? '已经挂上，放歌进去就会扫到'
    : '读标签、内嵌封面、同目录的 cover.jpg 和 .lrc 歌词';
  const none = use.order.length === 0;

  return (
    <Setting id="folder" icon={<SourceIcon name="folder" />} title="音乐文件夹" light={light ?? 'off'} state={state} says={says}
      toggle={{ on, onToggle: toggle, disabled: locked && !on, busy: busy && flip !== null, label: on ? '关掉音乐文件夹' : '用音乐文件夹当曲库' }}
      actions={serving && !empty && folder?.readable ? <button className="btn" disabled={running || busy} onClick={scan}>{running ? <><span className="spinner spinner-tiny" />正在扫描</> : '立即扫描'}</button> : undefined}
      aside={<>
        {missing && !packaged && !notDocker && (
          <details className="howto howto-fold">
            <summary>怎么挂载音乐目录</summary>
            <p>在 compose.yaml 的 volumes 里加一行（改成你的路径，末尾的 <code>:ro</code> 别删），再执行 <code>docker compose up -d</code>：</p>
            <pre>{'- /vol1/1000/Music:/music:ro'}</pre>
            <p className="hint">有几个文件夹就分别挂到 /music 下的不同名字，比如 /vol2/1000/Live:/music/现场:ro，每个会单独统计。</p>
          </details>
        )}
        {none && <p className="st-note">曲库的来源都关着：曲库现在是空的，点歌只会去线上找。</p>}
        {error && <p className="field-error" role="alert">{error}</p>}
      </>}>
      {serving && empty && own > 0 && lib.empty_since ? (
        <Notice tone="warn" title={`曲库里还留着 ${n(own)} 首文件夹里的歌`}>
          <p>{day(lib.empty_since)} {clock(lib.empty_since).slice(0, 5)} 起这个文件夹就读不到歌了。可能是网络共享掉线，所以先不删；连续 24 小时都是空的才自动清掉。确实不要了可以现在清。</p>
          <div className="notice-actions"><button className="btn btn-small" disabled={busy || running} onClick={forget}>现在清掉</button></div>
        </Notice>
      ) : null}
      {serving && folder && !missing && !empty && (
        <>
          {!folder.readable && <Notice tone="error" title="程序读不了这个文件夹"><p>{folder.error}。确认挂载的目录对容器的运行身份（PUID/PGID）可读。</p></Notice>}
          {folder.readable && !folder.read_only && <Notice tone="warn" title="挂载成了可写"><p>TrackFerry 不会改动你的音乐，但建议在挂载路径末尾加上 :ro。</p></Notice>}
          <dl className="tally">
            <div><dd className="num">{n(running ? (many ? songsIn(report) : lib.seen) : own)}</dd><dt>{running ? '首已读' : '首歌'}</dt></div>
            <div><dd className="num">{n(lib.artists)}</dd><dt>位歌手</dt></div>
            {!running && last?.finished_ms ? <div><dd className="num">{clock(last.finished_ms).slice(0, 5)}</dd><dt>{day(last.finished_ms)}扫描</dt></div> : null}
            {!running && last && last.added > 0 ? <div><dd className="num">{n(last.added)}</dd><dt>首新读到</dt></div> : null}
          </dl>
          {report && report.roots.length > 0 && (
            <ul className="roots">
              {report.roots.map((r) => (
                <li key={r.name}>
                  <b>{r.name || '根目录'}</b>
                  <span className="num">{n(r.tracks)} 首</span>
                  {r.by_name > 0 && <small>{n(r.by_name)} 首没有标签，按文件名认</small>}
                  {r.unreadable > 0 && <small className="warn">{n(r.unreadable)} 个没有读取权限</small>}
                  {r.damaged > 0 && <small className="warn">{n(r.damaged)} 个内容认不出</small>}
                  {r.error && <small className="bad">{r.error}</small>}
                  {r.samples.length > 0 && <details><summary>看看是哪些</summary><ul>{r.samples.map((p) => <li key={p} className="mono">{p}</li>)}</ul></details>}
                </li>
              ))}
            </ul>
          )}
          {last?.error && <p className="field-error">{last.error}</p>}
          <div className="kept"><div><b>自动扫描</b><small>只读新增或改过的文件，没变化时几乎不费资源；有读不了的目录时，那个目录里的歌不会被删</small></div>
            <Pick label="自动扫描" value={lib.every_minutes ?? 360} choices={[15, 30, 60, 180, 360, 720, 1440].map((m) => ({ value: m, label: m < 60 ? `每 ${m} 分钟` : `每 ${m / 60} 小时` })).concat({ value: 0, label: '关' })} onPick={every} /></div>
          <dl className="kv">
            <div><dt>容器里的路径</dt><dd className="mono">{folder.path}</dd></div>
            <div><dt>认得的格式</dt><dd>MP3、FLAC、M4A、AAC、OGG、WAV</dd></div>
            <div><dt>专辑</dt><dd>按专辑名分；同名专辑看专辑艺术家，没写就看是否在同一个文件夹</dd></div>
          </dl>
        </>
      )}
    </Setting>
  );
}
