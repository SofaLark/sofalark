import {Catalogue, Entry, Group, Kind, nothing} from './models';
import {platformShelves} from './platforms';
import {fold} from './read';

/** A catalogue sorted for showing. */
export class Shelves {
  readonly byId = new Map<string, Entry>();
  readonly byGroup = new Map<string, Entry[]>();
  readonly groups: Record<Kind, Group[]> = {live: [], movie: [], series: []};
  readonly platforms: Record<Kind, Group[]> = {live: [], movie: [], series: []};
  readonly newest: Record<Kind, Entry[]> = {live: [], movie: [], series: []};
  readonly isEmpty: boolean;
  private rows?: [string, Entry][];
  constructor(private readonly c: Catalogue) {
    this.isEmpty = !c.entries.length;
    for (const e of c.entries) { if (!this.byId.has(e.id)) this.byId.set(e.id, e); const l = this.byGroup.get(e.group); if (l) l.push(e); else this.byGroup.set(e.group, [e]); }
    for (const g of c.groups) if (this.byGroup.has(g.id)) this.groups[g.kind].push(g);
    for (const k of ['movie', 'series'] as Kind[]) {
      for (const s of platformShelves(k, c.entries, c.groups)) { this.byGroup.set(s.group.id, s.entries); this.platforms[k].push(s.group); }
      this.newest[k] = c.entries.filter(e => e.kind === k && e.added).sort((a, b) => b.added! - a.added!).slice(0, 20);
    }
  }
  all = (k: Kind): Entry[] => this.c.entries.filter(e => e.kind === k);

  /** Titles in which every typed word begins a word, then titles with an actor of that name. What begins with what was typed comes first. */
  find(typed: string, limit = 60): {titles: Entry[]; people: Entry[]} {
    const w = fold(typed).split(/\s+/).filter(Boolean);
    if (!w.length) return {titles: [], people: []};
    this.rows ??= this.c.entries.map(e => [' ' + fold(e.title), e]);
    const start = ' ' + w.join(' '), best: Entry[] = [], rest: Entry[] = [], people: Entry[] = [];
    for (const [t, e] of this.rows) {
      if (t.includes(w[0])) { if (t.startsWith(start)) { best.push(e); if (best.length >= limit) break; } else if (rest.length < limit && w.every(x => begins(x, t))) rest.push(e); }
      if (w.length > 1 && e.cast && people.length < limit && fold(e.cast).split(/[,/;|]/).some(n => w.every(x => begins(x, ' ' + n.trim())))) people.push(e);
    }
    const titles = [...best, ...rest].slice(0, limit), have = new Set(titles.map(e => e.id));
    return {titles, people: people.filter(e => !have.has(e.id))};
  }
  static readonly none = new Shelves(nothing);
}
function begins(word: string, text: string): boolean {
  for (let i = text.indexOf(word); i >= 0; i = text.indexOf(word, i + 1)) if (i > 0 && !/[\p{L}\p{N}]/u.test(text[i - 1])) return true;
  return false;
}
