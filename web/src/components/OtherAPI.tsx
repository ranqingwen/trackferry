import { useEffect, useState } from 'react';
import { api, ApiError } from '../api';
import { LinkIcon, Setting } from './Setting';

/** NCM-API：不是 Subsonic，也不是网易云官方接口，是有人自己架的那套
    （NeteaseCloudMusicApi）。协议不同，所以单开一张卡；开关只管「网易云的歌走不走它」，
    关掉时地址留着，下次不用重填。 */
export function OtherAPICard() {
  const [api_, setApi] = useState('');
  const [on, setOn] = useState(false);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  const load = async () => {
    try {
      const r = await api.neteaseAPI();
      setApi(r.api); setOn(r.on); setText(r.api);
    } catch (e) { setError((e as ApiError).message); }
  };
  useEffect(() => { void load(); }, []);

  const save = async (d: { api?: string; on?: boolean }) => {
    setBusy(true); setError(null); setSaved(false);
    try {
      const r = await api.setNeteaseAPI(d);
      setApi(r.api); setOn(r.on); setText(r.api); setSaved(true);
    } catch (e) { setError((e as ApiError).message); } finally { setBusy(false); }
  };

  const flip = (next: boolean) => void save({ on: next });
  // 关掉时地址照旧显示：它是「填过什么」，不是「现在用不用」。
  const address = api_ || '还没填地址';

  return (
    <Setting id="other-api" icon={<LinkIcon />} title="其他接口" light={on ? 'ok' : 'off'}
      state={api_ ? (on ? '在用' : '关着') : undefined}
      toggle={api_ ? { on, onToggle: flip, busy, label: on ? '让网易云改走官方接口' : '让网易云的歌走这个地址' } : undefined}
      says="自己架的 NCM-API（NeteaseCloudMusicApi）：协议和 Subsonic 不一样，所以单独一张卡"
      aside={<p className="srv-aside">{on ? '网易云的搜索、取歌、专辑、歌单同步、扫码登录都走' : '网易云的歌走官方接口；这里填的地址留着'}：<code className="srv-addr">{address}</code></p>}>
      <form className="other-api" onSubmit={(e) => { e.preventDefault(); void save({ api: text }); }}>
        <label className="field">
          <span>接口地址</span>
          <input type="url" value={text} onChange={(e) => setText(e.target.value)} placeholder="http://192.168.1.10:3000" spellCheck={false} autoComplete="off" />
        </label>
        <p className="srv-aside">填 http:// 或 https:// 开头的地址。填好之后开关默认打开；关掉只是不再走它，地址不会丢。</p>
        {error && <p className="field-error" role="alert">{error}</p>}
        {saved && !error && <p className="srv-aside">已保存。</p>}
        <div className="card-actions">
          <button className="btn btn-primary" disabled={busy || text.trim() === api_}>{busy ? '正在保存…' : '保存地址'}</button>
          {api_ && <button type="button" className="btn" disabled={busy} onClick={() => { setText(''); void save({ api: '' }); }}>清空</button>}
        </div>
      </form>
    </Setting>
  );
}
