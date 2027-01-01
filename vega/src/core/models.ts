export type Kind = 'live' | 'movie' | 'series';

/** Where a source's channels and films come from. */
export type Place =
  | {type: 'web'; address: string}
  /** A service that is signed in to with a username and password. */
  | {type: 'service'; server: string; user: string; password: string}
  /** The free films that come with the app. */
  | {type: 'demo'};
export interface Source { id: string; name: string; place: Place; /** A second address with the same account. */ backup?: string }

export interface Group { id: string; name: string; kind: Kind }
export interface Entry {
  /** Unique within its source and the same after a refresh. */
  id: string; kind: Kind; title: string; group: string; art?: string; number?: number; guideId?: string;
  ending?: string; year?: string; rating?: number; added?: number;
  /** Playlists only: services get their addresses from Login. */
  address?: string; cast?: string;
}
export interface Episode { id: string; season: number; number: number; title: string; ending?: string; plot?: string; art?: string; seconds?: number; address?: string }
export interface Details { plot?: string; cast?: string; director?: string; genre?: string; year?: string; seconds?: number; backdrop?: string; rating?: number; episodes: Episode[] }
/** Times are seconds since 1970. */
export interface Programme { title: string; text?: string; start: number; end: number }

export interface Catalogue { groups: Group[]; entries: Entry[]; /** Playlists only, by series id. */ episodes: Record<string, Episode[]>; guide?: string }
export const nothing: Catalogue = {groups: [], entries: [], episodes: {}};

export const inOrder = (a: Episode, b: Episode) => a.season - b.season || a.number - b.number;
export const seasons = (d: Details) => [...new Set(d.episodes.map(e => e.season))].sort((a, b) => a - b);
export function after(d: Details, e: Episode): Episode[] {
  const all = [...d.episodes].sort(inOrder), i = all.findIndex(x => x.id === e.id);
  return i < 0 ? [] : all.slice(i + 1);
}

/** Something went wrong, in words for the viewer. */
export class SourceError extends Error {
  constructor(readonly code: 'address' | 'login' | 'active' | 'expired' | 'playlist' | 'service' | 'server' | 'empty' | 'offline', message: string) { super(message); }
}
export const wrong = {
  address: () => new SourceError('address', "This address isn't complete. It should start with http:// or https://."),
  login: () => new SourceError('login', "The server didn't accept this username and password. Check both, including capital letters."),
  active: (said: string) => new SourceError('active', `The server says this account is “${said}”. Ask whoever runs it.`),
  expired: (day: string) => new SourceError('expired', `This account ran out on ${day}. Ask whoever runs it to renew it.`),
  playlist: () => new SourceError('playlist', 'There is no playlist at this address. It should be an M3U file.'),
  service: () => new SourceError('service', 'This server answered, but not the way a media service does. Check the server address.'),
  server: (code: number) => new SourceError('server', `The server answered with error ${code}. Try again later or check the address.`),
  empty: () => new SourceError('empty', 'This playlist has nothing in it.'),
  offline: () => new SourceError('offline', "The server couldn't be reached. Check the address and your connection."),
};
