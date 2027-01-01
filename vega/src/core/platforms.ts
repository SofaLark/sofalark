import {Entry, Group, Kind} from './models';
import {fold} from './read';

/** Many sources sort by the platform something was made for, each in its own spelling: "EN | NETFLIX KIDS 4K", "NF - Drama", "Disney Plus". */
const words: [string, string[][]][] = (
  [['Netflix', 'netflix'], ['Disney+', 'disney+,disney +,disney plus,disneyplus'], ['Prime Video', 'prime video,amazon,primevideo'], ['Apple TV', 'apple tv+,apple tv,appletv+,appletv,apple+,apple plus'], ['HBO Max', 'hbo,hbomax'],
    ['Paramount+', 'paramount+,paramount +,paramount plus'], ['Hulu', 'hulu'], ['Peacock', 'peacock'], ['Crave', 'crave'], ['Discovery+', 'discovery+,discovery +,discovery plus'], ['Crunchyroll', 'crunchyroll'], ['Starz', 'starz'],
    ['Showtime', 'showtime'], ['AMC+', 'amc+,amc +,amc plus'], ['Shudder', 'shudder'], ['BritBox', 'britbox']] as [string, string][]
).map(([n, s]) => [n, s.split(',').map(x => x.split(' '))]);
/** Short forms, only as a word of its own in capitals. */
const codes: Record<string, string> = {NF: 'Netflix', NFLX: 'Netflix', 'D+': 'Disney+', DSNP: 'Disney+', AMZN: 'Prime Video', 'ATV+': 'Apple TV', ATVP: 'Apple TV', HMAX: 'HBO Max', 'P+': 'Paramount+', PMTP: 'Paramount+', PCOK: 'Peacock', DSCP: 'Discovery+'};
/** Names that are ordinary words too: only when nothing else is left of the group's name. */
const alone: Record<string, string> = {max: 'HBO Max', prime: 'Prime Video'};
const filler = new Set('movies movie films film series shows show tv vod originals original 4k uhd fhd hd sd hdr hevc en uk us usa ca multi and new'.split(' '));
export const order = words.map(w => w[0]);

export function platformOf(group: string): string | undefined {
  const own = group.match(/[\p{L}\p{N}+]+/gu) ?? [], w = own.map(fold);
  for (const [n, spelled] of words) if (spelled.some(s => w.some((_, i) => i + s.length <= w.length && s.every((x, k) => w[i + k] === x)))) return n;
  for (const o of own) if (codes[o]) return codes[o];
  const left = w.filter(x => !filler.has(x));
  return left.length === 1 ? alone[left[0]] : undefined;
}

export interface Shelf { group: Group; entries: Entry[] }
/** One shelf for each platform the source files titles under. */
export function platformShelves(kind: Kind, entries: Entry[], groups: Group[]): Shelf[] {
  const of = new Map<string, string>(), found = new Map<string, Entry[]>();
  for (const g of groups) if (g.kind === kind) { const p = platformOf(g.name); if (p) of.set(g.id, p); }
  if (!of.size) return [];
  for (const e of entries) { const p = e.kind === kind ? of.get(e.group) : undefined; if (p) { const l = found.get(p); if (l) l.push(e); else found.set(p, [e]); } }
  return order.filter(p => found.has(p)).map(p => ({group: {id: `${kind}:platform:${p}`, name: p, kind}, entries: found.get(p)!}));
}
