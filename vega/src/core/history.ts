import {Entry, Episode} from './models';

export interface Watched { source: string; entry: Entry; episode?: Episode; seconds: number; length: number; at: number }
export interface History { favourites: string[]; /** Newest first. One per film or series. */ watched: Watched[]; /** Places in single films and episodes, in seconds. */ places: Record<string, number>; channels: string[] }
export const noHistory: History = {favourites: [], watched: [], places: {}, channels: []};
export const keyOf = (source: string, id: string) => `${source}/${id}`;
export const share = (w: Watched) => (w.length > 0 ? Math.min(1, w.seconds / w.length) : 0);

export function toggleFavourite(h: History, s: string, e: Entry): History {
  const k = keyOf(s, e.id);
  return {...h, favourites: h.favourites.includes(k) ? h.favourites.filter(x => x !== k) : [k, ...h.favourites]};
}
export const tunedIn = (h: History, s: string, e: Entry): History => ({...h, channels: [keyOf(s, e.id), ...h.channels.filter(x => x !== keyOf(s, e.id))].slice(0, 20)});
/** Where somebody stopped. The first minute doesn't count; what is nearly over is over. */
export function stopped(h: History, s: string, e: Entry, ep: Episode | undefined, at: number, length: number, now: number): History {
  if (e.kind === 'live' || length <= 0 || at < 60) return h;
  const k = keyOf(s, ep?.id ?? e.id), over = at >= length * 0.95, places = {...h.places}, w: Watched = {source: s, entry: e, episode: ep, seconds: at, length, at: now};
  if (over) delete places[k]; else places[k] = at;
  const rest = h.watched.filter(x => keyOf(x.source, x.entry.id) !== keyOf(s, e.id));
  return {...h, places, watched: (over && !ep ? rest : [w, ...rest]).slice(0, 40)};
}
export function forgetSource(h: History, s: string): History {
  const ok = (k: string) => !k.startsWith(s + '/');
  return {favourites: h.favourites.filter(ok), watched: h.watched.filter(w => w.source !== s), places: Object.fromEntries(Object.entries(h.places).filter(([k]) => ok(k))), channels: h.channels.filter(ok)};
}
