import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { fakeApple, startServer } from "./world.js";

const HOUR = 3_600_000;
let apple, w, buys = 1000;
const next = () => String(++buys);
let people = 0;
const someone = () => `owner${++people}@example.com`;
/** A buyer, signed in with Pro on one phone. */
async function buyer(email = someone()) {
  const d = w.phone("Buyer's iPhone"), n = next(), receipt = apple.buy(n), s = await w.signin(email, d);
  const r = await w.post("/v1/purchase", { receipt }, s.token);
  assert.equal(r.state, "active", JSON.stringify(r));
  return { ...r, email, d, n, receipt, token: s.token };
}
before(async () => { apple = fakeApple(); w = await startServer(apple, { mails: "100000" }); });
after(() => w?.stop());

test("sign in, buy, and share with a friend: 2 of 5 places", async () => {
  const b = await buyer();
  assert.equal(b.owner, true); assert.equal(b.devices.length, 1); assert.equal(b.devices[0].me, true);
  assert.match((await w.raw("/v1/me", { token: b.token })).email, /^o•••\d@example\.com$/);
  const f = await w.signin("  " + b.email.toUpperCase() + " ", w.phone("Sam's iPhone"));
  assert.equal(f.state, "active"); assert.equal(f.owner, false); assert.equal(f.manage, false); assert.equal(f.devices.length, 2);
  assert.ok(!JSON.stringify(f).includes("device-0"), "device ids are never shown");
});

test("never more than five, even when many phones come at the same moment", async () => {
  const b = await buyer(), tokens = [];
  for (let i = 0; i < 8; i++) {
    // signed in while nothing is counted yet: free the places again and let all of them ask at once
    const s = await w.signin(b.email, w.phone(`Phone ${i}`)); assert.equal(s.status, 200); tokens.push(s.token); await w.skip(HOUR);
  }
  await w.db.prepare("DELETE FROM seats WHERE account = (SELECT id FROM accounts WHERE email = ?)").bind(b.email).run();
  const r = await Promise.all([b.token, ...tokens].map((t) => w.raw("/v1/me", { token: t })));
  assert.equal(r.filter((x) => x.state === "active").length, 5); assert.equal(r.filter((x) => x.state === "full").length, 4);
});

test("when a place frees up, a waiting phone gets it by itself", async () => {
  const b = await buyer(), f = [];
  for (let i = 0; i < 5; i++) { f.push(await w.signin(b.email, w.phone(`F${i}`))); await w.skip(HOUR); }
  assert.equal(f[4].state, "full");
  const me = await w.raw("/v1/me", { token: b.token });
  const gone = await w.post("/v1/devices/remove", { id: me.devices.find((d) => d.name === "F0").id }, b.token);
  assert.equal(gone.devices.length, 4);
  assert.equal((await w.raw("/v1/me", { token: f[4].token })).state, "active");
  assert.equal((await w.raw("/v1/me", { token: f[0].token })).status, 401, "the removed friend is signed out");
});

test("a friend can't change the list or delete the sign-in, not even with a sign-in code", async () => {
  const b = await buyer(), f = await w.signin(b.email, w.phone("Friend")), other = f.devices.find((d) => !d.me).id;
  assert.equal((await w.post("/v1/devices/remove", { id: other }, f.token)).error, "manage");
  assert.equal((await w.post("/v1/devices/rename", { id: other, name: "x" }, f.token)).error, "manage");
  assert.equal((await w.post("/v1/delete", {}, f.token)).error, "manage");
  await w.post("/v1/code", { email: b.email }); // a sign-in code is no use for managing
  assert.equal((await w.post("/v1/manage", { code: await w.code(b.email) }, f.token)).status, 403);
  await w.post("/v1/manage/code", {}, f.token);
  const m = await w.last(b.email); assert.match(m.text, /don't read it out/);
  assert.equal((await w.post("/v1/signin", { email: b.email, code: await w.code(b.email), ...w.phone() })).status, 403, "and the other way round");
  await w.post("/v1/manage/code", {}, f.token);
  const ok = await w.post("/v1/manage", { code: await w.code(b.email) }, f.token);
  assert.equal(ok.manage, true);
  await w.skip(16 * 60_000);
  assert.equal((await w.post("/v1/devices/remove", { id: other }, f.token)).error, "manage", "only for 15 minutes");
});

test("anyone can leave; leaving frees the place and ends the sign-in", async () => {
  const b = await buyer(), f = await w.signin(b.email, w.phone("Friend"));
  assert.equal((await w.post("/v1/devices/remove", { id: f.devices.find((d) => d.me).id }, f.token)).state, "signedout");
  assert.equal((await w.raw("/v1/me", { token: f.token })).status, 401);
  const g = await w.signin(b.email, w.phone("G"));
  assert.equal((await w.post("/v1/signout", {}, g.token)).state, "signedout");
  assert.equal((await w.raw("/v1/me", { token: b.token })).devices.length, 1);
});

test("the buyer's other phones join with the receipt alone; a removed one doesn't sneak back", async () => {
  const b = await buyer(), d = w.phone("Buyer's second");
  const j = await w.post("/v1/join", { receipt: b.receipt, ...d });
  assert.equal(j.state, "active"); assert.equal(j.owner, true); assert.equal(j.devices.length, 2);
  await w.post("/v1/devices/remove", { id: j.devices.find((x) => x.me).id }, b.token);
  assert.equal((await w.raw("/v1/me", { token: j.token })).state, "removed");
  const again = await w.post("/v1/join", { receipt: b.receipt, ...d });
  assert.equal(again.state, "removed"); assert.equal(again.devices.length, 1);
  assert.equal((await w.post("/v1/here", {}, again.token)).state, "active");
  assert.equal((await w.post("/v1/join", { receipt: apple.buy(next()), ...w.phone() })).error, "notlinked");
});

test("a purchase belongs to one email; moving it is a choice and takes it from the old one", async () => {
  const b = await buyer(), f = await w.signin(b.email, w.phone("Friend")), s = await w.signin(someone(), w.phone("New"));
  assert.equal(s.state, "nopro");
  const no = await w.post("/v1/purchase", { receipt: b.receipt }, s.token);
  assert.equal(no.error, "linked"); assert.match(no.email, /•••/);
  assert.equal((await w.post("/v1/purchase", { receipt: b.receipt, move: true }, s.token)).state, "active");
  const old = await w.raw("/v1/me", { token: b.token });
  assert.equal(old.state, "nopro"); assert.equal(old.owner, false);
  assert.equal((await w.raw("/v1/me", { token: f.token })).state, "nopro", "so there are never two sets of five");
});

test("refunds turn Pro off everywhere, and an old receipt doesn't bring it back", async () => {
  const b = await buyer();
  assert.equal((await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", b.n) })).status, 200);
  assert.equal((await w.raw("/v1/me", { token: b.token })).state, "nopro");
  assert.equal((await w.post("/v1/purchase", { receipt: b.receipt }, b.token)).error, "refunded");
  assert.equal((await w.post("/v1/join", { receipt: b.receipt, ...w.phone() })).error, "notlinked");
  await w.post("/v1/delete", {}, b.token);
  const again = await w.signin(b.email, w.phone());
  assert.equal((await w.post("/v1/purchase", { receipt: b.receipt }, again.token)).error, "refunded", "nor after deleting the account");
  await w.post("/v1/apple", { signedPayload: apple.notice("REFUND_REVERSED", b.n) });
  assert.equal((await w.post("/v1/purchase", { receipt: b.receipt }, again.token)).state, "active");
  const n = next(), old = apple.buy(n); // refunded before it was ever linked
  await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", n) });
  assert.equal((await w.post("/v1/purchase", { receipt: old }, (await w.signin(someone(), w.phone())).token)).error, "refunded");
  assert.equal((await w.post("/v1/apple", { signedPayload: "a.b.c" })).status, 400);
});

test("only a real receipt for Sofalark Pro counts", async () => {
  const s = await w.signin(someone(), w.phone()), t = (receipt) => w.post("/v1/purchase", { receipt }, s.token), n = next();
  const [h, p, sig] = apple.buy(n).split("."), body = JSON.parse(Buffer.from(p, "base64url"));
  const stranger = fakeApple({ cn: "Stranger" }), noLeaf = fakeApple({ leafOid: "1.2.840.113635.100.6.11.9" });
  const bad = {
    "changed after signing": [h, Buffer.from(JSON.stringify({ ...body, originalTransactionId: "5" })).toString("base64url"), sig].join("."),
    "somebody else's root": stranger.buy(n),
    "our root pasted under a stranger's chain": stranger.seal(body, { x5c: [stranger.leaf, stranger.middle, apple.root] }),
    "signed by the wrong key": stranger.seal(body, { x5c: [apple.leaf, apple.middle, apple.root] }),
    "no signature": [Buffer.from('{"alg":"none"}').toString("base64url"), p, ""].join("."),
    "HS256": apple.seal(body, { alg: "HS256" }),
    "leaf used as authority": apple.seal(body, { x5c: [apple.leaf, apple.leaf, apple.root] }),
    "other app": apple.buy(n, { bundleId: "com.other.app" }), "other product": apple.buy(n, { productId: "com.sofalark.app.x" }),
    "shared by family": apple.buy(n, { inAppOwnershipType: "FAMILY_SHARED" }), "Xcode's own test shop": apple.buy(n, { environment: "Xcode" }),
    "from the future": apple.buy(n, { signedDate: Date.now() + 9e10 }), "no date": apple.buy(n, { signedDate: undefined }),
    "a refunded one": apple.buy(n, { revocationDate: 1 }), "empty": "", "number": 5, "list": [], "nothing": undefined, "dots": "..",
  };
  for (const [what, r] of Object.entries(bad)) { const a = await t(r); assert.ok(a.status === 400 || a.error === "refunded", `${what}: ${JSON.stringify(a)}`); }
  assert.equal((await w.raw("/v1/me", { token: s.token })).state, "nopro");
  assert.equal((await t(apple.buy(n, { environment: "Sandbox" }))).state, "active", "Apple's reviewers and TestFlight");
  // The certificates lead to a trusted root but aren't meant for receipts.
  const v = await startServer(noLeaf); const u = await v.signin("a@example.com", v.phone());
  assert.equal((await v.post("/v1/purchase", { receipt: noLeaf.buy(n) }, u.token)).error, "receipt"); await v.stop();
});

test("codes: five tries, ten minutes, once; guessing at the same moment doesn't help", async () => {
  const e = someone(), d = w.phone(), go = (code, ip) => w.post("/v1/signin", { email: e, code, ...d }, undefined, ip);
  await w.post("/v1/code", { email: e }, undefined, "10.9.0.1");
  const right = await w.code(e), wrong = right === "000000" ? "111111" : "000000";
  const many = await Promise.all(Array.from({ length: 12 }, () => go(wrong, "10.9.0.2")));
  assert.equal(many.filter((r) => r.error === "code").length, 5); assert.equal(many.filter((r) => r.error === "expired").length, 7);
  assert.equal((await go(right, "10.9.0.2")).error, "expired", "too late now");
  await w.post("/v1/code", { email: e }, undefined, "10.9.0.1"); const c = await w.code(e);
  const twice = await Promise.all([go(c, "10.9.0.3"), go(c, "10.9.0.3")]);
  assert.equal(twice.filter((r) => r.status === 200).length, 1, "a code works once");
  await w.post("/v1/code", { email: e }, undefined, "10.9.0.1"); const late = await w.code(e); await w.skip(11 * 60_000);
  assert.equal((await go(late, "10.9.0.4")).error, "expired");
  for (const c of [null, 123456, "12345", "1234567", "١٢٣٤٥٦", { a: 1 }]) assert.equal((await go(c, "10.9.0.5")).status, 403);
});

test("abuse is slowed down: per address, per network, and for everybody together", async () => {
  const e = someone(), r = [];
  for (let i = 0; i < 7; i++) r.push((await w.post("/v1/code", { email: e }, undefined, `10.7.0.${i}`)).status);
  assert.deepEqual(r, [200, 200, 200, 200, 200, 429, 429]);
  const n = []; // one home, many addresses of IPv6
  for (let i = 0; i < 22; i++) n.push((await w.post("/v1/code", { email: someone() }, undefined, `2001:db8:1:2:${i}::${i + 1}`)).status);
  assert.equal(n.filter((s) => s === 200).length, 20);
  assert.equal((await w.post("/v1/code", { email: "broken@example.com" }, undefined, "10.7.1.1")).error, "mail");
  const v = await startServer(apple, { mails: "4" }), a = [];
  for (let i = 0; i < 3; i++) a.push((await v.post("/v1/code", { email: `p${i}@example.com` })).error);
  assert.deepEqual(a, [undefined, undefined, "busy"]); await v.stop();
});

test("one network can't use up everybody's emails for the day, and refused tries don't keep the door shut", async () => {
  const v = await startServer(apple, { mails: "10" }), ask = async (email, ip) => (await v.post("/v1/code", { email }, undefined, ip)).status;
  let sent = 0;
  for (let h = 0; h < 4; h++) { for (let i = 0; i < 15; i++) if (await ask(someone(), "10.8.0.1") === 200) sent++; await v.skip(3_700_000); }
  assert.ok(sent <= 6, `${sent} of 10 went to strangers`);
  await v.stop();
  const big = await startServer(apple, { mails: "95" }); let one = 0;
  for (let h = 0; h < 4; h++) { for (let i = 0; i < 15; i++) if ((await big.post("/v1/code", { email: someone() }, undefined, "10.8.0.1")).status === 200) one++; await big.skip(3_700_000); }
  assert.equal(one, 20, "one network, one day"); await big.stop();
  // Those who have an account still get in when strangers used up their share, and a day later so does everybody.
  const k = await startServer(apple, { mails: "10" }), me = someone();
  await k.signin(me, k.phone());
  let n = 0; while (await k.post("/v1/code", { email: someone() }, undefined, `10.9.0.${n}`).then((r) => r.status) === 200) n++;
  assert.equal(n, 5);
  for (let i = 0; i < 30; i++) await k.post("/v1/code", { email: someone() }, undefined, `10.9.1.${i}`);
  assert.equal((await k.post("/v1/code", { email: me }, undefined, "10.9.2.1")).status, 200);
  await k.skip(12 * 3_600_000); for (let i = 0; i < 30; i++) await k.post("/v1/code", { email: someone() }, undefined, `10.9.3.${i}`);
  await k.skip(12 * 3_600_000 + 60_000);
  assert.equal((await k.post("/v1/code", { email: someone() }, undefined, "10.9.4.1")).status, 200); await k.stop();
});

test("nonsense is refused politely", async () => {
  for (const e of ["", "a", "a@b", "a b@c.de", "a@b.c\nBcc: x@y.z", "<a@b.ca>", "a@b.ca,c@d.ca", 5, null, "x".repeat(250) + "@b.ca"])
    assert.equal((await w.post("/v1/code", { email: e }, undefined, "10.8.0.1")).error, "email", String(e));
  for (const b of ["{", "[]", "null", "5"]) assert.equal((await w.post("/v1/code", b, undefined, "10.8.0.1")).status, 400);
  assert.equal((await w.raw("/v1/me")).status, 401); assert.equal((await w.raw("/v1/me", { token: "0".repeat(64) })).status, 401);
  for (const p of ["/v1/nothing", "/constructor", "/v1/code"]) assert.equal((await w.raw(p)).status, 404);
  assert.equal((await w.post("/v1/code", "x".repeat(200_000), undefined, "10.8.0.1")).status, 413);
  const s = await w.signin(someone(), { ...w.phone(), name: "\u0000" + "n".repeat(500), platform: "toaster" });
  assert.equal(s.state, "nopro"); assert.equal((await w.post("/v1/devices/remove", { id: "x' OR 1=1" }, s.token)).error, "gone");
});

test("phones with the same name can be told apart", async () => {
  const b = await buyer(), names = async () => (await w.raw("/v1/me", { token: b.token })).devices.map((d) => d.name);
  for (let i = 0; i < 3; i++) await w.signin(b.email, w.phone("iPhone"));
  assert.deepEqual(await names(), ["Buyer's iPhone", "iPhone", "iPhone (2)", "iPhone (3)"]);
});

test("another account's devices are out of reach", async () => {
  const a = await buyer(), b = await buyer();
  assert.equal((await w.post("/v1/devices/remove", { id: b.devices[0].id }, a.token)).error, "gone");
  assert.equal((await w.raw("/v1/me", { token: b.token })).state, "active");
});

test("deleting removes the email, devices and sign-ins; the purchase can start again", async () => {
  const b = await buyer(), f = await w.signin(b.email, w.phone("F"));
  assert.equal((await w.post("/v1/delete", {}, b.token)).state, "signedout");
  for (const t of [b.token, f.token]) assert.equal((await w.raw("/v1/me", { token: t })).status, 401);
  const all = await w.db.batch(["accounts", "sessions", "seats", "codes", "purchases"].map((t) => w.db.prepare(`SELECT * FROM ${t}`)));
  const text = JSON.stringify(all.map((x) => x.results)); assert.ok(!text.includes(b.email)); assert.ok(!text.includes(`"${b.n}"`)); assert.ok(!text.includes(b.d.device));
  const s = await w.signin(b.email, w.phone());
  assert.equal((await w.post("/v1/purchase", { receipt: b.receipt }, s.token)).devices.length, 1);
});

test("at night: sign-ins without Pro go after a month, buyers stay", async () => {
  const e = someone(), s = await w.signin(e, w.phone()), b = await buyer();
  await w.night(); assert.equal((await w.raw("/v1/me", { token: s.token })).status, 200);
  await w.skip(31 * 24 * HOUR); await w.night();
  assert.equal((await w.raw("/v1/me", { token: s.token })).status, 401); assert.equal((await w.raw("/v1/me", { token: b.token })).state, "active");
  assert.equal((await w.db.prepare("SELECT count(*) AS n FROM hits").first()).n, 0);
});

test("nothing secret is kept readable", async () => {
  const e = someone(); await w.post("/v1/code", { email: e }, undefined, "10.6.0.1"); const c = await w.code(e), b = await buyer();
  const all = await w.db.batch(["accounts", "sessions", "seats", "codes", "purchases", "hits"].map((t) => w.db.prepare(`SELECT * FROM ${t}`)));
  const text = JSON.stringify(all.map((x) => x.results));
  assert.ok(!text.includes(`"${c}"`)); assert.ok(!text.includes(b.token)); assert.ok(!text.includes("10.6.0.1"));
});

test("the stores' reviewers: a code that stays, Pro on, no email, and always room for one more", async () => {
  const REVIEW = "review@sofalark.com", before = (await w.mail()).length;
  // Without the secret it is an address like any other, with nothing behind it.
  const plain = await w.signin(REVIEW, w.phone()); assert.equal(plain.state, "nopro"); assert.equal((await w.mail()).length, before + 1);

  const v = await startServer(apple, { review: "246810" });
  try {
    const go = (code, d, ip) => v.post("/v1/signin", { email: " Review@Sofalark.com", code, ...d }, undefined, ip);
    assert.equal((await v.post("/v1/code", { email: REVIEW })).status, 200); assert.equal((await v.mail()).length, 0);
    for (const bad of ["246811", "", null, 246810, ["246810"]]) assert.equal((await go(bad, v.phone())).status, 403);
    const phones = [];
    for (let i = 0; i < 8; i++) { const s = await go("246810", v.phone(), `10.9.0.${i}`); assert.equal(s.state, "active", `phone ${i}`); assert.ok(s.devices.length <= 5); phones.push(s); await v.skip(HOUR); }
    // Their "delete the sign-in" works too, and the next one can start again.
    const s = phones.at(-1);
    assert.equal((await v.post("/v1/delete", {}, s.token)).error, "manage");
    assert.equal((await v.post("/v1/manage/code", {}, s.token)).status, 200); assert.equal((await v.post("/v1/manage", { code: "246810" }, s.token)).manage, true);
    assert.equal((await v.post("/v1/delete", {}, s.token)).state, "signedout");
    assert.equal((await go("246810", v.phone())).state, "active");
    await v.skip(40 * 24 * HOUR); await v.night(); assert.equal((await go("246810", v.phone())).state, "active");
    // The code opens nobody else's account, and guessing is slow, also from many places.
    const b = await v.signin("owner@example.com", v.phone()); assert.equal(b.state, "nopro");
    await v.post("/v1/code", { email: "owner@example.com" }, undefined, "10.9.1.1");
    if (await v.code("owner@example.com") !== "246810") assert.equal((await v.post("/v1/signin", { email: "owner@example.com", code: "246810", ...v.phone() })).status, 403);
    let refused = 0; for (let i = 0; i < 60; i++) if ((await go("111111", v.phone(), `10.9.2.${i}`)).status === 429) refused++;
    assert.ok(refused >= 15, String(refused));
    assert.ok(!JSON.stringify((await v.db.batch(["accounts", "sessions", "codes", "purchases"].map((t) => v.db.prepare(`SELECT * FROM ${t}`)))).map((x) => x.results)).includes("246810"));
  } finally { await v.stop(); }
});

test("testers: one code for all, a place of their own for each, and an end to it", async () => {
  const DAY = 24 * HOUR, T = "testers@sofalark.com", v = await startServer(apple, { testers: { code: "135790", until: new Date(Date.now() + 60 * DAY).toISOString().slice(0, 10) } });
  try {
    let ip = 0; const go = (d, code = "135790") => v.post("/v1/signin", { email: T, code, ...d }, undefined, `10.20.${++ip >> 8}.${ip & 255}`);
    assert.equal((await v.post("/v1/code", { email: T })).status, 200); assert.equal((await v.mail()).length, 0);
    assert.equal((await go(v.phone(), "135791")).error, "code");
    const all = [], phones = [];
    for (let i = 0; i < 40; i++) { const d = v.phone(`Phone ${i}`), s = await go(d); assert.equal(s.state, "active", `phone ${i}: ${JSON.stringify(s)}`); assert.equal(s.devices.length, 1); all.push(s); phones.push(d); if (i % 20 === 19) await v.skip(HOUR); }
    assert.equal((await go(v.phone())).error, "busy"); // the code got around
    const again = await go(phones[3]); assert.equal(again.state, "active"); assert.equal(again.devices.length, 1); // reinstalled
    // Nobody can touch anybody else, also not with the code.
    assert.equal((await v.post("/v1/devices/remove", { id: all[1].devices[0].id }, all[0].token)).error, "gone");
    assert.equal((await v.post("/v1/manage/code", {}, all[0].token)).status, 200); assert.equal((await v.post("/v1/manage", { code: "135790" }, all[0].token)).manage, true);
    assert.equal((await v.post("/v1/delete", {}, all[0].token)).state, "signedout"); assert.equal((await v.raw("/v1/me", { token: all[1].token })).state, "active");
    assert.equal((await go(v.phone())).state, "active"); assert.equal((await v.mail()).length, 0);
    // Signing in as one of the made-up addresses gives nobody that account.
    const mine = (await v.db.prepare("SELECT email FROM accounts LIMIT 1").first()).email;
    assert.equal((await v.post("/v1/signin", { email: mine, code: "135790", ...phones[5] }, undefined, "10.21.0.1")).devices.length, 1);
    // A buyer keeps Pro when the test is over; testers don't, and their accounts go.
    const b = await v.signin("real@example.com", v.phone()); assert.equal((await v.post("/v1/purchase", { receipt: apple.buy("777001") }, b.token)).state, "active");
    await v.night(); assert.equal((await v.raw("/v1/me", { token: all[1].token })).state, "active");
    await v.skip(61 * DAY);
    assert.equal((await v.raw("/v1/me", { token: all[1].token })).state, "nopro"); assert.equal((await go(v.phone())).error, "expired");
    await v.night(); assert.equal((await v.raw("/v1/me", { token: all[1].token })).status, 401); assert.equal((await v.raw("/v1/me", { token: b.token })).state, "active");
    assert.equal((await v.db.prepare("SELECT count(*) AS n FROM accounts").first()).n, 1);
  } finally { await v.stop(); }
  // Without the secret there is no such login.
  assert.equal((await w.post("/v1/signin", { email: T, code: "135790", ...w.phone() }, undefined, "10.22.0.1")).status, 403);
});

// ---- sharing by email, since version 1.4 of the app ----

/** A buyer with the new app. */
async function host(email = someone()) {
  const d = w.phone("Buyer's iPhone"), n = next(), receipt = apple.buy(n), s = await w.signin(email, d, 2);
  const r = await w.post("/v1/purchase", { receipt }, s.token); assert.equal(r.state, "active");
  return { ...r, email, d, n, receipt, token: s.token, me: () => w.raw("/v1/me", { token: s.token }), do: (p, b) => w.post("/v1/" + p, b, s.token) };
}
const who = async (h, email) => (await h.me()).members.find((m) => m.email === email);

test("testers in the app with sharing by email: Pro, a list of their own, and it ends with the test", async () => {
  const DAY = 24 * HOUR, T = "testers@sofalark.com", v = await startServer(apple, { testers: { code: "135790", until: new Date(Date.now() + 60 * DAY).toISOString().slice(0, 10) } });
  try {
    const go = (d, i, n) => v.post("/v1/signin", { email: T, code: "135790", v: n, ...d }, undefined, `10.40.0.${i}`);
    assert.equal((await v.post("/v1/code", { email: T, v: 2 })).status, 200); assert.equal((await v.mail()).length, 0);
    const phones = [], all = [];
    for (let i = 0; i < 18; i++) { phones.push(v.phone(`Phone ${i}`)); const s = await go(phones[i], i + 1, 2); assert.equal(s.state, "active", `phone ${i}: ${JSON.stringify(s)}`); assert.equal(s.devices.length, 1); assert.equal(s.used, 1); all.push(s); }
    // Signed in with the app before, then updated: still Pro.
    const old = v.phone("Old app"), o = await go(old, 30); assert.equal(o.state, "active");
    assert.equal((await v.raw("/v1/me", { token: o.token })).state, "active");
    assert.equal((await go(old, 31, 2)).state, "active");
    // Trying out the sharing works, and is over with the test as well.
    const f = "friend.of.tester@example.com"; const a = await v.post("/v1/members/add", { email: f }, all[0].token); assert.equal(a.status, 200); assert.equal(a.members.length, 1);
    const fr = await v.signin(f, v.phone("Friend"), 2); assert.equal(fr.state, "active");
    assert.equal((await v.post("/v1/members/add", { email: T }, all[1].token)).status, 400);
    assert.equal((await v.raw("/v1/me", { token: all[1].token })).devices.length, 1);
    await v.night(); assert.equal((await v.raw("/v1/me", { token: all[17].token })).state, "active");
    await v.skip(61 * DAY);
    assert.equal((await v.raw("/v1/me", { token: all[2].token })).state, "nopro"); assert.equal((await v.raw("/v1/me", { token: fr.token })).state, "nopro");
  } finally { await v.stop(); }
});

test("the buyer adds an email; that person signs in with their own code and has Pro", async () => {
  const h = await host(), e = someone(), mails = (await w.mail()).length;
  const r = await h.do("members/add", { email: ` ${e.toUpperCase()} ` });
  assert.deepEqual(r.members.map((m) => [m.email, m.joined, m.devices]), [[e, false, 0]]); assert.equal(r.most, 4);
  assert.equal((await w.mail()).length, mails, "adding sends nothing");
  const s = await w.signin(e, w.phone("Sam's phone"), 2);
  assert.equal(s.state, "active"); assert.equal(s.admin, false); assert.equal(s.manage, true, "their own phones"); assert.equal(s.owner, false); assert.equal(s.bought, false);
  assert.match((await w.last(e)).text, /added your email/); assert.match(s.plan, /•••/); assert.equal(s.used, 2);
  assert.deepEqual(s.devices.map((d) => d.name), ["Sam's phone"], "they don't see the buyer's phones"); assert.equal(s.members, undefined); assert.ok(!JSON.stringify(s).includes(h.email));
  const now = await h.me();
  assert.deepEqual(now.members.map((m) => [m.email, m.joined, m.devices]), [[e, true, 1]]);
  assert.deepEqual(now.devices.map((d) => [d.name, d.who]), [["Buyer's iPhone", undefined], ["Sam's phone", e]]);
  // Also with the app as it was before.
  const o = someone(); await h.do("members/add", { email: o }); assert.equal((await w.signin(o, w.phone())).state, "active"); assert.match((await w.last(o)).text, /added your email/);
});

test("signing in with the buyer's own code makes that phone the buyer's, only in the new app", async () => {
  const h = await host(), mine = await w.signin(h.email, { ...w.phone("My Android"), platform: "android" }, 2);
  assert.equal(mine.admin, true); assert.ok(mine.members); assert.match((await w.last(h.email)).text, /Don't read it out/);
  const old = await w.signin(h.email, w.phone("Read out"));
  assert.equal(old.admin, false); assert.equal(old.members, undefined); assert.ok(!old.devices.some((d) => d.who));
  for (const [p, b] of [["members/add", { email: someone() }], ["members/remove", { id: "x" }]]) assert.equal((await w.post("/v1/" + p, b, old.token)).error, "manage");
  // A phone from before, updated: with a code for changes it is the buyer's from then on.
  await w.post("/v1/manage/code", {}, old.token); await w.post("/v1/manage", { code: await w.code(h.email), v: 2 }, old.token); await w.skip(HOUR);
  assert.equal((await w.raw("/v1/me", { token: old.token })).admin, true);
});

test("whoever is shared with changes nothing but their own", async () => {
  const h = await host(), a = someone(), b = someone(); for (const email of [a, b]) await h.do("members/add", { email });
  const s = await w.signin(a, w.phone("A1"), 2), s2 = await w.signin(a, w.phone("A2"), 2); await w.signin(b, w.phone("B"), 2);
  const all = (await h.me()).devices;
  for (const n of ["Buyer's iPhone", "B"]) for (const p of ["remove", "rename"]) assert.equal((await w.post(`/v1/devices/${p}`, { id: all.find((d) => d.name === n).id, name: "x" }, s.token)).error, "gone");
  for (const [p, x] of [["members/add", { email: someone() }], ["members/remove", { id: (await who(h, b)).id }]]) assert.equal((await w.post("/v1/" + p, x, s.token)).error, "member");
  const r = await w.post("/v1/devices/remove", { id: s2.devices.find((d) => d.name === "A1").id }, s2.token);
  assert.deepEqual(r.devices.map((d) => d.name), ["A2"]); assert.equal((await w.raw("/v1/me", { token: s.token })).state, "removed");
  // Deleting their own sign-in leaves the buyer's alone, and takes their email off.
  assert.equal((await w.post("/v1/delete", {}, s2.token)).state, "signedout");
  const after = await h.me(); assert.equal(after.state, "active"); assert.deepEqual(after.members.map((m) => m.email), [b]); assert.deepEqual(after.devices.map((d) => d.name), ["Buyer's iPhone", "B"]);
});

test("taking an email off ends Pro on all their phones; taking one phone off doesn't end it for them", async () => {
  const h = await host(), e = someone(); await h.do("members/add", { email: e });
  const p = w.phone("P1"), s = await w.signin(e, p, 2), t = await w.signin(e, w.phone("P2"), 2);
  const r = await h.do("devices/remove", { id: (await h.me()).devices.find((d) => d.name === "P1").id });
  assert.equal(r.devices.length, 2); assert.equal((await w.raw("/v1/me", { token: s.token })).status, 401);
  assert.equal((await w.signin(e, p, 2)).state, "active");
  const gone = await h.do("members/remove", { id: (await who(h, e)).id });
  assert.equal(gone.devices.length, 1); assert.deepEqual(gone.members, []);
  assert.equal((await w.raw("/v1/me", { token: t.token })).state, "nopro"); assert.equal((await w.signin(e, p, 2)).state, "nopro");
  assert.equal((await h.do("members/remove", { id: "x' OR 1=1" })).error, "gone");
});

test("five phones in all, whoever they belong to, and four people", async () => {
  const h = await host(), e = [someone(), someone()]; for (const email of e) await h.do("members/add", { email });
  const s = []; for (let i = 0; i < 5; i++) s.push(await w.signin(e[i % 2], w.phone(`P${i}`), 2));
  assert.deepEqual(s.map((x) => x.state), ["active", "active", "active", "active", "full"]); assert.equal(s[4].used, 5);
  await h.do("members/remove", { id: (await who(h, e[1])).id }); // two phones less
  assert.equal((await w.raw("/v1/me", { token: s[4].token })).state, "active", "the waiting one gets in");
  const many = await Promise.all(Array.from({ length: 8 }, () => h.do("members/add", { email: someone() })));
  assert.equal(many.filter((r) => r.status === 200).length, 3); assert.ok(many.filter((r) => r.status !== 200).every((r) => r.error === "members"));
  assert.equal((await h.do("members/add", { email: h.email })).error, "self"); assert.equal((await h.do("members/add", { email: "nonsense" })).error, "email");
  assert.equal((await h.do("members/add", { email: "testers@sofalark.com" })).error, "email");
  assert.equal((await h.do("members/add", { email: e[0] })).members.length, 4, "twice is once");
  const n = await w.signin(someone(), w.phone(), 2); assert.equal((await w.post("/v1/members/add", { email: someone() }, n.token)).error, "nopro");
  let slow; for (let i = 0; i < 25 && !slow; i++) slow = (await h.do("members/add", { email: e[0] })).error; assert.equal(slow, "slow");
});

test("somebody who is signed in already is asked first, and is in one plan at a time", async () => {
  const h = await host(), k = await host(), e = someone(), s = await w.signin(e, w.phone("S"), 2), me = () => w.raw("/v1/me", { token: s.token }), go = (p) => w.post("/v1/members/" + p, {}, s.token);
  assert.equal(s.state, "nopro"); assert.equal((await go("join")).error, "gone");
  await h.do("members/add", { email: e });
  const asked = await me(); assert.equal(asked.state, "nopro"); assert.match(asked.invite, /•••/);
  assert.ok(!JSON.stringify(await h.me()).includes('"S"'), "nothing about them before they say yes");
  const yes = await go("join"); assert.equal(yes.state, "active"); assert.equal(yes.invite, undefined);
  await k.do("members/add", { email: e }); assert.equal((await go("join")).state, "active");
  await w.signin(e, w.phone("S2"), 2); assert.equal((await k.me()).devices.length, 1, "a second invitation doesn't pull them over"); assert.equal((await h.me()).devices.length, 3);
  const out = await go("leave"); assert.equal(out.state, "nopro"); assert.match(out.invite, /•••/); assert.equal((await h.me()).devices.length, 1); assert.deepEqual((await h.me()).members, []);
  assert.equal((await go("join")).state, "active"); assert.equal((await k.me()).devices.length, 2);
});

test("somebody with a Pro of their own keeps to it", async () => {
  const h = await host(), e = someone(); await h.do("members/add", { email: e });
  const s = await w.signin(e, w.phone("S"), 2); assert.equal(s.state, "active");
  const n = next(), r = await w.post("/v1/purchase", { receipt: apple.buy(n) }, s.token);
  assert.equal(r.admin, true); assert.equal(r.bought, true); assert.equal(r.plan, undefined); assert.deepEqual(r.devices.map((d) => d.name), ["S"]);
  assert.equal((await h.me()).devices.length, 1, "their place in the other plan is free");
  await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", n) }); assert.equal((await w.raw("/v1/me", { token: s.token })).admin, false);
});

test("a refund ends it for everybody; moving the purchase takes the people along", async () => {
  const h = await host(), e = someone(), to = someone(); await h.do("members/add", { email: e }); await h.do("members/add", { email: to });
  const s = await w.signin(e, w.phone("S"), 2), me = () => w.raw("/v1/me", { token: s.token }), t = await w.signin(to, w.phone("New"), 2);
  const r = await w.post("/v1/purchase", { receipt: h.receipt, move: true }, t.token);
  assert.equal(r.admin, true); assert.deepEqual(r.members.map((m) => m.email), [e]); assert.equal((await me()).state, "active"); assert.equal((await h.me()).state, "nopro");
  assert.equal((await w.raw("/v1/me", { token: t.token })).devices.length, 2);
  await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", h.n) });
  assert.equal((await me()).state, "nopro"); assert.equal((await w.raw("/v1/me", { token: t.token })).state, "nopro");
});

test("one phone, one after the other: the place goes to whoever is signed in there now", async () => {
  const h = await host(), e = someone(), f = someone(), d = w.phone("Shared"); for (const email of [e, f]) await h.do("members/add", { email });
  await w.signin(e, d, 2); assert.equal((await w.signin(f, d, 2)).state, "active");
  assert.deepEqual((await h.me()).devices.map((x) => x.who), [undefined, f]);
  const s = await w.signin(h.email, d, 2); assert.equal(s.admin, true); assert.equal((await h.me()).devices.length, 2);
  await w.post("/v1/signout", {}, s.token); assert.equal((await h.me()).devices.length, 1);
});

test("emails of others go with the buyer's sign-in; people who were added stay through the night", async () => {
  const h = await host(), e = someone(), s = await w.signin(e, w.phone(), 2); await h.do("members/add", { email: e }); await w.post("/v1/members/join", {}, s.token);
  await w.skip(31 * 24 * HOUR); await w.night(); assert.equal((await w.raw("/v1/me", { token: s.token })).state, "active");
  await h.do("delete"); assert.equal((await w.raw("/v1/me", { token: s.token })).state, "nopro");
  assert.equal((await w.db.prepare("SELECT count(*) AS n FROM members WHERE email = ?").bind(e).first()).n, 0);
  await w.night(); assert.equal((await w.raw("/v1/me", { token: s.token })).status, 401);
});

test("reviewers find an empty list of people every time", async () => {
  const v = await startServer(apple, { review: "246810" }), go = (i) => v.post("/v1/signin", { email: "review@sofalark.com", code: "246810", v: 2, ...v.phone() }, undefined, `10.30.0.${i}`);
  const s = await go(1); assert.equal(s.admin, true); assert.equal((await v.post("/v1/members/add", { email: "a@example.com" }, s.token)).members.length, 1);
  assert.deepEqual((await go(2)).members, []); await v.stop();
});

const play = (kind = "good") => `${kind}.${String(++buys).padStart(24, "a")}-_x`;
/** Bought at Google Play and signed in with an Android phone. */
async function onAndroid(token = play(), email = someone()) {
  const d = { ...w.phone("Galaxy"), platform: "android" }, s = await w.signin(email, d, 2), r = await w.post("/v1/purchase", { google: token }, s.token);
  return { ...r, linkedTo: r.email, email, d, bought: token, token: s.token, me: () => w.raw("/v1/me", { token: s.token }) };
}

test("bought at Google Play: on the buyer's iPhone too, and shared with others", async () => {
  const b = await onAndroid(); assert.equal(b.state, "active", JSON.stringify(b)); assert.equal(b.admin, true); assert.deepEqual(b.members, []);
  const i = await w.signin(b.email, w.phone("iPhone"), 2); assert.equal(i.state, "active"); assert.equal(i.admin, true); assert.deepEqual(i.devices.map((d) => d.platform), ["android", "ios"]);
  const e = someone(); assert.equal((await w.post("/v1/members/add", { email: e }, b.token)).status, 200);
  const f = await w.signin(e, w.phone("Sam's iPhone"), 2); assert.equal(f.state, "active"); assert.equal((await b.me()).used, 3);
  const kept = await w.db.prepare("SELECT id FROM purchases WHERE store = 'google'").all(); assert.ok(kept.results.every((r) => /^[0-9a-f]{64}$/.test(r.id)), "the token itself is not kept");
  // Another phone of the buyer with the same Google account: nothing to type.
  const j = await w.post("/v1/join", { google: b.bought, ...w.phone("Pixel") }); assert.equal(j.state, "active"); assert.equal(j.used, 4);
});

test("only a paid Sofalark Pro counts at Google Play", async () => {
  for (const [t, why] of [[play("unknown"), "receipt"], [play("other"), "receipt"], [play("pending"), "receipt"], [play("gone"), "refunded"], ["short", "receipt"], ["../../../" + play(), "receipt"], [play() + "?x=1", "receipt"], [7, "receipt"], [null, "receipt"]]) {
    const s = await w.signin(someone(), w.phone(), 2), r = await w.post("/v1/purchase", { google: t }, s.token);
    assert.equal(r.error, why, String(t)); assert.equal((await w.raw("/v1/me", { token: s.token })).state, "nopro");
  }
  assert.equal((await onAndroid(play("test"))).state, "active", "license testers can try it");
  assert.equal((await w.post("/v1/join", { google: play(), ...w.phone() })).error, "notlinked");
});

test("a Google purchase belongs to one email at a time, and can be moved", async () => {
  const b = await onAndroid(), c = await onAndroid(b.bought); assert.equal(c.error, "linked"); assert.match(c.linkedTo, /•••/);
  const r = await w.post("/v1/purchase", { google: b.bought, move: true }, c.token); assert.equal(r.state, "active"); assert.equal((await b.me()).state, "nopro");
});

test("money back at Google Play turns Pro off everywhere, and the old purchase can't bring it back", async () => {
  const b = await onAndroid(), other = await onAndroid(), e = someone(); await w.post("/v1/members/add", { email: e }, b.token);
  const f = await w.signin(e, w.phone(), 2), never = play();
  for (const t of [never, b.bought]) await w.raw(`/test/void?token=${t}`); // two pages of refunds, one of a purchase we never saw
  await w.night();
  assert.equal((await b.me()).state, "nopro"); assert.equal((await w.raw("/v1/me", { token: f.token })).state, "nopro"); assert.equal((await other.me()).state, "active");
  assert.equal((await w.post("/v1/purchase", { google: b.bought }, b.token)).error, "refunded"); assert.equal((await onAndroid(never)).error, "refunded");
});

test("Google doesn't answer, or isn't set up: nobody loses anything and it is told apart", async () => {
  const b = await onAndroid(); await w.raw("/test/google?up=0");
  assert.equal((await onAndroid()).error, "store"); await w.night(); assert.equal((await b.me()).state, "active"); await w.raw("/test/google?up=1");
  const v = await startServer(apple, { google: false }), s = await v.signin("a@example.com", v.phone(), 2);
  assert.equal((await v.post("/v1/purchase", { google: play() }, s.token)).error, "store"); await v.night(); await v.stop();
});

const amazon = (kind = "good") => `buyer${++buys}=|${kind}.${String(++buys).padStart(24, "a")}+/=:1:11`;
/** Bought on a Fire TV and signed in there. */
async function onFire(shown = amazon(), email = someone()) {
  const d = { ...w.phone("Fire TV"), platform: "android" }, s = await w.signin(email, d, 2), r = await w.post("/v1/purchase", { amazon: shown }, s.token);
  return { ...r, linkedTo: r.email, email, d, bought: shown, token: s.token, me: () => w.raw("/v1/me", { token: s.token }) };
}

test("bought at Amazon on a Fire TV: on the buyer's phone too, and shared", async () => {
  const b = await onFire(); assert.equal(b.state, "active", JSON.stringify(b)); assert.equal(b.admin, true);
  const i = await w.signin(b.email, w.phone("iPhone"), 2); assert.equal(i.state, "active");
  const e = someone(); assert.equal((await w.post("/v1/members/add", { email: e }, b.token)).status, 200); assert.equal((await w.signin(e, w.phone(), 2)).state, "active");
  const kept = await w.db.prepare("SELECT id FROM purchases WHERE store = 'amazon'").all(); assert.ok(kept.results.length && kept.results.every((r) => /^[0-9a-f]{64}$/.test(r.id)));
  const c = await onFire(b.bought); assert.equal(c.error, "linked");
});

test("only a paid Sofalark Pro counts at Amazon", async () => {
  for (const [t, why] of [[amazon("unknown"), "receipt"], [amazon("other"), "receipt"], [amazon("gone"), "refunded"], [amazon("over"), "refunded"], ["stranger" + amazon(), "receipt"], ["norecept", "receipt"], ["a|b", "receipt"], [amazon() + "?x=1", "receipt"], [7, "receipt"], [null, "receipt"]]) {
    const s = await w.signin(someone(), w.phone(), 2), r = await w.post("/v1/purchase", { amazon: t }, s.token);
    assert.equal(r.error, why, String(t)); assert.equal((await w.raw("/v1/me", { token: s.token })).state, "nopro");
  }
  assert.equal((await onFire(amazon("test"))).state, "active", "Amazon's own testers can try it");
});

test("money back at Amazon: over everywhere as soon as the Fire TV says so", async () => {
  const b = await onFire(), i = await w.signin(b.email, w.phone("iPhone"), 2); assert.equal(i.state, "active");
  await w.raw(`/test/void?token=${encodeURIComponent(b.bought.split("|")[1])}`);
  assert.equal((await w.post("/v1/purchase", { amazon: b.bought }, b.token)).error, "refunded");
  assert.equal((await w.raw("/v1/me", { token: i.token })).state, "nopro"); assert.equal((await b.me()).state, "nopro");
});

test("Amazon doesn't answer, or isn't set up: told apart from a bad purchase", async () => {
  await w.raw("/test/google?up=0"); assert.equal((await onFire()).error, "store"); await w.raw("/test/google?up=1");
  const v = await startServer(apple, { amazon: false }), s = await v.signin("a@example.com", v.phone(), 2);
  assert.equal((await v.post("/v1/purchase", { amazon: amazon() }, s.token)).error, "store"); await v.stop();
});

// Extra screens
const limitOf = async (t) => (await w.raw("/v1/me", { token: t })).limit;
const more = (t, body) => w.post("/v1/screens", body, t);
async function fill(b, n) { const all = []; for (let i = 0; i < n; i++) { await w.skip(HOUR); all.push(await w.signin(b.email, w.phone(`Phone ${i}`), 2)); } return all; }

test("extra screens from all three stores add up to ten, each purchase once", async () => {
  const b = await buyer(); let r = await w.raw("/v1/me", { token: b.token }); assert.equal(r.limit, 5); assert.equal(r.screens, 5); assert.equal(r.most, 4);
  const n = next(); r = await more(b.token, { receipt: apple.screens(n, 2) }); assert.equal(r.limit, 7, JSON.stringify(r)); assert.equal(r.screens, 3); assert.equal(r.most, 6);
  assert.equal((await more(b.token, { receipt: apple.screens(n, 2) })).limit, 7, "the same one again");
  const g = play("screens1"); assert.equal((await more(b.token, { google: g })).limit, 8);
  await w.raw(`/test/use?token=${g}`); assert.equal((await more(b.token, { google: g })).limit, 8, "delivered and shown again: still fine");
  r = await more(b.token, { amazon: amazon("screens2") }); assert.equal(r.limit, 10); assert.equal(r.screens, 0);
  r = await more(b.token, { receipt: apple.screens(next(), 1) }); assert.equal(r.limit, 11, "paid is paid"); assert.equal(r.screens, 0);
});
test("with extra screens the sixth phone gets in, for the people it is shared with too, and no more than were paid for", async () => {
  const b = await buyer(); await fill(b, 4); const six = await w.signin(b.email, w.phone("Six"), 2); assert.equal(six.state, "full"); assert.equal(six.limit, 5);
  await more(b.token, { receipt: apple.screens(next(), 2) });
  assert.equal((await w.raw("/v1/me", { token: six.token })).state, "active", "it gets its place by itself");
  const e = someone(), a = await w.signin(b.email, b.d, 2); assert.equal((await w.post("/v1/members/add", { email: e }, a.token)).status, 200);
  const f = await w.signin(e, w.phone("Sam"), 2); assert.equal(f.state, "active"); assert.equal(f.used, 7); assert.equal(f.limit, 7); assert.equal(f.screens, undefined, "only the buyer can buy more");
  assert.equal((await w.signin(e, w.phone("Sam 2"), 2)).state, "full");
  assert.equal((await more(f.token, { receipt: apple.screens(next(), 1) })).error, "member");
});
test("more people can be added when there are more screens", async () => {
  const b = await buyer(), a = await w.signin(b.email, b.d, 2), add = () => w.post("/v1/members/add", { email: someone() }, a.token);
  for (let i = 0; i < 4; i++) assert.equal((await add()).status, 200); assert.equal((await add()).error, "members");
  await more(a.token, { google: play("screens1") }); assert.equal((await add()).members.length, 5); assert.equal((await add()).error, "members");
});
test("screens need Pro, a real receipt, and belong to one email", async () => {
  const s = await w.signin(someone(), w.phone(), 2); assert.equal((await more(s.token, { receipt: apple.screens(next(), 1) })).error, "nopro");
  const b = await buyer(), c = await buyer(), n = next(), g = play("screens3");
  for (const x of [{ receipt: apple.buy(next()) }, { receipt: apple.screens(next(), 0) }, { receipt: apple.screens(next(), 11) }, { receipt: apple.screens(next(), 1.5) }, { receipt: apple.screens(next(), 1, { bundleId: "x" }) }, { google: play() }, { google: play("other") }, { google: play("pending") }, { amazon: amazon() }, { amazon: amazon("other") }, {}])
    assert.equal((await more(b.token, x)).error, "receipt", JSON.stringify(x).slice(0, 60));
  assert.equal((await w.post("/v1/purchase", { receipt: apple.screens(next(), 1) }, s.token)).error, "receipt", "a screen is not Pro"); assert.equal((await w.post("/v1/purchase", { google: play("screens1") }, s.token)).error, "receipt");
  await more(b.token, { receipt: apple.screens(n, 1) }); await more(b.token, { google: g }); assert.equal(await limitOf(b.token), 9);
  assert.equal((await more(c.token, { receipt: apple.screens(n, 1) })).error, "linked"); assert.equal((await more(c.token, { google: g })).error, "linked"); assert.equal(await limitOf(c.token), 5);
});
test("money back for screens: they go, and the phones that came last; Pro stays", async () => {
  const b = await buyer(), n = next(), g = play("screens1"); await more(b.token, { receipt: apple.screens(n, 1) }); await more(b.token, { google: g });
  const all = await fill(b, 6), state = async (i) => (await w.raw("/v1/me", { token: all[i].token })).state; assert.equal(await state(5), "active");
  await w.raw("/v1/apple", { body: { signedPayload: apple.noticeOfScreens("REFUND", n, 1) } });
  assert.equal(await limitOf(b.token), 6); assert.equal(await state(5), "full"); assert.equal(await state(4), "active");
  await w.raw(`/test/void?token=${g}`); await w.night(); assert.equal(await limitOf(b.token), 5); assert.equal(await state(4), "full"); assert.equal(await state(3), "active");
  assert.equal((await more(b.token, { receipt: apple.screens(n, 1) })).error, "refunded"); assert.equal((await more(b.token, { google: g })).error, "refunded");
  await w.raw("/v1/apple", { body: { signedPayload: apple.noticeOfScreens("REFUND_REVERSED", n, 1) } }); assert.equal(await limitOf(b.token), 6);
  const early = next(); await w.raw("/v1/apple", { body: { signedPayload: apple.noticeOfScreens("REFUND", early, 1) } }); assert.equal((await more(b.token, { receipt: apple.screens(early, 1) })).error, "refunded", "the refund came first");
});
test("screens go along when Pro moves to another email, and can't be used twice after deleting", async () => {
  const b = await buyer(), n = next(); await more(b.token, { receipt: apple.screens(n, 3) });
  const c = await w.signin(someone(), w.phone(), 2); assert.equal((await w.post("/v1/purchase", { receipt: b.receipt, move: true }, c.token)).limit, 8);
  assert.equal((await w.post("/v1/delete", {}, c.token)).state, "signedout");
  const d = await buyer(); assert.equal((await more(d.token, { receipt: apple.screens(n, 3) })).error, "refunded"); assert.equal(await limitOf(d.token), 5);
});
test("the store doesn't answer: nothing is lost, it can be shown again", async () => {
  const b = await buyer(), g = play("screens2"); await w.raw("/test/google?up=0"); assert.equal((await more(b.token, { google: g })).error, "store"); await w.raw("/test/google?up=1");
  assert.equal((await more(b.token, { google: g })).limit, 7);
});
test("reviewers can try buying screens every time", async () => {
  const v = await startServer(apple, { review: "246810" }), go = (i) => v.post("/v1/signin", { email: "review@sofalark.com", code: "246810", v: 2, ...v.phone() }, undefined, `10.31.0.${i}`);
  const s = await go(1); assert.equal((await v.post("/v1/screens", { receipt: apple.screens(next(), 5, { environment: "Sandbox" }) }, s.token)).limit, 10); assert.equal((await go(2)).screens, 5); await v.stop();
});
