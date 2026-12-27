import { APPLE_ROOT, purchase, verify } from "./apple.js";

/**
 * Sofalark's sign-in: who has Pro, and on which five devices. Runs on Cloudflare Workers with a D1 database.
 * It knows an email address, the number of a purchase and a list of device names. It never learns what anybody watches.
 */
export const LIMIT = 5;
const MIN = 60_000, HOUR = 60 * MIN, DAY = 24 * HOUR;
const APP = { bundle: "com.sofalark.app", product: "com.sofalark.app.pro" };

/**
 * The people who check apps for Google and Apple can't read our emails or buy anything. This address signs in with a code that never
 * changes (the secret REVIEW_CODE), and has Pro. No email is sent to it. Without the secret it is an address like any other.
 */
const REVIEW = "review@sofalark.com";
const reviewer = (env, who) => who === REVIEW && /^\d{6}$/.test(env.REVIEW_CODE || "");

/**
 * People who try the app out before it is in the store can't buy Pro yet. They all sign in as testers@ with one code (the secret
 * TEST_CODE), and every phone gets an account of its own: nobody sees or removes anybody else's. Over on TEST_UNTIL, or without the secret.
 */
const TESTERS = /^testers(\+[0-9a-f]{12})?@sofalark\.com$/, MOST_TESTERS = 40;
const testing = (env, now) => /^\d{6}$/.test(env.TEST_CODE || "") && now < Date.parse(env.TEST_UNTIL || "");

class Stop extends Error { constructor(status, code, more) { super(code); this.status = status; this.more = more; } }
const answer = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const random = (n) => hex(crypto.getRandomValues(new Uint8Array(n)));
const sha = async (s) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
async function keyed(env, s) {
  if (!env.CODE_KEY || env.CODE_KEY.length < 32) throw new Error("CODE_KEY is missing");
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(env.CODE_KEY), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(s)));
}
/** Six digits, every one equally likely. */
function sixDigits() {
  const a = new Uint32Array(1);
  do crypto.getRandomValues(a); while (a[0] >= 4_294_000_000);
  return String(a[0] % 1_000_000).padStart(6, "0");
}

function email(v) {
  const e = typeof v === "string" ? v.trim().toLowerCase() : "";
  if (e.length > 254 || !/^[^\s@<>"',;:\\()[\]]+@[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(e)) throw new Stop(400, "email");
  return e;
}
const mask = (e) => { const [a, b] = e.split("@"); return (a.length > 2 ? a[0] + "•••" + a.at(-1) : a[0] + "•••") + "@" + b; };
const label = (v) => (typeof v === "string" ? v.replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, 60) : "") || "Device";
function device(b) {
  if (typeof b.device !== "string" || !/^[A-Za-z0-9-]{16,64}$/.test(b.device)) throw new Stop(400, "device");
  return { device: b.device, name: label(b.name), platform: b.platform === "android" ? "android" : "ios" };
}

const mails = {
  signin: (c) => ({
    subject: `${c} is your Sofalark code`,
    text: `Your Sofalark code is ${c}. It works for 10 minutes.\n\nType it on the phone you want to sign in. That phone then uses one of your ${LIMIT} places.\n\nOnly read it out to someone you want to share Sofalark Pro with. If you didn't ask for it, you can ignore this email.`,
  }),
  manage: (c) => ({
    subject: `${c} lets you change your Sofalark devices`,
    text: `Your code is ${c}. It works for 10 minutes.\n\nWhoever has it can remove your devices or delete your Sofalark sign-in, so don't read it out to anyone.\n\nIf you didn't ask for it, someone who is signed in with your email tried to change your devices. Nothing happens without the code.`,
  }),
};
async function resend(env, to, m) {
  const r = await fetch("https://api.resend.com/emails", {
    method: "POST", signal: AbortSignal.timeout(10_000),
    headers: { authorization: `Bearer ${env.RESEND_API_KEY}`, "content-type": "application/json" },
    body: JSON.stringify({ from: "Sofalark <login@sofalark.com>", reply_to: "support@sofalark.com", to: [to], subject: m.subject, text: m.text }),
  });
  if (!r.ok) throw new Error(`mail ${r.status}`);
}

export function createApp({ root = APPLE_ROOT, send = resend, clock = () => Date.now() } = {}) {
  /** Refuses when something happened too often. Counts the attempt either way. */
  async function slow(env, what, limit, span, now, code = "slow") {
    const key = await keyed(env, what);
    const [, r] = await env.DB.batch([
      env.DB.prepare("INSERT INTO hits (key, at) VALUES (?1, ?2)").bind(key, now),
      env.DB.prepare("SELECT count(*) AS n FROM hits WHERE key = ?1 AND at > ?2").bind(key, now - span),
    ]);
    if (r.results[0].n > limit) throw new Stop(429, code);
  }
  /**
   * The mail service allows a fixed number of emails a day. Only the ones really sent count, or refused tries would keep the door
   * shut for good, and strangers' addresses get part of them: whoever has an account can still sign in when somebody plays with it.
   */
  async function dayMail(env, to, now) {
    const all = Number(env.MAILS_A_DAY || 95), key = await keyed(env, "mail:all");
    const known = await env.DB.prepare("SELECT 1 FROM accounts WHERE email = ?1").bind(to).first();
    const r = await env.DB.prepare("INSERT INTO hits (key, at) SELECT ?1, ?2 WHERE (SELECT count(*) FROM hits WHERE key = ?1 AND at > ?3) < ?4 RETURNING at")
      .bind(key, now, now - DAY, known ? all : Math.floor(all * 0.6)).first();
    if (!r) throw new Stop(429, "busy");
  }
  /** IPv6 homes have billions of addresses: the first half counts. */
  function from(req) {
    const ip = req.headers.get("cf-connecting-ip") || "?";
    if (!ip.includes(":")) return ip;
    const [a, b = ""] = ip.split("::"), l = a.split(":").filter(Boolean), r = b.split(":").filter(Boolean);
    return (ip.includes("::") ? [...l, ...Array(Math.max(0, 8 - l.length - r.length)).fill("0"), ...r] : l).slice(0, 4).join(":");
  }

  async function sendCode(env, to, purpose, now) {
    if (reviewer(env, to) || TESTERS.test(to)) return; // nobody reads mail there
    await slow(env, `mail:${to}`, 5, HOUR, now);
    await slow(env, `mailday:${to}`, 15, DAY, now);
    await dayMail(env, to, now);
    const code = sixDigits();
    await env.DB.prepare("INSERT INTO codes (email, purpose, hash, tries, expires) VALUES (?1, ?2, ?3, 0, ?4) ON CONFLICT (email, purpose) DO UPDATE SET hash = excluded.hash, tries = 0, expires = excluded.expires")
      .bind(to, purpose, await keyed(env, `${to}|${purpose}|${code}`), now + 10 * MIN).run();
    try { await send(env, to, mails[purpose](code)); } catch (e) { console.error("mail failed:", e.message); throw new Stop(502, "mail"); }
  }
  /** Each try counts before the code is looked at, so many tries at the same moment don't help. */
  async function useCode(env, who, purpose, code, now) {
    if (reviewer(env, who)) { // a code that stays needs few guesses: at 40 an hour, a million take years
      await slow(env, "review", 40, HOUR, now);
      if (typeof code !== "string" || await keyed(env, code) !== await keyed(env, env.REVIEW_CODE)) throw new Stop(403, "code");
      return;
    }
    if (TESTERS.test(who) && testing(env, now)) {
      await slow(env, "testers", 60, HOUR, now);
      if (typeof code !== "string" || await keyed(env, code) !== await keyed(env, env.TEST_CODE)) throw new Stop(403, "code");
      return;
    }
    const row = await env.DB.prepare("UPDATE codes SET tries = tries + 1 WHERE email = ?1 AND purpose = ?2 AND tries < 5 AND expires > ?3 RETURNING hash").bind(who, purpose, now).first();
    if (!row) throw new Stop(403, "expired");
    if (typeof code !== "string" || !/^\d{6}$/.test(code) || row.hash !== await keyed(env, `${who}|${purpose}|${code}`)) throw new Stop(403, "code");
    const used = await env.DB.prepare("DELETE FROM codes WHERE email = ?1 AND purpose = ?2 AND hash = ?3 RETURNING email").bind(who, purpose, row.hash).first();
    if (!used) throw new Stop(403, "expired");
  }

  async function session(req, env) {
    const t = /^Bearer ([0-9a-f]{64})$/.exec(req.headers.get("authorization") || "")?.[1];
    const s = t && await env.DB.prepare("SELECT s.*, a.email FROM sessions s JOIN accounts a ON a.id = s.account WHERE s.token = ?1").bind(await sha(t)).first();
    if (!s) throw new Stop(401, "signedout");
    return s;
  }
  async function start(env, account, d, owner) {
    const token = random(32);
    // Coming back with the code is the buyer saying yes again; coming back with only the receipt doesn't undo a removal.
    await env.DB.prepare(`INSERT INTO sessions (token, account, device, name, platform, owner) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
      ON CONFLICT (account, device) DO UPDATE SET token = excluded.token, name = excluded.name, platform = excluded.platform,
        owner = max(owner, excluded.owner), removed = CASE WHEN excluded.owner = 1 THEN removed ELSE 0 END, manage_until = 0`)
      .bind(await sha(token), account, d.device, d.name, d.platform, owner ? 1 : 0).run();
    return token;
  }
  const hasPro = async (env, account, now) => Boolean(await env.DB.prepare("SELECT 1 FROM purchases WHERE account = ?1 AND revoked = 0 AND (store <> 'tester' OR ?2 = 1)").bind(account, testing(env, now) ? 1 : 0).first());

  /** Takes a place if there is one. One statement, so two phones can't both get the last. */
  async function claim(env, s, now) {
    // iOS calls every phone just "iPhone": the second one becomes "iPhone (2)".
    const { results } = await env.DB.prepare("SELECT name FROM seats WHERE account = ?1 AND device <> ?2").bind(s.account, s.device).all();
    const taken = new Set(results.map((r) => r.name)), base = s.name;
    for (let i = 2; taken.has(s.name) && i < 99; i++) s.name = `${base} (${i})`;
    await env.DB.prepare(`INSERT INTO seats (account, device, id, name, platform, added, seen)
      SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?6 WHERE (SELECT count(*) FROM seats WHERE account = ?1) < ${LIMIT}
      ON CONFLICT (account, device) DO UPDATE SET seen = CASE WHEN excluded.seen - seen > ${DAY / 2} THEN excluded.seen ELSE seen END`)
      .bind(s.account, s.device, random(8), s.name, s.platform, now).run();
  }
  async function state(env, s, now) {
    const pro = await hasPro(env, s.account, now);
    if (pro && !s.removed) await claim(env, s, now);
    const { results } = await env.DB.prepare("SELECT device, id, name, platform, added, seen FROM seats WHERE account = ?1 ORDER BY added, id").bind(s.account).all();
    const mine = results.some((d) => d.device === s.device);
    return {
      email: mask(s.email), limit: LIMIT, owner: Boolean(s.owner), manage: Boolean(s.owner) || s.manage_until > now,
      state: !pro ? "nopro" : s.removed ? "removed" : mine ? "active" : "full",
      devices: results.map((d) => ({ id: d.id, name: d.name, platform: d.platform, added: d.added, seen: d.seen, me: d.device === s.device })),
    };
  }
  const receipt = async (jws, now) => { try { return await purchase(jws, { root, now, ...APP }); } catch (e) { console.warn("receipt refused:", e.message); throw new Stop(400, "receipt"); } };

  /** Ties a purchase to an account. A purchase belongs to one account at a time. */
  async function attach(env, s, jws, move, now) {
    const p = await receipt(jws, now);
    if (p.revoked) throw new Stop(409, "refunded");
    await env.DB.prepare("INSERT INTO purchases (store, id, account, test, added) VALUES ('apple', ?1, ?2, ?3, ?4) ON CONFLICT DO NOTHING").bind(p.id, s.account, p.test ? 1 : 0, now).run();
    const row = await env.DB.prepare("SELECT p.account, p.revoked, a.email FROM purchases p LEFT JOIN accounts a ON a.id = p.account WHERE p.store = 'apple' AND p.id = ?1").bind(p.id).first();
    if (row.revoked) throw new Stop(409, "refunded");
    if (row.account !== s.account) {
      if (row.account && !move) throw new Stop(409, "linked", { email: mask(row.email) });
      await env.DB.batch([
        env.DB.prepare("UPDATE sessions SET owner = 0 WHERE account = ?1").bind(row.account),
        env.DB.prepare("UPDATE purchases SET account = ?1 WHERE store = 'apple' AND id = ?2").bind(s.account, p.id),
      ]);
    }
    await env.DB.prepare("UPDATE sessions SET owner = 1 WHERE token = ?1").bind(s.token).run();
    s.owner = 1;
  }
  const right = (s, now) => { if (!s.owner && s.manage_until <= now) throw new Stop(403, "manage"); };

  const routes = {
    /** Sends a code to an address. The answer is the same whether the address is known or not. */
    async "POST /v1/code"({ env, body, ip, now }) {
      const to = email(body.email);
      await slow(env, `ip:${ip}`, 20, HOUR, now);
      await slow(env, `ipday:${ip}`, 20, DAY, now);
      await sendCode(env, to, "signin", now);
      return {};
    },
    async "POST /v1/signin"({ env, body, ip, now }) {
      let who = email(body.email); const d = device(body);
      await slow(env, `try:${ip}`, 60, HOUR, now);
      await useCode(env, who, "signin", body.code, now);
      const tester = TESTERS.test(who);
      if (tester) {
        who = `testers+${(await keyed(env, `tester|${d.device}`)).slice(0, 12)}@sofalark.com`;
        const n = await env.DB.prepare("SELECT count(*) AS n FROM accounts WHERE email LIKE 'testers+%' AND email <> ?1").bind(who).first();
        if (n.n >= MOST_TESTERS) throw new Stop(429, "busy");
      }
      await env.DB.prepare("INSERT INTO accounts (id, email, created) VALUES (?1, ?2, ?3) ON CONFLICT (email) DO NOTHING").bind(random(16), who, now).run();
      const { id } = await env.DB.prepare("SELECT id FROM accounts WHERE email = ?1").bind(who).first();
      if (reviewer(env, who)) await env.DB.batch([
        env.DB.prepare("INSERT INTO purchases (store, id, account, test, added) VALUES ('review', 'review', ?1, 1, ?2) ON CONFLICT (store, id) DO UPDATE SET account = excluded.account, revoked = 0").bind(id, now),
        // Every check is done on new phones and nobody signs out: the ones longest unused make room.
        env.DB.prepare(`DELETE FROM seats WHERE account = ?1 AND device <> ?2 AND device NOT IN (SELECT device FROM seats WHERE account = ?1 AND device <> ?2 ORDER BY seen DESC, added DESC LIMIT ${LIMIT - 1})`).bind(id, d.device),
      ]);
      if (tester) await env.DB.prepare("INSERT INTO purchases (store, id, account, test, added) VALUES ('tester', ?1, ?1, 1, ?2) ON CONFLICT DO NOTHING").bind(id, now).run();
      const token = await start(env, id, d, false);
      return { token, ...await state(env, await fresh(env, token), now) };
    },
    /** Another phone of the buyer: the store's receipt is enough, nothing to type. Only once the buyer has signed in somewhere. */
    async "POST /v1/join"({ env, body, ip, now }) {
      const d = device(body);
      await slow(env, `join:${ip}`, 60, HOUR, now);
      const p = await receipt(body.receipt, now);
      const row = p.revoked ? null : await env.DB.prepare("SELECT account FROM purchases WHERE store = 'apple' AND id = ?1 AND revoked = 0 AND account IS NOT NULL").bind(p.id).first();
      if (!row) throw new Stop(404, "notlinked");
      const token = await start(env, row.account, d, true);
      return { token, ...await state(env, await fresh(env, token), now) };
    },
    async "GET /v1/me"({ env, s, now }) { return state(env, s, now); },
    async "POST /v1/purchase"({ env, s, body, now }) { await attach(env, s, body.receipt, body.move === true, now); return state(env, s, now); },
    /** "Turn Pro on here", on a phone that lost its place. */
    async "POST /v1/here"({ env, s, now }) {
      await env.DB.prepare("UPDATE sessions SET removed = 0 WHERE token = ?1").bind(s.token).run();
      s.removed = 0;
      return state(env, s, now);
    },
    async "POST /v1/manage/code"({ env, s, ip, now }) { await slow(env, `ip:${ip}`, 20, HOUR, now); await sendCode(env, s.email, "manage", now); return {}; },
    async "POST /v1/manage"({ env, s, body, now }) {
      await useCode(env, s.email, "manage", body.code, now);
      s.manage_until = now + 15 * MIN;
      await env.DB.prepare("UPDATE sessions SET manage_until = ?1 WHERE token = ?2").bind(s.manage_until, s.token).run();
      return state(env, s, now);
    },
    async "POST /v1/devices/remove"({ env, s, body, now }) {
      const t = await seat(env, s, body.id);
      if (t.device !== s.device) right(s, now);
      await env.DB.batch([
        env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND device = ?2").bind(s.account, t.device),
        // A phone of the buyer remembers it; anyone else is signed out and needs a new code from the buyer.
        env.DB.prepare("UPDATE sessions SET removed = 1 WHERE account = ?1 AND device = ?2 AND owner = 1").bind(s.account, t.device),
        env.DB.prepare("DELETE FROM sessions WHERE account = ?1 AND device = ?2 AND owner = 0").bind(s.account, t.device),
      ]);
      if (t.device === s.device) { if (!s.owner) return { state: "signedout" }; s.removed = 1; }
      else if (s.removed) { await env.DB.prepare("UPDATE sessions SET removed = 0 WHERE token = ?1").bind(s.token).run(); s.removed = 0; }
      return state(env, s, now);
    },
    async "POST /v1/devices/rename"({ env, s, body, now }) {
      const t = await seat(env, s, body.id), name = label(body.name);
      if (t.device !== s.device) right(s, now);
      await env.DB.batch([
        env.DB.prepare("UPDATE seats SET name = ?1 WHERE account = ?2 AND device = ?3").bind(name, s.account, t.device),
        env.DB.prepare("UPDATE sessions SET name = ?1 WHERE account = ?2 AND device = ?3").bind(name, s.account, t.device),
      ]);
      return state(env, s, now);
    },
    async "POST /v1/signout"({ env, s }) {
      await env.DB.batch([
        env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND device = ?2").bind(s.account, s.device),
        env.DB.prepare("DELETE FROM sessions WHERE token = ?1").bind(s.token),
      ]);
      return { state: "signedout" };
    },
    /** The email address, the device list and all sign-ins go. The purchase itself is Apple's and stays with the buyer. */
    async "POST /v1/delete"({ env, s, now }) { right(s, now); await erase(env, [s.account]); return { state: "signedout" }; },
    /** The App Store tells about refunds here. */
    async "POST /v1/apple"({ env, body, now }) {
      let kind, id, test;
      try {
        const n = await verify(body.signedPayload, root, now);
        kind = n.notificationType;
        if (!["REFUND", "REVOKE", "REFUND_REVERSED"].includes(kind)) return {};
        const t = await verify(n.data.signedTransactionInfo, root, now);
        if (t.bundleId !== APP.bundle || t.productId !== APP.product) return {};
        id = String(t.originalTransactionId); test = t.environment === "Sandbox" ? 1 : 0;
      } catch (e) { console.warn("notice refused:", e.message); throw new Stop(400, "receipt"); }
      const off = kind === "REFUND_REVERSED" ? 0 : 1;
      await env.DB.prepare("INSERT INTO purchases (store, id, account, test, revoked, added) VALUES ('apple', ?1, NULL, ?2, ?3, ?4) ON CONFLICT (store, id) DO UPDATE SET revoked = excluded.revoked").bind(id, test, off, now).run();
      return {};
    },
  };
  const open = new Set(["POST /v1/code", "POST /v1/signin", "POST /v1/join", "POST /v1/apple"]);

  const fresh = async (env, token) => env.DB.prepare("SELECT s.*, a.email FROM sessions s JOIN accounts a ON a.id = s.account WHERE s.token = ?1").bind(await sha(token)).first();
  async function seat(env, s, id) {
    const t = typeof id === "string" && await env.DB.prepare("SELECT device FROM seats WHERE account = ?1 AND id = ?2").bind(s.account, id).first();
    if (!t) throw new Stop(404, "gone");
    return t;
  }
  async function erase(env, accounts) {
    for (const a of accounts) await env.DB.batch([
      env.DB.prepare("DELETE FROM codes WHERE email = (SELECT email FROM accounts WHERE id = ?1)").bind(a),
      env.DB.prepare("DELETE FROM purchases WHERE account = ?1 AND revoked = 0").bind(a),
      env.DB.prepare("UPDATE purchases SET account = NULL WHERE account = ?1").bind(a),
      env.DB.prepare("DELETE FROM seats WHERE account = ?1").bind(a),
      env.DB.prepare("DELETE FROM sessions WHERE account = ?1").bind(a),
      env.DB.prepare("DELETE FROM accounts WHERE id = ?1").bind(a),
    ]);
  }

  return {
    async fetch(req, env) {
      const path = new URL(req.url).pathname, name = `${req.method} ${path}`, now = clock(req);
      if (name === "GET /") return new Response("Sofalark sign-in. Nothing to see here; the app talks to this.\n");
      try {
        const run = Object.hasOwn(routes, name) && routes[name];
        if (!run) throw new Stop(404, "nothing");
        let body = {};
        if (req.method === "POST") {
          const raw = await req.text();
          if (raw.length > 100_000) throw new Stop(413, "large");
          try { body = raw ? JSON.parse(raw) : {}; } catch { throw new Stop(400, "json"); }
          if (body === null || typeof body !== "object" || Array.isArray(body)) throw new Stop(400, "json");
        }
        const s = open.has(name) ? null : await session(req, env);
        return answer(await run({ env, body, s, ip: from(req), now }));
      } catch (e) {
        if (e instanceof Stop) return answer({ error: e.message, ...e.more }, e.status);
        console.error(name, e.message);
        return answer({ error: "server" }, 500);
      }
    },
    /** Every night: old codes, old counts, and sign-ins that have had no Pro for a month. */
    async scheduled(_event, env) {
      const now = clock();
      await env.DB.batch([
        env.DB.prepare("DELETE FROM codes WHERE expires < ?1").bind(now),
        env.DB.prepare("DELETE FROM hits WHERE at < ?1").bind(now - DAY),
      ]);
      if (!testing(env, now)) await env.DB.prepare("DELETE FROM purchases WHERE store = 'tester'").run();
      const { results } = await env.DB.prepare("SELECT id FROM accounts WHERE created < ?1 AND NOT EXISTS (SELECT 1 FROM purchases p WHERE p.account = accounts.id AND p.revoked = 0) LIMIT 100").bind(now - 30 * DAY).all();
      await erase(env, results.map((r) => r.id));
    },
  };
}
