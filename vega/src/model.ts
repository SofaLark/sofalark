import {useSyncExternalStore} from 'react';
import {after, Catalogue, Details, Entry, Episode, Group, Kind, nothing, Programme, Source, SourceError, wrong} from './core/models';
import {baseOf, Fetcher, Login, loginIn} from './core/login';
import {readPlaylist} from './core/playlist';
import {Shelves} from './core/shelves';
import {FreeTitles} from './core/free';
import {forgetSource, History, itemsFor, keyOf, merge, noHistory, share, stopped, toggleFavourite, tunedIn, Watched} from './core/history';
import {demo} from './demo';
import {Account, AccountError, Profile} from './core/account';
import {sourceFingerprint} from './core/hash';
import {keep} from './platform/keep';
import {shop} from './platform/shop';
import {Paid} from './platform/types';

export const fetchText: Fetcher = async (address, patience = 45) => {
  const c = new AbortController(), t = setTimeout(() => c.abort(), patience * 1000);
  try {
    const r = await fetch(address, {signal: c.signal, headers: {'User-Agent': 'Sofalark/1.0 (Fire TV)'}});
    if (r.status === 401 || r.status === 403) throw wrong.login();
    if (!r.ok) throw wrong.server(r.status);
    return await r.text();
  } catch (e) { throw e instanceof SourceError ? e : wrong.offline(); } finally { clearTimeout(t); }
};
declare const __SIGN_IN__: string | undefined; // only the preview in a browser sets it
const SIGN_IN = typeof __SIGN_IN__ === 'string' ? __SIGN_IN__ : 'https://sofalark-accounts.owenhouligan.workers.dev';
/** This build's number. Bump it with every Vega release so it matches vega.latest on the server. */
const BUILD = 980062;
const account = new Account(SIGN_IN, 'Fire TV', keep, async (method, address, token, body) => {
  const c = new AbortController(), t = setTimeout(() => c.abort(), 15000);
  try { const r = await fetch(address, {method, body, signal: c.signal, headers: {...(token ? {Authorization: `Bearer ${token}`} : {}), ...(body ? {'Content-Type': 'application/json'} : {})}}); return [await r.text(), r.status]; } finally { clearTimeout(t); }
});
const now = () => Math.floor(Date.now() / 1000);

export interface Playing { entry: Entry; episode?: Episode; /** Where it can be had, in the order to try. */ urls: string[]; from: number; queue: Episode[]; channels: Entry[] }

/** Everything the screens show. They look again whenever `n` goes up. */
class Model {
  private n = 0; private ears = new Set<() => void>();
  ready = false; sources: Source[] = []; current?: Source; catalogue: Catalogue = nothing; shelves = Shelves.none;
  loading = false; problem?: string; history: History = noHistory; free = new FreeTitles(); private bought = false; price: string | null = null; busy = false;
  playing?: Playing; /** Why Pro is offered right now. */ offer?: string;
  /** Whether this build is too old: below the server's minimum ('required') or below its newest ('suggested'). */ update: 'none' | 'suggested' | 'required' = 'none'; updateUrl?: string; private updateSeen = 0;
  /** The household's watch profiles, and the one chosen on this TV. */ profiles: Profile[] = []; profile?: string;
  private syncTimer?: ReturnType<typeof setTimeout>; private episodeOwner: Record<string, string> = {};
  /** Bought here, or used here with a sign-in. */
  get pro() { return account.allows(this.bought); }
  get canSync() { return this.pro && !!account.state; }
  /** The chosen profile's name, once the list is loaded. Used for the "Welcome, …" line on Home. */
  get activeProfileName() { return this.profile ? this.profiles.find(p => p.id === this.profile)?.name : undefined; }
  get signIn() { return account.state; }
  listen = (f: () => void) => { this.ears.add(f); return () => void this.ears.delete(f); };
  stamp = () => this.n;
  tell() { this.n++; for (const f of this.ears) f(); }

  async start() {
    const read = async <T,>(k: string, or: T): Promise<T> => { try { const s = await keep.get(k); return s ? JSON.parse(s) : or; } catch { return or; } };
    this.sources = await read('sources', []); this.history = {...noHistory, ...(await read('history', noHistory))}; this.free = new FreeTitles(await read('free', [])); this.bought = await read('pro', false); this.profile = (await read<string | null>('profile', null)) ?? undefined; await account.open();
    const id = await read<string | null>('current', null);
    this.ready = true; this.tell();
    void this.checkVersion();
    const s = this.sources.find(x => x.id === id) ?? this.sources[0];
    if (s) this.choose(s);
    void account.refresh().then(() => { this.tell(); this.startSync(); });
    this.price = await shop.price(); this.tell();
    await this.lookAtShop();
  }
  private write = (k: string, v: unknown) => void keep.set(k, JSON.stringify(v)).catch(() => {});
  private setPro(on: boolean) { this.bought = on; this.write('pro', on); this.tell(); }
  /** What was bought here, and what of it the server hasn't heard of. No answer from the shop changes nothing. */
  async lookAtShop() {
    const o = await shop.owned();
    if (!o) return;
    this.setPro(o.pro);
    if (!account.state) return;
    if (o.proof && account.state.bought === false) await account.refresh(o.proof);
    for (const s of o.screens) await this.deliver(s);
    this.tell();
  }
  /** Gives the server screens that were paid for. Until it says yes the shop keeps them open, and they come here again at the next start. */
  private async deliver(s: Paid): Promise<string | undefined> {
    try { await account.addScreens(s.proof); s.delivered(); return undefined; } catch (e) {
      const c = (e as AccountError).code;
      if (c === 'refunded' || c === 'linked') { s.delivered(); return (e as Error).message; }
      return "You've paid, but Sofalark's sign-in can't add the screens right now. That happens by itself the next time you open Sofalark with a connection.";
    }
  }
  /** For the buyer only: whoever Pro is shared with uses the buyer's screens. */
  get mayAddScreens() { return this.pro && !account.state?.plan && (this.bought || !!account.state?.bought); }
  screenPrices: Record<number, string> | null = null;
  async loadScreens() { this.screenPrices = await shop.screenPrices(); this.tell(); }
  /** Gives what went wrong, in words. */
  async buyScreens(n: number): Promise<string | undefined> {
    if (this.busy || !account.state) return undefined;
    this.busy = true; this.tell();
    const r = await shop.buyScreens(n);
    const bad = r === 'not' ? undefined : r === 'failed' ? "Amazon couldn't finish the purchase. Check your connection and try again in a moment." : r === 'later' ? 'Your payment is on its way. The screens are added by themselves the next time you open Sofalark.' : await this.deliver(r);
    this.busy = false; this.tell();
    return bad;
  }
  async buy() { if (this.busy) return; this.busy = true; this.tell(); const r = await shop.buy(); this.busy = false; if (r === 'bought') this.setPro(true); else this.tell(); return r; }

  /** Asks the server whether this build is still allowed. Always fails open: on any error nothing changes, so a hiccup never locks the TV. */
  async checkVersion() {
    try {
      const c = new AbortController(), t = setTimeout(() => c.abort(), 8000);
      let txt = '';
      try { const r = await fetch(`${SIGN_IN}/v1/version?platform=vega`, {signal: c.signal}); if (!r.ok) return; txt = await r.text(); } finally { clearTimeout(t); }
      const o = JSON.parse(txt) as {min?: number; latest?: number; url?: string};
      if (typeof o.min !== 'number' || typeof o.latest !== 'number') return;
      this.updateUrl = o.url; this.updateSeen = o.latest;
      if (BUILD < o.min) this.update = 'required';
      else if (this.update !== 'required') {
        const dismissed = Number(await keep.get('update.dismissed')) || 0;
        this.update = BUILD < o.latest && dismissed < o.latest ? 'suggested' : 'none';
      }
      this.tell();
    } catch { /* fail open */ }
  }
  /** A nudge waved away: don't raise it again until a newer build ships. (The hard block can't be waved away.) */
  dismissUpdate() { if (this.updateSeen > 0) void keep.set('update.dismissed', String(this.updateSeen)).catch(() => {}); if (this.update === 'suggested') { this.update = 'none'; this.tell(); } }

  /** Does something with the sign-in. Gives what went wrong, in words. */
  async withAccount(f: (a: Account) => Promise<void>): Promise<string | undefined> {
    if (this.busy) return undefined;
    this.busy = true; this.tell();
    try { await f(account); return undefined; } catch (e) { return (e as Error).message; } finally { this.busy = false; this.tell(); }
  }

  // MARK: sources
  login(s = this.current): Login | undefined {
    const p = s?.place;
    return p?.type === 'service' ? new Login(p.server, p.user, p.password, fetchText, s!.backup) : undefined;
  }
  async add(name: string, address: string, user: string, password: string) {
    const found = user ? undefined : loginIn(address), server = baseOf(address);
    if (!server) throw wrong.address();
    const s: Source = {id: Math.random().toString(36).slice(2) + Date.now().toString(36), name: name.trim() || 'My source', place: found ? {type: 'service', ...found} : user ? {type: 'service', server, user: user.trim(), password: password.trim()} : {type: 'web', address: address.includes('://') ? address.trim() : 'http://' + address.trim()}};
    if (s.place.type === 'service') await this.login(s)!.check(); else readPlaylist(await fetchText((s.place as {address: string}).address, 90));
    this.keepSources([...this.sources, s]); this.choose(s);
  }
  addDemo() { const s: Source = {id: 'demo', name: 'Free films', place: {type: 'demo'}}; this.keepSources([...this.sources.filter(x => x.id !== 'demo'), s]); this.choose(s); }
  remove(s: Source) { this.keepSources(this.sources.filter(x => x.id !== s.id)); this.keepHistory(forgetSource(this.history, s.id)); if (this.current?.id === s.id) { this.current = undefined; this.catalogue = nothing; this.shelves = Shelves.none; if (this.sources[0]) this.choose(this.sources[0]); } this.tell(); }
  private keepSources(l: Source[]) { this.sources = l; this.write('sources', l); }
  private keepHistory(h: History) { this.history = h; this.write('history', h); this.tell(); }

  choose(s: Source) { this.current = s; this.write('current', s.id); this.catalogue = nothing; this.shelves = Shelves.none; this.told.clear(); this.lists.clear(); void this.load(); }
  /** Channels first; then series and movies together, each shown as soon as it is there. */
  async load() {
    const s = this.current;
    if (!s) return;
    this.loading = true; this.problem = undefined; this.tell();
    const mine = () => this.current?.id === s.id, show = (c: Catalogue) => { if (mine()) { this.catalogue = c; this.shelves = new Shelves(c); this.episodeOwner = {}; for (const [sid, eps] of Object.entries(c.episodes)) for (const e of eps) if (!(e.id in this.episodeOwner)) this.episodeOwner[e.id] = sid; this.tell(); } };
    try {
      if (s.place.type === 'demo') show(readPlaylist(demo));
      else if (s.place.type === 'web') show(readPlaylist(await fetchText(s.place.address, 90)));
      else {
        const l = this.login(s)!, first = this.shelves.isEmpty, before = this.catalogue, parts: Partial<Record<Kind, {groups: Group[]; entries: Entry[]}>> = {};
        let worst: unknown;
        const all = (): Catalogue => { const p = (['live', 'movie', 'series'] as Kind[]).map(k => parts[k]).filter(x => !!x); return {groups: p.flatMap(x => x!.groups), entries: p.flatMap(x => x!.entries), episodes: {}}; };
        const part = async (k: Kind) => { try { parts[k] = await l.load(k); if (first) show(all()); } catch (e) { worst = e; } };
        await l.check(); await part('live'); await Promise.all([part('series'), part('movie')]);
        // Some services don't like two questions at once. What still doesn't come stays as it was.
        for (const k of ['series', 'movie'] as Kind[]) if (!parts[k]) await part(k);
        for (const k of ['live', 'movie', 'series'] as Kind[]) if (!parts[k] && !first) parts[k] = {groups: before.groups.filter(g => g.kind === k), entries: before.entries.filter(e => e.kind === k)};
        const c = all();
        if (!c.entries.length) throw worst ?? wrong.empty();
        show(c);
      }
    } catch (e) { if (mine()) this.problem = e instanceof SourceError ? e.message : 'Something went wrong. Try again.'; }
    if (mine()) { this.loading = false; this.tell(); }
  }
  refresh() { this.told.clear(); this.lists.clear(); void this.load(); }

  // MARK: titles
  /** What the service said about titles, for half an hour: it takes a second or two to answer. */
  private told = new Map<string, {at: number; d: Promise<Details | undefined>}>();
  /** undefined: the service didn't answer. */
  details(e: Entry): Promise<Details | undefined> {
    const l = this.login();
    if (!l) return Promise.resolve({episodes: this.catalogue.episodes[e.id] ?? []});
    const t = this.told.get(e.id);
    if (t && now() - t.at < 1800) return t.d;
    const d = l.details(e).catch(() => new Promise<void>(r => setTimeout(r, 700)).then(() => l.details(e))).catch(() => { this.told.delete(e.id); return undefined; });
    this.told.set(e.id, {at: now(), d});
    if (this.told.size > 40) this.told.delete(this.told.keys().next().value!);
    return d;
  }
  /** Asks for a series somebody rests on, so that its episodes are there when it is opened. */
  expect(e: Entry) { if (e.kind === 'series' && !this.loading) void this.details(e); }

  // MARK: the guide
  private lists = new Map<string, {at: number; l: Programme[]}>(); private asking = 0; private queue: Entry[] = [];
  listed = (e: Entry): Programme[] => this.lists.get(e.id)?.l ?? [];
  knows = (e: Entry) => this.lists.has(e.id);
  /** A channel came into sight. Two are asked for at a time, those in sight last first. */
  want(e: Entry) {
    const k = this.lists.get(e.id);
    if (!this.login() || e.kind !== 'live' || (k && now() - k.at < (k.l.length ? 3 * 3600 : 1200)) || this.queue.some(x => x.id === e.id)) return;
    this.queue.push(e); if (this.queue.length > 30) this.queue.shift();
    this.ask();
  }
  private ask() {
    while (this.asking < 2 && this.queue.length) {
      const e = this.queue.pop()!, s = this.current?.id; this.asking++;
      this.login()!.guide(e).catch(() => [] as Programme[]).then(l => { this.asking--; if (this.current?.id !== s) return; this.lists.set(e.id, {at: now(), l}); this.soon(); this.ask(); });
    }
  }
  private timer?: ReturnType<typeof setTimeout>;
  private soon() { this.timer ??= setTimeout(() => { this.timer = undefined; this.tell(); }, 250); }

  // MARK: playing
  mayWatch = (e: Entry, ep?: Episode) => this.pro || this.current?.id === 'demo' || this.free.allows(e, ep);
  private urls(e: Entry, ep?: Episode): string[] { const a = ep?.address ?? e.address; return a ? [a] : this.login()?.addresses(e, ep) ?? []; }
  play(e: Entry, ep?: Episode, d?: Details, o: {fromStart?: boolean; channels?: Entry[]} = {}) {
    const s = this.current;
    if (!s) return;
    if (!this.mayWatch(e, ep)) { this.offer = e.kind === 'movie' ? "You've watched your 2 free movies." : "You've watched your 3 free episodes."; this.tell(); return; }
    if (e.kind === 'live') { this.history = tunedIn(this.history, s.id, e); this.syncSoon(); }
    this.playing = {entry: e, episode: ep, urls: this.urls(e, ep), from: o.fromStart || e.kind === 'live' ? 0 : this.history.places[keyOf(s.id, ep?.id ?? e.id)] ?? 0, queue: d && ep ? after(d, ep) : [], channels: o.channels ?? this.playing?.channels ?? []};
    this.write('history', this.history); this.tell();
  }
  /** From "Continue watching": it starts at once. Which episodes follow is known a moment later. */
  async resume(w: Watched) {
    if (!w.episode) { this.play(w.entry); return; }
    if (share(w) < 0.95) { this.play(w.entry, w.episode); const d = await this.details(w.entry), p = this.playing; if (d && p?.episode?.id === w.episode.id) { p.queue = after(d, w.episode); this.tell(); } return; }
    const d = await this.details(w.entry), n = d && after(d, w.episode)[0];
    if (d && n) this.play(w.entry, n, d);
  }
  next() { const p = this.playing, n = p?.queue[0]; if (!p || !n) { this.stop(); return; } this.play(p.entry, n, {episodes: [p.episode!, ...p.queue]}); }
  zap(by: number) { const p = this.playing; if (!p || p.channels.length < 2) return; const i = p.channels.findIndex(x => x.id === p.entry.id); this.play(p.channels[(i + by + p.channels.length) % p.channels.length]); }
  lastChannel = (): Entry | undefined => { const s = this.current?.id + '/'; return this.history.channels.filter(k => k.startsWith(s)).map(k => this.shelves.byId.get(k.slice(s.length))).find(e => e && e.id !== this.playing?.entry.id); };
  /** How far something got. [p] is told along: when this comes, another episode may already be playing. */
  report(p: Playing, at: number, length: number) {
    const s = this.current;
    if (!s || length <= 0) return;
    const h = stopped(this.history, s.id, p.entry, p.episode, at, length, now());
    if (h !== this.history) { this.history = h; this.write('history', h); this.syncSoon(); }
    if (s.id !== 'demo') { const f = this.free.watched(p.entry, p.episode, at, length); if (f !== this.free) { this.free = f; this.write('free', f.used); } }
  }
  stop() { this.playing = undefined; this.tell(); }

  // MARK: favourites
  isFavourite = (e: Entry) => !!this.current && this.history.favourites.includes(keyOf(this.current.id, e.id));
  favourite(e: Entry) { if (this.current) { this.keepHistory(toggleFavourite(this.history, this.current.id, e)); this.syncSoon(); } }
  private mine(keys: string[]): Entry[] { const s = this.current?.id + '/'; return keys.filter(k => k.startsWith(s)).map(k => this.shelves.byId.get(k.slice(s.length))).filter((e): e is Entry => !!e); }
  favourites = (k?: Kind) => this.mine(this.history.favourites).filter(e => !k || e.kind === k);
  recent = () => this.mine(this.history.channels);
  watching = (): Watched[] => {
    const s = this.current; if (!s) return [];
    const out = this.history.watched.filter(w => w.source === s.id && this.shelves.byId.has(w.entry.id));
    const have = new Set(out.map(w => w.entry.id)), prefix = s.id + '/';
    for (const [key, secs] of Object.entries(this.history.places)) {
      if (!key.startsWith(prefix)) continue;
      const id = key.slice(prefix.length), at = Math.floor((this.history.stamps[key] ?? 0) / 1000), m = this.shelves.byId.get(id);
      if (m && m.kind === 'movie') { if (!have.has(id)) { out.push({source: s.id, entry: m, seconds: secs, length: 0, at}); have.add(id); } }
      else {
        const sid = this.episodeOwner[id]; if (!sid || have.has(sid)) continue;
        const series = this.shelves.byId.get(sid), ep = this.catalogue.episodes[sid]?.find(e => e.id === id);
        if (series && ep) { out.push({source: s.id, entry: series, episode: ep, seconds: secs, length: ep.seconds ?? 0, at}); have.add(sid); }
      }
    }
    return out.sort((a, b) => b.at - a.at);
  };

  // MARK: profiles & sync
  async loadProfiles() {
    if (!this.canSync) { this.profiles = []; return; }
    try { this.profiles = await account.profiles(); } catch { return; }
    if (this.profile && !this.profiles.some(p => p.id === this.profile)) this.setProfile(undefined);
    this.tell();
  }
  async createProfile(name: string) {
    let ps: Profile[]; try { ps = await account.addProfile(name); } catch { return; }
    this.profiles = ps;
    if (!this.profile) { this.setProfile(ps[ps.length - 1]?.id); void this.sync(); }
    this.tell();
  }
  async renameProfile(id: string, name: string) { try { this.profiles = await account.renameProfile(id, name); this.tell(); } catch { /* ignore */ } }
  async removeProfile(id: string) { let ps: Profile[]; try { ps = await account.removeProfile(id); } catch { return; } this.profiles = ps; if (this.profile === id) this.setProfile(undefined); this.tell(); }
  chooseProfile(id: string) { this.setProfile(id); void this.sync(); this.tell(); }
  private setProfile(id?: string) { this.profile = id; this.write('profile', id ?? null); }
  startSync() { void this.loadProfiles().then(() => this.sync()); }
  syncSoon() { if (this.syncTimer) clearTimeout(this.syncTimer); this.syncTimer = setTimeout(() => void this.sync(), 3000); }
  async sync() {
    if (!this.canSync || !this.profile) return;
    for (const s of this.sources) {
      const fp = sourceFingerprint(s); if (!fp) continue;
      try {
        const reply = await account.sync(this.profile, fp, itemsFor(this.history, s.id)), h = merge(this.history, reply.items, s.id);
        if (h !== this.history) { this.history = h; this.write('history', h); this.tell(); }
      } catch { /* offline etc.: next time */ }
    }
  }
}
export const model = new Model();
export const useModel = () => { useSyncExternalStore(model.listen, model.stamp); return model; };
