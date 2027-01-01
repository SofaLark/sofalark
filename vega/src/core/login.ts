import {Details, Entry, Episode, Group, inOrder, Kind, Programme, SourceError, wrong} from './models';
import {clean, int, list, num, obj, str, unpacked, web} from './read';
import {episode, year} from './playlist';

/** Opens an address and gives its text. Throws SourceError 'server' or 'offline'. */
export type Fetcher = (address: string, patience?: number) => Promise<string>;
const shape = /^(https?):\/\/(?:[^/?#@]*@)?((?:\[[0-9a-fA-F:.]+\]|[^/?#:@\s]+)(?::\d{1,5})?)([^?#]*)(?:\?([^#]*))?(?:#.*)?$/i;

/** What people type or paste ("example.com:8080/", "http://example.com/get.php?username=…") as the server's plain address. */
export function baseOf(typed: string): string | undefined {
  let s = typed.trim();
  if (!s) return undefined;
  if (!s.includes('://')) s = 'http://' + s;
  const m = shape.exec(s);
  if (!m) return undefined;
  const host = m[2].replace(/:\d+$/, '');
  if (!m[2].includes('.') && host.toLowerCase() !== 'localhost' && m[2][0] !== '[') return undefined;
  const path = m[3].replace(/\/+$/, '').replace(/\/(player_api|get|xmltv|panel_api)\.php$/, '').replace(/\/+$/, '');
  return `${m[1].toLowerCase()}://${m[2]}${path}`;
}
/** A playlist address of such a service holds the login. */
export function loginIn(address: string): {server: string; user: string; password: string} | undefined {
  const m = shape.exec(address.trim());
  if (!m || !m[3].endsWith('/get.php')) return undefined;
  const q: Record<string, string> = {};
  for (const p of (m[4] ?? '').split('&')) { const i = p.indexOf('='); if (i > 0) { const v = p.slice(i + 1).replace(/\+/g, ' '); try { q[p.slice(0, i)] = decodeURIComponent(v); } catch { q[p.slice(0, i)] = v; } } }
  const server = baseOf(address);
  return server && q.username && q.password !== undefined ? {server, user: q.username, password: q.password} : undefined;
}
export const escaped = (s: string) => encodeURIComponent(s).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase());

/** A media service with a username and password. When `server` doesn't answer, `backup` is asked the same, and `turned` is told if that worked. */
export class Login {
  readonly user: string; readonly password: string;
  constructor(readonly server: string, user: string, password: string, private readonly fetcher: Fetcher, readonly backup?: string, private readonly turned: (s: string) => void = () => {}) {
    this.user = user.trim(); this.password = password.trim();
  }
  private api(action?: string, more: Record<string, string> = {}) {
    return `${this.server}/player_api.php?username=${escaped(this.user)}&password=${escaped(this.password)}` + (action ? `&action=${action}` : '') + Object.entries(more).map(([k, v]) => `&${k}=${escaped(v)}`).join('');
  }
  private other = (a: string) => (this.backup ? this.backup + a.slice(this.server.length) : undefined);
  private stream = (kind: string, id: string, ending: string) => `${this.server}/${kind}/${escaped(this.user)}/${escaped(this.password)}/${escaped(id)}.${escaped(ending)}`;

  /** Everywhere it can be had, in the order to try. Channels: the plain stream first, which the TV's own player takes without help. */
  addresses(e: Entry, ep?: Episode): string[] {
    const a = ep ? [this.stream('series', ep.id, ep.ending ?? 'mp4')]
      : e.kind === 'live' ? [this.stream('live', e.id.slice(2), 'ts')]
      : e.kind === 'movie' ? [this.stream('movie', e.id.slice(2), e.ending ?? 'mp4')] : [];
    return [...a, ...a.map(this.other).filter((x): x is string => !!x)];
  }

  async check(now = Date.now() / 1000): Promise<{ends?: number; streams?: number}> {
    const info = async (a: string) => { const i = obj(obj(await this.json(a))?.user_info); if (!i) throw wrong.service(); return i; };
    let i: Record<string, unknown>;
    try { i = await info(this.api()); } catch (e) {
      const o = this.other(this.api());
      if (!(e instanceof SourceError) || e.code !== 'service' || !o) throw e;
      i = await info(o); this.turned(this.backup!); // "We'll be back soon"
    }
    if (int(i.auth) === 0) throw wrong.login();
    const ends = int(i.exp_date);
    if (ends !== undefined && ends < now) throw wrong.expired(new Date(ends * 1000).toLocaleDateString(undefined, {day: 'numeric', month: 'long', year: 'numeric'}));
    const status = str(i.status);
    if (status && !['active', 'trial'].includes(status.toLowerCase())) throw wrong.active(status);
    return {ends, streams: int(i.max_connections)};
  }

  /** One part of the service at a time, so channels can show before thousands of movies have arrived. */
  async load(kind: Kind): Promise<{groups: Group[]; entries: Entry[]}> {
    const [a, b] = {live: ['get_live_categories', 'get_live_streams'], movie: ['get_vod_categories', 'get_vod_streams'], series: ['get_series_categories', 'get_series']}[kind];
    const groups: Group[] = [];
    for (const o of list(await this.json(this.api(a)))) { const id = str(o.category_id), n = str(o.category_name); if (id && n) groups.push({id: `${kind}:${id}`, name: clean(n), kind}); }
    const known = new Set(groups.map(g => g.id)), seen = new Set<string>(), entries: Entry[] = [];
    let stray = false;
    for (const o of list(await this.json(this.api(b), 90))) {
      const e = entry(o, kind);
      if (!e || seen.has(e.id)) continue;
      seen.add(e.id);
      if (!known.has(e.group)) { stray = true; e.group = `${kind}:other`; }
      entries.push(e);
    }
    if (kind === 'live') entries.sort((x, y) => (x.number ?? 1e9) - (y.number ?? 1e9));
    if (stray) groups.push({id: `${kind}:other`, name: 'Other', kind});
    return {groups, entries};
  }

  async details(e: Entry): Promise<Details> {
    const id = e.id.slice(2), o = obj(await this.json(e.kind === 'series' ? this.api('get_series_info', {series_id: id}) : this.api('get_vod_info', {vod_id: id}))) ?? {}, i = obj(o.info) ?? {};
    const episodes: Episode[] = [];
    if (e.kind === 'series') {
      // {"1": [...], "2": [...]} or [[...], [...]]
      const x = o.episodes, lists: [number | undefined, unknown][] = Array.isArray(x) ? x.map(v => [undefined, Array.isArray(v) ? v : [v]]) : Object.entries(obj(x) ?? {}).map(([k, v]) => [int(k), v]);
      for (const [key, l] of lists) for (const y of list(l)) {
        const eid = str(y.id);
        if (!eid) continue;
        const more = obj(y.info) ?? {}, n = int(y.episode_num) ?? 0, raw = clean(str(y.title) ?? ''), secs = num(more.duration_secs);
        episodes.push({id: eid, season: int(y.season) ?? key ?? 1, number: n, title: episode(raw)?.rest ?? (raw || `Episode ${n}`), ending: str(y.container_extension)?.toLowerCase(), plot: str(more.plot), art: web(more.movie_image), seconds: secs && secs > 0 ? secs : undefined});
      }
      episodes.sort(inOrder);
    }
    const back = Array.isArray(i.backdrop_path) ? i.backdrop_path.map(web).find(Boolean) : web(i.backdrop_path), secs = num(i.duration_secs), r = num(i.rating);
    return {plot: str(i.plot) ?? str(i.description), cast: str(i.cast) ?? str(i.actors), director: str(i.director), genre: str(i.genre), year: (str(i.releasedate) ?? str(i.releaseDate) ?? str(i.release_date))?.slice(0, 4),
      seconds: secs && secs > 0 ? secs : undefined, backdrop: back ?? web(i.movie_image), rating: r && r > 0 ? r : undefined, episodes};
  }

  /** What is on one channel: everything the service knows, or the next few. Some only answer the short question. */
  async guide(e: Entry): Promise<Programme[]> {
    const id = e.id.slice(2), ask = async (a: string) => programmes(await this.json(a, 20));
    const all = await ask(this.api('get_simple_data_table', {stream_id: id})).catch(x => { if (x instanceof SourceError && x.code === 'offline') throw x; return []; });
    return all.length ? all : ask(this.api('get_short_epg', {stream_id: id, limit: '20'}));
  }

  private async json(address: string, patience?: number): Promise<unknown> {
    let text: string;
    try { text = await this.fetcher(address, patience); } catch (e) {
      // Not for a wrong password: the other server has the same accounts.
      const o = address.startsWith(this.server) ? this.other(address) : undefined;
      if (!o) throw e;
      try { text = await this.fetcher(o, patience); } catch { throw e; }
      this.turned(this.backup!);
    }
    try { return JSON.parse(text.replace(/^\uFEFF/, '')); } catch { throw wrong.service(); }
  }
}

export function programmes(answer: unknown): Programme[] {
  const out: Programme[] = [];
  for (const x of list(obj(answer)?.epg_listings)) {
    const start = int(x.start_timestamp), end = int(x.stop_timestamp), title = unpacked(x.title);
    if (start !== undefined && end !== undefined && end > start && title) out.push({title, text: unpacked(x.description), start, end});
  }
  return out.sort((a, b) => a.start - b.start);
}

function entry(o: Record<string, unknown>, kind: Kind): Entry | undefined {
  const id = str(o[kind === 'series' ? 'series_id' : 'stream_id']), raw = str(o.name) ?? str(o.title);
  if (!id || !raw) return undefined;
  const name = clean(raw), group = `${kind}:` + (str(o.category_id) ?? str(Array.isArray(o.category_ids) ? o.category_ids[0] : undefined) ?? ''), art = web(o[kind === 'series' ? 'cover' : 'stream_icon']);
  if (kind === 'live') return {id: 'l:' + id, kind, title: name, group, art, number: int(o.num), guideId: str(o.epg_channel_id)};
  const [title, y] = year(name), r = num(o.rating);
  return {id: (kind === 'movie' ? 'm:' : 's:') + id, kind, title, group, art, ending: kind === 'movie' ? str(o.container_extension)?.toLowerCase() : undefined, year: str(o.year) ?? y ?? str(o.releaseDate)?.slice(0, 4),
    rating: r && r > 0 ? r : undefined, added: int(o[kind === 'movie' ? 'added' : 'last_modified']), cast: (str(o.cast) ?? str(o.actors))?.slice(0, 600)};
}
