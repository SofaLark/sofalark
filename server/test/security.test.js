// Adversarial checks: the things an attacker tries, not a normal user.
// The crypto/receipt boundary is covered in server.test.js ("only a real receipt counts").
// This file guards the other edges: auth on every protected route, injection-shaped
// input, and malformed request bodies. Everything runs the real Worker in miniflare.
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { fakeApple, startServer } from "./world.js";

let apple, w, buys = 5000;
const next = () => String(++buys);
let people = 0;
const someone = () => `sec${++people}@example.com`;

before(async () => { apple = fakeApple(); w = await startServer(apple, { mails: "100000" }); });
after(() => w?.stop());

// Every route that isn't in the open set must refuse a request that carries no session,
// and must do it cleanly (401), never a 500 or a leak.
const PROTECTED = [
  ["GET", "/v1/me"], ["POST", "/v1/purchase"], ["POST", "/v1/screens"], ["POST", "/v1/here"],
  ["POST", "/v1/manage/code"], ["POST", "/v1/manage"], ["POST", "/v1/members/add"],
  ["POST", "/v1/members/remove"], ["POST", "/v1/members/join"], ["POST", "/v1/members/leave"],
  ["POST", "/v1/devices/remove"], ["POST", "/v1/devices/rename"], ["POST", "/v1/signout"], ["POST", "/v1/delete"],
];

test("every protected route refuses a missing or malformed token with 401", async () => {
  const tokens = [
    undefined,                                   // none at all
    "",                                          // empty
    "x".repeat(64),                              // 64 chars but not hex
    "a".repeat(63),                              // too short
    "a".repeat(65),                              // too long
    "0123456789abcdef".repeat(4),                // well-formed but unknown
    "' OR '1'='1",                               // SQL-shaped
    "0' UNION SELECT token FROM sessions --",    // SQL-shaped, valid-ish chars
    "../../etc/passwd",                          // path-shaped
  ];
  for (const [method, path] of PROTECTED) {
    for (const token of tokens) {
      const r = await w.raw(path, { method, token, body: method === "POST" ? {} : undefined });
      assert.equal(r.status, 401, `${method} ${path} with token ${JSON.stringify(token)} → ${r.status} ${JSON.stringify(r)}`);
      assert.equal(r.error, "signedout", `${method} ${path}: expected signedout, got ${JSON.stringify(r)}`);
    }
  }
});

test("injection-shaped emails are rejected by validation, not run as SQL", async () => {
  const bad = [
    "' OR '1'='1'@example.com", "a@example.com'; DROP TABLE accounts;--", "a@b.com\nbcc:x@y.com",
    "a@b.com, c@d.com", "<script>@x.com", 'a"b@x.com', "a@b", "@x.com", "a@.com", "x".repeat(250) + "@y.com",
    "a@b.com\u0000", "a b@c.com", null, 5, [], {},
  ];
  for (const email of bad) {
    const r = await w.post("/v1/code", { email });
    assert.equal(r.status, 400, `code(${JSON.stringify(email)}) → ${JSON.stringify(r)}`);
    assert.equal(r.error, "email", `code(${JSON.stringify(email)}) → ${JSON.stringify(r)}`);
  }
  // The table is still there and a normal address still works.
  assert.equal((await w.post("/v1/code", { email: someone() })).status, 200);
});

test("injection-shaped device ids and names are rejected or neutralized", async () => {
  const email = someone(), ip = "10.9.9.9";
  await w.post("/v1/code", { email, v: 2 }, undefined, ip);
  const code = await w.code(email);
  // A device id outside [A-Za-z0-9-]{16,64} must be refused before it ever reaches SQL.
  for (const device of ["short", "'; DROP TABLE seats;--", "../../x", "a".repeat(65), "valid-but-unicode-\u202e", 5, null]) {
    const r = await w.post("/v1/signin", { email, code, v: 2, device, name: "x", platform: "ios" });
    assert.equal(r.error, "device", `device ${JSON.stringify(device)} → ${JSON.stringify(r)}`);
  }
  // A control-character-laden name is accepted but stripped, never stored raw (no CRLF/log or header injection).
  // A seat (with a visible name) only exists once the account has Pro, so buy first, then read it back.
  const good = w.phone();
  const s = await w.post("/v1/signin", { email, code, v: 2, device: good.device, name: "evil\r\nSet-Cookie: x=1\u0000\u007f", platform: "ios" });
  assert.equal(s.status, 200, JSON.stringify(s));
  const r = await w.post("/v1/purchase", { receipt: apple.buy(next()) }, s.token);
  const me = r.devices.find((d) => d.me);
  assert.ok(me, `no active device after buying: ${JSON.stringify(r)}`);
  assert.ok(!/[\u0000-\u001f\u007f]/.test(me.name), `name kept control chars: ${JSON.stringify(me.name)}`);
});

test("look-ups by opaque id refuse injection and another account's ids, never 500", async () => {
  // Two separate buyers.
  const a = await signedBuyer(), b = await signedBuyer();
  for (const id of ["' OR '1'='1", "1; DELETE FROM seats", "../x", "", null, 5, [], b.deviceId]) {
    const rm = await w.post("/v1/devices/remove", { id }, a.token);
    assert.ok(rm.status === 404 || rm.status === 400, `devices/remove ${JSON.stringify(id)} → ${JSON.stringify(rm)}`);
    const mr = await w.post("/v1/members/remove", { id }, a.token);
    assert.ok(mr.status === 404 || mr.status === 400 || mr.status === 403, `members/remove ${JSON.stringify(id)} → ${JSON.stringify(mr)}`);
  }
  // b's own device is still there: a couldn't touch it.
  assert.equal((await w.raw("/v1/me", { token: b.token })).state, "active");
});

test("malformed and oversized request bodies are handled cleanly", async () => {
  // Oversized.
  const big = await w.raw("/v1/code", { method: "POST", body: JSON.stringify({ email: "a@b.com", pad: "x".repeat(100_001) }) });
  assert.equal(big.status, 413, JSON.stringify(big));
  // Not JSON.
  assert.equal((await w.raw("/v1/code", { method: "POST", body: "not json" })).error, "json");
  // JSON but not an object.
  for (const body of ["[1,2,3]", "null", '"a string"', "42", "true"]) {
    const r = await w.raw("/v1/code", { method: "POST", body });
    assert.equal(r.error, "json", `body ${body} → ${JSON.stringify(r)}`);
  }
  // A __proto__ key in the body must not pollute or crash.
  const poll = await w.raw("/v1/code", { method: "POST", body: '{"__proto__":{"admin":true},"email":"proto@example.com"}' });
  assert.ok(poll.status === 200 || poll.status === 429, JSON.stringify(poll));
  assert.notEqual(({}).admin, true, "Object prototype was polluted");
});

test("unknown routes and methods give 404, not a stack trace", async () => {
  for (const [method, path] of [["GET", "/v1/secret"], ["POST", "/v1/../admin"], ["DELETE", "/v1/me"], ["PUT", "/v1/purchase"], ["GET", "/v1/purchase"]]) {
    const r = await w.raw(path, { method, body: method === "GET" ? undefined : {} });
    assert.ok(r.status === 404 || r.status === 401, `${method} ${path} → ${JSON.stringify(r)}`);
    assert.ok(!("stack" in r), "a stack trace leaked");
  }
});

/** A buyer signed in with Pro, returning the token and one device's opaque id. */
async function signedBuyer() {
  const email = someone(), d = w.phone(), s = await w.signin(email, d, 2);
  const r = await w.post("/v1/purchase", { receipt: apple.buy(next()) }, s.token);
  assert.equal(r.state, "active", JSON.stringify(r));
  return { email, token: s.token, deviceId: r.devices.find((x) => x.me).id };
}
