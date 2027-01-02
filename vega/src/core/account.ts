import {int, list, num, obj, str} from './read';
import {SyncItem} from './history';

/** The optional sign-in: Pro bought on a phone, or shared by somebody, used on this TV. The same server and rules as the other apps. */
export type Standing = 'active' | 'full' | 'removed' | 'nopro';
export interface Device { id: string; name: string; me: boolean }
export interface AccountState { email: string; limit: number; standing: Standing; devices: Device[]; used: number; plan?: string; invite?: string; /** This email has a purchase of its own. */ bought?: boolean; /** How many screens can still be added here. undefined: this TV may not add any. */ screens?: number }
export interface Profile { id: string; name: string; created: number }
export class AccountError extends Error {
  constructor(readonly code: string) { super(words[code] ?? 'Something went wrong on our side. Try again in a while.'); }
}
const words: Record<string, string> = {
  offline: "Sofalark's sign-in can't be reached. Check your connection and try again.", email: "That doesn't look like an email address.",
  code: "That's not the code. Look for the newest email from Sofalark.", expired: 'That code no longer works. Ask for a new one.', slow: 'That was a lot of tries. Wait an hour and try again.',
  busy: 'Too many people are signing in today. Try again tomorrow; Pro stays on where it is.', mail: "The email couldn't be sent. Check the address and try again.", signedout: 'This TV is no longer signed in.',
  nopro: 'Only the person who has Sofalark Pro can do that.', member: 'Only the person who has Sofalark Pro can do that.', gone: 'That is already off the list.', store: "Amazon can't confirm this purchase right now. Nothing is lost: it is tried again the next time Sofalark opens.", receipt: "Amazon doesn't confirm this purchase. Write to support@sofalark.com if that's wrong.", refunded: 'This purchase was refunded.', linked: 'This purchase is already used with another email.',
  manage: "Changing the devices needs a new code from the buyer's email.",
};
export interface Vault { get(k: string): Promise<string | null>; set(k: string, v: string): Promise<void> }
/** One question to the server: the answer's text and its status. Throws when nothing answers. */
export type Wire = (method: string, address: string, token?: string, body?: string) => Promise<[string, number]>;
const PATIENCE = 30 * 86400_000;

export function stateOf(m: Record<string, unknown>): AccountState | undefined {
  const s = str(m.state), email = str(m.email), limit = int(m.limit);
  if (!s || !['active', 'full', 'removed', 'nopro'].includes(s) || !email || limit === undefined) return undefined;
  const devices = list(m.devices).flatMap(x => { const d = obj(x), id = str(d?.id); return id ? [{id, name: str(d!.name) ?? 'Device', me: d!.me === true}] : []; });
  return {email, limit, standing: s as Standing, devices, used: int(m.used) ?? devices.length, plan: str(m.plan), invite: str(m.invite), bought: m.bought === true, screens: int(m.screens)};
}
function readProfiles(m: Record<string, unknown>): Profile[] {
  return list(m.profiles).flatMap(x => { const id = str(x.id), name = str(x.name); return id && name ? [{id, name, created: num(x.created) ?? 0}] : []; });
}

export class Account {
  private token?: string; private kept?: {at: number; state: AccountState};
  constructor(private readonly base: string, private readonly name: string, private readonly vault: Vault, private readonly wire: Wire, private readonly clock = Date.now) {}
  get state() { return this.kept?.state; }
  async open() {
    try { const v = obj(JSON.parse((await this.vault.get('account')) ?? 'null')), s = v && stateOf(obj(v.state) ?? {}); this.token = v && str(v.token); if (this.token && s) this.kept = {at: int(v!.at) ?? 0, state: s}; } catch { /* as if signed out */ }
  }
  /** Without an answer from the server Pro stays on for a month. A purchase on this TV isn't switched off for the server's silence. */
  allows(bought: boolean): boolean {
    const k = this.kept;
    if (!k) return bought;
    return k.state.standing === 'active' ? bought || this.clock() - k.at < PATIENCE : k.state.standing === 'nopro' && bought;
  }
  /** On every start. Silence and strange answers change nothing. */
  async refresh(proof?: string) { if (this.token) try { await this.ask('GET', 'me'); if (proof && this.state?.bought === false) await this.ask('POST', 'purchase', {amazon: proof}); } catch { /* stays as it was */ } }
  /** Extra screens that were paid for. The same ones may be shown twice; they count once. */
  addScreens = (proof: string) => this.ask('POST', 'screens', {amazon: proof});
  async sendCode(email: string) { await this.call('POST', 'code', {email: email.trim(), v: 2}, false); }
  async signIn(email: string, code: string) {
    const m = await this.call('POST', 'signin', {email: email.trim(), code: code.trim(), device: await this.device(), name: this.name, platform: 'android', v: 2}, false);
    this.token = str(m.token);
    if (!this.token) throw new AccountError('server');
    await this.keep(m);
  }
  useHere = () => this.ask('POST', 'here', {});
  join = () => this.ask('POST', 'members/join', {});
  signOut = () => this.ask('POST', 'signout', {});

  // profiles & sync
  profiles = async (): Promise<Profile[]> => readProfiles(await this.call('GET', 'profiles'));
  addProfile = async (name: string): Promise<Profile[]> => readProfiles(await this.call('POST', 'profiles', {name}));
  renameProfile = async (id: string, name: string): Promise<Profile[]> => readProfiles(await this.call('POST', 'profiles/rename', {id, name}));
  removeProfile = async (id: string): Promise<Profile[]> => readProfiles(await this.call('POST', 'profiles/remove', {id}));
  /** Push this TV's changed items for one profile and source (the source as its fingerprint) and get the recent items back. */
  async sync(profile: string, source: string, items: SyncItem[]): Promise<{items: SyncItem[]; more: boolean}> {
    const m = await this.call('POST', 'sync', {profile, source, items});
    return {items: list(m.items).flatMap(x => { const item = str(x.item); return item ? [{item, fav: x.fav === true, place: num(x.place) ?? 0, done: x.done === true, kind: str(x.kind) ?? '', seen: num(x.seen) ?? 0, at: num(x.at) ?? 0}] : []; }), more: m.more === true};
  }

  /** Made once on this TV, and of no use to anybody else. */
  private async device(): Promise<string> {
    const has = await this.vault.get('device');
    if (has) return has;
    let id = ''; while (id.length < 32) id += Math.floor(Math.random() * 16).toString(16);
    await this.vault.set('device', id);
    return id;
  }
  private async ask(method: string, path: string, body?: object) { await this.keep(await this.call(method, path, body)); }
  private async keep(m: Record<string, unknown>) {
    const s = stateOf(m);
    if (!s) { if (m.state === 'signedout') await this.forget(); return; }
    const {token: _, ...state} = m;
    this.kept = {at: this.clock(), state: s};
    await this.vault.set('account', JSON.stringify({token: this.token, at: this.kept.at, state}));
  }
  private async forget() { this.token = undefined; this.kept = undefined; await this.vault.set('account', 'null'); }
  private async call(method: string, path: string, body?: object, signed = true): Promise<Record<string, unknown>> {
    if (signed && !this.token) throw new AccountError('signedout');
    let m: Record<string, unknown> | undefined, status = 0;
    // Only the server's own words count: a Wi-Fi's login page must not sign anybody out.
    try { const [text, n] = await this.wire(method, `${this.base}/v1/${path}`, signed ? this.token : undefined, body && JSON.stringify(body)); status = n; m = obj(JSON.parse(text)); } catch { throw new AccountError('offline'); }
    if (!m) throw new AccountError('offline');
    if (status >= 200 && status < 300) return m;
    const e = str(m.error);
    if (!e) throw new AccountError('offline');
    if (e === 'signedout' && signed) await this.forget();
    throw new AccountError(e);
  }
}
