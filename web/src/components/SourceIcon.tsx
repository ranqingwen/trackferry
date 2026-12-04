import { useId } from 'react';
import type { LayerName } from '../api';
import feiniu from '../assets/sources/feiniu.jpg';
import kuwo from '../assets/sources/kuwo.jpg';
import kugou from '../assets/sources/kugou.jpg';
import migu from '../assets/sources/migu.jpg';
import netease from '../assets/sources/netease.jpg';
import xiaoai from '../assets/sources/xiaoai.jpg';
import navidrome from '../assets/servers/navidrome.svg';
import gonic from '../assets/servers/gonic.svg';
import airsonic from '../assets/servers/airsonic.svg';
import funkwhale from '../assets/servers/funkwhale.svg';
import subsonic from '../assets/servers/subsonic.png';
import jellyfin from '../assets/servers/jellyfin.svg';
import emby from '../assets/servers/emby.svg';
import { brandOf } from '../route';

const src: Record<Exclude<LayerName, 'library'> | 'feiniu', string> = { feiniu, kuwo, kugou, migu, netease, xiaomi: xiaoai };

// The library may be 飞牛音乐 or a music folder, so it has a mark of its own; 飞牛's logo is only for 飞牛 itself.
// Drawn like the brand icons beside it: a full colour tile with a solid white glyph.
const own = {
  library: { from: '#6fc3d6', to: '#2c6a86', glyph: <><rect x="6.6" y="6.4" width="2.6" height="11.2" rx=".7" /><rect x="10.3" y="6.4" width="2.6" height="11.2" rx=".7" /><path d="m14.1 7.6 2.3-.6a.6.6 0 0 1 .73.43l2.4 9.2a.6.6 0 0 1-.43.73l-2.3.6a.6.6 0 0 1-.73-.43l-2.4-9.2a.6.6 0 0 1 .43-.73z" /></> },
  // A music server people added: a rack of two with a wave across, in the green of a server that answers.
  server: { from: '#8fdcc0', to: '#2b7a66', glyph: <><rect x="5.5" y="6" width="13" height="5" rx="1.4" /><rect x="5.5" y="13" width="13" height="5" rx="1.4" /><g fill="#2b7a66"><circle cx="8.2" cy="8.5" r=".95" /><circle cx="8.2" cy="15.5" r=".95" /><path d="M11 8.9c.8-.9 1.6-.9 2.4 0s1.6.9 2.4 0v-.8c-.8.9-1.6.9-2.4 0s-1.6-.9-2.4 0zM11 15.9c.8-.9 1.6-.9 2.4 0s1.6.9 2.4 0v-.8c-.8.9-1.6.9-2.4 0s-1.6-.9-2.4 0z" /></g></> },
  folder: { from: '#f7cf72', to: '#e08a3c', glyph: <path fillRule="evenodd" d="M5 8.2A1.7 1.7 0 0 1 6.7 6.5h3.1c.45 0 .88.18 1.2.5l1 1h5.3A1.7 1.7 0 0 1 19 9.7v6.6a1.7 1.7 0 0 1-1.7 1.7H6.7A1.7 1.7 0 0 1 5 16.3zm8.4 2.3v3.05a1.55 1.55 0 1 0 1.1 1.48V12.1l1.5.45v-1.1z" /> },
};

/** Logos of the server software TrackFerry knows, by the name the server gives itself. Any other
 * Subsonic server shows Subsonic's. The marks belong to their projects; shown only to say which. */
const brandLogo: Record<string, string> = { navidrome, gonic, airsonic, 'airsonic-advanced': airsonic, funkwhale, subsonic, jellyfin, emby };
export const logoOf = (brand?: string) => brandLogo[brand?.toLowerCase() ?? ''] ?? subsonic;

/** A music server's mark: its software's logo on a light tile, like an app icon. */
export function ServerLogo({ brand }: { brand?: string }) {
  return <span className="src-icon src-brand" aria-hidden="true"><img src={logoOf(brand)} alt="" draggable={false} /></span>;
}

export function SourceIcon({ name, brand }: { name: LayerName | 'feiniu' | 'folder' | 'server'; brand?: string }) {
  const id = 'src' + useId().replace(/[^\w-]/g, '');
  if (name === 'server' || name.startsWith('subsonic-')) return <ServerLogo brand={brand ?? brandOf(name)} />;
  const mine = name === 'library' || name === 'folder' ? name : null;
  if (mine) {
    const { from, to, glyph } = own[mine];
    return <svg className="src-icon src-own" viewBox="0 0 24 24" aria-hidden="true">
      <defs><linearGradient id={id} x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor={from} /><stop offset="1" stopColor={to} /></linearGradient></defs>
      <rect width="24" height="24" fill={`url(#${id})`} />
      <g fill="#fff">{glyph}</g>
    </svg>;
  }
  return <img className="src-icon" src={src[name as keyof typeof src]} alt="" draggable={false} />;
}
