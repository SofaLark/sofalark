// The update policy endpoint: open to everyone, returns per-platform min/latest/url the apps compare on launch.
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { fakeApple, startServer } from "./world.js";
import { VERSIONS } from "../src/app.js";

let w;
before(async () => { w = await startServer(fakeApple()); });
after(() => w?.stop());

test("GET /v1/version is open and returns every platform", async () => {
  const r = await w.raw("/v1/version", { method: "GET" }); // no token
  assert.equal(r.status, 200, JSON.stringify(r));
  for (const p of ["ios", "android", "amazon", "vega"]) {
    assert.ok(r[p], `missing platform ${p}`);
    assert.equal(typeof r[p].min, "number");
    assert.equal(typeof r[p].latest, "number");
    assert.match(r[p].url, /^https?:\/\/|^amzn:\/\//);
  }
});

test("?platform= returns just that platform", async () => {
  const r = await w.raw("/v1/version?platform=ios", { method: "GET" });
  assert.equal(r.status, 200, JSON.stringify(r));
  assert.equal(r.platform, "ios");
  assert.equal(r.latest, VERSIONS.ios.latest);
  assert.equal(r.min, VERSIONS.ios.min);
  assert.equal(r.android, undefined, "should not include other platforms");
});

test("an unknown platform falls back to the whole policy", async () => {
  const r = await w.raw("/v1/version?platform=nope", { method: "GET" });
  assert.equal(r.status, 200);
  assert.ok(r.ios && r.android, "expected the full object");
});

test("the shipped defaults block nobody", () => {
  // min must never sit above latest, or an up-to-date app would be told to update. min 0 = dormant.
  for (const [p, v] of Object.entries(VERSIONS)) {
    assert.ok(v.min <= v.latest, `${p}: min ${v.min} is above latest ${v.latest}`);
    assert.ok(v.min >= 0 && Number.isInteger(v.min), `${p}: min must be a non-negative integer`);
  }
});
