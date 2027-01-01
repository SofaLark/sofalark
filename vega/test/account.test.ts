import test from 'node:test';
import assert from 'node:assert/strict';
import {Account, AccountError, Wire} from '../src/core/account';

const world = (answer: (path: string, token?: string) => [object | string, number]) => {
  const kept: Record<string, string> = {}, asked: string[] = []; let now = 1e12;
  const vault = {get: async (k: string) => kept[k] ?? null, set: async (k: string, v: string) => { kept[k] = v; }};
  const wire: Wire = async (_, a, t) => { const p = a.split('/v1/')[1]; asked.push(p); const [b, s] = answer(p, t); return [typeof b === 'string' ? b : JSON.stringify(b), s]; };
  return {kept, asked, vault, make: () => new Account('https://x', 'Fire TV', vault, wire, () => now), later: (d: number) => { now += d * 86400_000; }};
};
const on = {state: 'active', email: 'o•••n@example.com', limit: 5, used: 2, devices: [{id: 'a', name: 'Fire TV', me: true}]};

test('signing in turns Pro on, and it is remembered', async () => {
  const w = world(p => [p === 'signin' ? {...on, token: 't1'} : on, 200]), a = w.make();
  assert.equal(a.allows(false), false);
  await a.signIn(' o@example.com ', '123456');
  assert.equal(a.allows(false), true);
  const b = w.make(); await b.open();
  assert.equal(b.allows(false), true); assert.equal(b.state?.used, 2);
  assert.ok(!('token' in JSON.parse(w.kept.account).state));
});
test('silence changes nothing for a month; a purchase here stays on', async () => {
  let dead = false; const w = world(p => { if (dead) throw new Error('no net'); return [p === 'signin' ? {...on, token: 't1'} : on, 200]; }), a = w.make();
  await a.signIn('o@example.com', '1'); dead = true;
  w.later(29); await a.refresh(); assert.equal(a.allows(false), true);
  w.later(2); assert.equal(a.allows(false), false); assert.equal(a.allows(true), true);
});
test("a Wi-Fi's login page signs nobody out, the server's own word does", async () => {
  let body: [object | string, number] = [{...on, token: 't1'}, 200]; const w = world(() => body), a = w.make();
  await a.signIn('o@example.com', '1');
  body = ['<html>Log in to the Wi-Fi</html>', 401]; await a.refresh(); assert.ok(a.state);
  body = [{error: 'signedout'}, 401]; await a.refresh(); assert.equal(a.state, undefined); assert.equal(a.allows(false), false);
});
test('places taken, place given away, wrong code', async () => {
  let body: [object, number] = [{...on, state: 'full', token: 't1'}, 200]; const w = world(() => body), a = w.make();
  await a.signIn('o@example.com', '1'); assert.equal(a.allows(true), false);
  body = [on, 200]; await a.useHere(); assert.equal(a.allows(false), true);
  body = [{error: 'code'}, 400]; await assert.rejects(a.signIn('o@example.com', '9'), (e: AccountError) => /not the code/.test(e.message));
});
test('extra screens: how many can still be added, and they are shown to the server as Amazon knows them', async () => {
  const sent: string[] = [], w = world(() => ['', 200]), pro = {...on, bought: true}, a = new Account('https://x', 'TV', w.vault, async (_, p, _t, b) => { if (b) sent.push(b); return [JSON.stringify(p.endsWith('signin') ? {...pro, token: 't1', screens: 5} : {...pro, limit: 7, screens: 3}), 200]; });
  await a.signIn('o@example.com', '1'); assert.equal(a.state?.screens, 5);
  await a.addScreens('user|receipt'); assert.equal(a.state?.limit, 7); assert.equal(a.state?.screens, 3); assert.equal(sent.at(-1), '{"amazon":"user|receipt"}');
});
