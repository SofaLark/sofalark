import {Entry, Episode, Kind} from './models';

/**
 * What can be watched without Pro: two movies and three episodes. Live channels are free, and so are the films that come with the app.
 * A title counts once it has really played, and stays free after that. Kept as short codes, not names, the same ones as in the other apps.
 */
export const MOVIES = 2, EPISODES = 3;
export class FreeTitles {
  constructor(readonly used: string[] = []) {}
  left = (k: Kind) => (k === 'live' ? Infinity : k === 'movie' ? Math.max(0, MOVIES - this.used.filter(c => c[0] === 'm').length) : Math.max(0, EPISODES - this.used.filter(c => c[0] === 'e').length));
  allows = (e: Entry, ep?: Episode) => this.left(e.kind) > 0 || this.used.includes(code(e, ep) ?? '');
  /** Three minutes in, or half of something short. */
  watched(e: Entry, ep: Episode | undefined, at: number, length: number): FreeTitles {
    const c = code(e, ep);
    return !c || length <= 0 || at < Math.min(180, length / 2) || this.used.includes(c) ? this : new FreeTitles([...this.used, c]);
  }
}
export function code(e: Entry, ep?: Episode): string | undefined {
  if (e.kind === 'live') return undefined;
  const name = [...e.title.toLowerCase()].filter(c => /[\p{L}\p{Nd}]/u.test(c)).join('') + '|' + (e.kind === 'movie' ? e.year ?? '' : ep ? `${ep.season}x${ep.number}` : '');
  let h = 0xcbf29ce484222325n; // FNV-1a
  for (const b of bytes(name)) h = ((h ^ BigInt(b)) * 0x100000001b3n) & 0xffffffffffffffffn;
  return (e.kind === 'movie' ? 'm' : 'e') + h.toString(36);
}
function bytes(s: string): number[] {
  const u = encodeURIComponent(s), o: number[] = [];
  for (let i = 0; i < u.length; i++) if (u[i] === '%') { o.push(parseInt(u.slice(i + 1, i + 3), 16)); i += 2; } else o.push(u.charCodeAt(i));
  return o;
}
