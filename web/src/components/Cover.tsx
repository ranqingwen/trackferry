import { useState } from 'react';
import { art, coverURL, findCoverURL } from '../stage/art';

export function Cover({ cover, title, artist, size = 160, className = '', eager = false }: {
  cover?: string; title: string; artist?: string; size?: 160 | 600 | 1024; className?: string; eager?: boolean;
}) {
  const [bad, setBad] = useState<string[]>([]);
  // Its own cover, else what the server already knows for the same song, else the drawn one.
  const url = [coverURL(cover, size), findCoverURL({ title, artist }, size, true)].find((u) => u && !bad.includes(u));
  return <img className={`cover ${className}`} src={url || art(title, artist)} alt="" loading={eager ? 'eager' : 'lazy'} decoding="async" onError={() => url && setBad((b) => [...b, url])} draggable={false} />;
}
