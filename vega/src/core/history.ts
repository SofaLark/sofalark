import {Entry, Episode} from './models';

export interface Watched { source: string; entry: Entry; episode?: Episode; seconds: number; length: number; at: number }
export interface History { favourites: string[]; /** Newest first. One per film or series. */ watched: Watched[]; /** Places in single films and episodes, in seconds. */ places: Record<string, number>; channels: string[]; /** When each key last changed, in ms — the last-writer-wins key for sync. */ stamps: Record<string, number> }
export const noHistory: History = {favourites: [], watched: [], places: {}, channels: [], stamps: {}};
/** One title or channel's watch state on the wire, keyed by entry id (source given separately, as a fingerprint). */
export interface SyncItem { item: string; fav: boolean; place: number; done: boolean; kind: string; seen: number; at: number }
export const keyOf = (source: string, id: string) => `${source}/${id}`;
export const share = (w: Watched) => (w.length > 0 ? Math.min(1, w.seconds / w.length) : 0);

export function toggleFavourite(h: History, s: string, e: Entry, at = Date.now()): History {
  const k = keyOf(s, e.id);
  return {...h, favourites: h.favourites.includes(k) ? h.favourites.filter(x => x !== k) : [k, ...h.favourites], stamps: {...h.stamps, [k]: at}};
}
export const tunedIn = (h: History, s: string, e: Entry, at = Date.now()): History => ({...h, channels: [keyOf(s, e.id), ...h.channels.filter(x => x !== keyOf(s, e.id))].slice(0, 20), stamps: {...h.stamps, [keyOf(s, e.id)]: at}});
/** Where somebody stopped. The first minute doesn't count; what is nearly over is over. */
export function stopped(h: History, s: string, e: Entry, ep: Episode | undefined, at: number, length: number, now: number): History {
  if (e.kind === 'live' || length <= 0 || at < 60) return h;
  const k = keyOf(s, ep?.id ?? e.id), over = at >= length * 0.95, places = {...h.places}, w: Watched = {source: s, entry: e, episode: ep, seconds: at, length, at: now};
  if (over) delete places[k]; else places[k] = at;
  const rest = h.watched.filter(x => keyOf(x.source, x.entry.id) !== keyOf(s, e.id));
  return {...h, places, watched: (over && !ep ? rest : [w, ...rest]).slice(0, 40), stamps: {...h.stamps, [k]: now * 1000}};
}
export function forgetSource(h: History, s: string): History {
  const ok = (k: string) => !k.startsWith(s + '/');
  return {favourites: h.favourites.filter(ok), watched: h.watched.filter(w => w.source !== s), places: Object.fromEntries(Object.entries(h.places).filter(([k]) => ok(k))), channels: h.channels.filter(ok), stamps: Object.fromEntries(Object.entries(h.stamps).filter(([k]) => ok(k)))};
}

/** Everything worth syncing for one source, keyed by entry id. The continue-watching list is rebuilt from places by the app. */
export function itemsFor(h: History, source: string): SyncItem[] {
  const prefix = source + '/', favSet = new Set(h.favourites), chanSet = new Set(h.channels), seenOf: Record<string, number> = {};
  for (const w of h.watched) if (w.source === source) { seenOf[keyOf(source, w.entry.id)] = w.at * 1000; if (w.episode) seenOf[keyOf(source, w.episode.id)] = w.at * 1000; }
  const keys = new Set<string>();
  for (const k of h.favourites) if (k.startsWith(prefix)) keys.add(k);
  for (const k of Object.keys(h.places)) if (k.startsWith(prefix)) keys.add(k);
  for (const k of h.channels) if (k.startsWith(prefix)) keys.add(k);
  const out: SyncItem[] = [];
  for (const k of keys) {
    const at = h.stamps[k];
    if (!at) continue;
    const live = chanSet.has(k);
    out.push({item: k.slice(prefix.length), fav: favSet.has(k), place: h.places[k] ?? 0, done: false, kind: live ? 'live' : '', seen: seenOf[k] ?? (live ? at : 0), at});
  }
  return out;
}

/** Fold the server's items into this history, last-writer-wins by [SyncItem.at]. */
export function merge(h: History, items: SyncItem[], source: string): History {
  const st = {...h.stamps}, pl = {...h.places};
  let fav = h.favourites, ch = h.channels, changed = false;
  for (const it of items) {
    const k = keyOf(source, it.item);
    if (it.at <= (h.stamps[k] ?? 0)) continue;
    changed = true;
    fav = it.fav ? (fav.includes(k) ? fav : [k, ...fav]) : fav.filter(x => x !== k);
    if (it.done || it.place <= 0) delete pl[k]; else pl[k] = it.place;
    if (it.kind === 'live' && !ch.includes(k)) ch = [k, ...ch].slice(0, 20);
    st[k] = it.at;
  }
  return changed ? {...h, favourites: fav, places: pl, channels: ch, stamps: st} : h;
}
