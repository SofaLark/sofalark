import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { fakeApple, startServer } from "./world.js";

let apple, w, buys = 5000;
const next = () => String(++buys);
let people = 0;
const someone = () => `prof${++people}@example.com`;

/** A buyer, signed in with Pro on one phone. */
async function buyer(email = someone()) {
  const d = w.phone("Buyer's iPhone"), s = await w.signin(email, d);
  const r = await w.post("/v1/purchase", { receipt: apple.buy(next()) }, s.token);
  assert.equal(r.state, "active", JSON.stringify(r));
  return { email, token: s.token, d };
}

before(async () => { apple = fakeApple(); w = await startServer(apple, { mails: "100000" }); });
after(() => w?.stop());

test("profiles need Pro", async () => {
  const s = await w.signin(someone(), w.phone()); // signed in, no purchase
  assert.equal((await w.raw("/v1/profiles", { token: s.token })).status, 403);
  assert.equal((await w.post("/v1/profiles", { name: "Owen" }, s.token)).status, 403);
});

test("create, list, rename, remove", async () => {
  const b = await buyer();
  assert.deepEqual((await w.raw("/v1/profiles", { token: b.token })).profiles, []);
  const a = await w.post("/v1/profiles", { name: "  Owen " }, b.token);
  assert.equal(a.profiles.length, 1); assert.equal(a.profiles[0].name, "Owen"); // trimmed
  const kids = await w.post("/v1/profiles", { name: "Kids" }, b.token);
  assert.equal(kids.profiles.length, 2);
  const r = await w.post("/v1/profiles/rename", { id: a.id, name: "Owen H" }, b.token);
  assert.equal(r.profiles.find((p) => p.id === a.id).name, "Owen H");
  // bad names
  assert.equal((await w.post("/v1/profiles", { name: "   " }, b.token)).status, 400);
  assert.equal((await w.post("/v1/profiles", { name: "x".repeat(41) }, b.token)).status, 400);
  // remove one, the other stays
  const rm = await w.post("/v1/profiles/remove", { id: a.id }, b.token);
  assert.equal(rm.profiles.length, 1); assert.equal(rm.profiles[0].name, "Kids");
  assert.equal((await w.post("/v1/profiles/remove", { id: "nope" }, b.token)).status, 404);
  assert.equal((await w.post("/v1/profiles/rename", { id: "nope", name: "X" }, b.token)).status, 404);
});

test("capped at MOST_PROFILES", async () => {
  const b = await buyer();
  for (let i = 0; i < 8; i++) assert.equal((await w.post("/v1/profiles", { name: `P${i}` }, b.token)).profiles.length, i + 1);
  assert.equal((await w.post("/v1/profiles", { name: "too many" }, b.token)).status, 409);
});

test("profiles are shared across the household, hidden from strangers", async () => {
  const b = await buyer();
  await w.post("/v1/profiles", { name: "Owen" }, b.token);
  // another of the buyer's own devices sees the same profile
  const pad = await w.signin(b.email, w.phone("iPad"));
  assert.equal((await w.raw("/v1/profiles", { token: pad.token })).profiles.length, 1);
  // a shared member signs in and sees the household profiles
  const friend = someone();
  await w.post("/v1/members/add", { email: friend }, b.token);
  const f = await w.signin(friend, w.phone("Friend phone"));
  const fp = await w.raw("/v1/profiles", { token: f.token });
  assert.equal(fp.profiles.length, 1); assert.equal(fp.profiles[0].name, "Owen");
  // an unrelated account with no Pro gets nothing
  const stranger = await w.signin(someone(), w.phone());
  assert.equal((await w.raw("/v1/profiles", { token: stranger.token })).status, 403);
});

test("a profile belongs to its plan: one household can't rename another's", async () => {
  const one = await buyer(), two = await buyer();
  const p = await w.post("/v1/profiles", { name: "Mine" }, one.token);
  assert.equal((await w.post("/v1/profiles/rename", { id: p.id, name: "Hacked" }, two.token)).status, 404);
  assert.equal((await w.post("/v1/profiles/remove", { id: p.id }, two.token)).status, 404);
  assert.equal((await w.raw("/v1/profiles", { token: one.token })).profiles[0].name, "Mine");
});
