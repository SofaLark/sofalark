import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { fakeApple, startServer } from "./world.js";

let apple, w, buys = 7000;
const next = () => String(++buys);
let people = 0;
const someone = () => `sync${++people}@example.com`;

async function buyer(email = someone()) {
  const s = await w.signin(email, w.phone("iPhone"));
  const r = await w.post("/v1/purchase", { receipt: apple.buy(next()) }, s.token);
  assert.equal(r.state, "active", JSON.stringify(r));
  return { email, token: s.token };
}
async function profile(token, name = "Owen") {
  const r = await w.post("/v1/profiles", { name }, token);
  return r.id;
}
const sync = (token, profile, source, items = [], extra = {}) => w.post("/v1/sync", { profile, source, items, ...extra }, token);

before(async () => { apple = fakeApple(); w = await startServer(apple, { mails: "100000" }); });
after(() => w?.stop());

test("sync needs Pro and a real profile", async () => {
  const free = await w.signin(someone(), w.phone());
  assert.equal((await sync(free.token, "p", "src")).status, 403);
  const b = await buyer();
  assert.equal((await sync(b.token, "no-such-profile", "src")).status, 404);
});

test("push items and get them back", async () => {
  const b = await buyer(), p = await profile(b.token);
  const r = await sync(b.token, p, "fp1", [
    { item: "m1", fav: true, place: 120, length: 6000, kind: "movie", seen: 10, at: 10 },
    { item: "c9", fav: true, kind: "live", seen: 5, at: 5 },
  ]);
  assert.equal(r.items.length, 2);
  const m1 = r.items.find((x) => x.item === "m1");
  assert.equal(m1.fav, true); assert.equal(m1.place, 120); assert.equal(m1.kind, "movie");
});

test("last-writer-wins by at", async () => {
  const b = await buyer(), p = await profile(b.token);
  await sync(b.token, p, "fp", [{ item: "m1", place: 100, at: 100 }]);
  // an older write must not overwrite
  let r = await sync(b.token, p, "fp", [{ item: "m1", place: 50, at: 50 }]);
  assert.equal(r.items.find((x) => x.item === "m1").place, 100);
  // a newer write wins
  r = await sync(b.token, p, "fp", [{ item: "m1", place: 200, at: 200 }]);
  assert.equal(r.items.find((x) => x.item === "m1").place, 200);
});

test("unfavourite propagates as a tombstone", async () => {
  const b = await buyer(), p = await profile(b.token);
  await sync(b.token, p, "fp", [{ item: "m1", fav: true, at: 10 }]);
  const r = await sync(b.token, p, "fp", [{ item: "m1", fav: false, at: 20 }]);
  assert.equal(r.items.find((x) => x.item === "m1").fav, false);
});

test("two devices on one profile converge; sources stay separate", async () => {
  const b = await buyer(), p = await profile(b.token);
  const two = await w.signin(b.email, w.phone("iPad"));
  // device one watches a movie on source A
  await sync(b.token, p, "A", [{ item: "m1", place: 300, length: 6000, kind: "movie", seen: 1, at: 1 }]);
  // device two, same profile, pulls and sees it, then adds its own on source A and a channel on source B
  let r2 = await sync(two.token, p, "A", [{ item: "s7", episode: '{"season":1,"number":3}', place: 90, kind: "series", seen: 2, at: 2 }]);
  assert.ok(r2.items.find((x) => x.item === "m1"), "device two sees device one's movie");
  assert.ok(r2.items.find((x) => x.item === "s7" && x.episode));
  await sync(two.token, p, "B", [{ item: "c1", fav: true, kind: "live", at: 3 }]);
  // device one re-syncs source A and now sees both titles; source B is its own namespace
  const r1 = await sync(b.token, p, "A", []);
  assert.equal(r1.items.length, 2);
  const rb = await sync(b.token, p, "B", []);
  assert.equal(rb.items.length, 1); assert.equal(rb.items[0].item, "c1");
});

test("another profile and another plan can't see a profile's history", async () => {
  const b = await buyer(), p = await profile(b.token, "Owen"), kids = await profile(b.token, "Kids");
  await sync(b.token, p, "A", [{ item: "m1", fav: true, at: 1 }]);
  assert.equal((await sync(b.token, kids, "A", [])).items.length, 0, "a sibling profile is empty");
  const other = await buyer();
  assert.equal((await sync(other.token, p, "A", [])).status, 404, "another plan can't touch this profile");
});

test("a batch over 500 items is refused", async () => {
  const b = await buyer(), p = await profile(b.token);
  const many = Array.from({ length: 501 }, (_, i) => ({ item: `m${i}`, at: i + 1 }));
  assert.equal((await sync(b.token, p, "A", many)).status, 413);
});
