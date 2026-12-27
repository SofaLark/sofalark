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
