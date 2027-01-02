import { APPLE_ROOT, purchase, verify } from "./apple.js";
import * as google from "./google.js";
import * as amazon from "./amazon.js";

/**
 * Sofalark's sign-in: who has Pro, and on which devices: five, and more when somebody buys extra screens. Runs on Cloudflare Workers with a D1 database.
 * It knows an email address, the number of a purchase and a list of device names. It never learns what anybody watches.
 */
export const LIMIT = 5;
/** The most one account can have, with the extra screens it bought. Apps offer no more than this; raising it here is enough. */
export const MOST = 10;
/** The most watch profiles one plan (household) can have. */
export const MOST_PROFILES = 8;
const MIN = 60_000, HOUR = 60 * MIN, DAY = 24 * HOUR;
const APP = { bundle: "com.sofalark.app", product: "com.sofalark.app.pro" }, SCREEN = "com.sofalark.app.screen";
/** At Google Play. */
const PLAY = { app: "com.sofalark.app", product: "pro" }, PLAY_SCREENS = /^screens_([1-9]\d?)$/;
/** In Amazon's Appstore, for Fire TV. */
const AMAZON = { product: "sofalark_pro" }, AMAZON_SCREENS = /^sofalark_screens_([1-9]\d?)$/;

/**
 * The update policy each app fetches on launch (GET /v1/version). An app compares its own build number against its platform's:
 *   below `min`    -> a blocking "you must update" screen (reserve this for crucial updates: a security fix or a server change old apps can't handle)
 *   below `latest` -> a dismissible "update available" nudge
 *   at or above    -> nothing
 * `url` is the store page the update button opens. Build numbers are compared only within one platform, so their scales need not match across platforms.
 *
 * SAFETY, whenever you raise `min`:
 *  - Never set `min` above the newest build a store has actually approved and released. For Apple, never above the build App Review is currently testing, or the reviewer gets blocked and rejects the app.
 *  - `latest` is just the newest build you've shipped; keep it current so the gentle nudge works.
 * Changing these numbers needs only a redeploy of this server (touch SERVER, push) — never a new app release.
 */
export const VERSIONS = {
  ios:     { min: 0, latest: 18,     url: "https://apps.apple.com/app/id6850829099" }, // 18 = 1.4.4 (live); bump to the sync build once it clears review
  android: { min: 0, latest: 980061, url: "https://play.google.com/store/apps/details?id=com.sofalark.app" },
  amazon:  { min: 0, latest: 980061, url: "https://www.amazon.com/dp/B0HYL2W84D" },
  vega:    { min: 0, latest: 980062, url: "https://www.amazon.com/dp/B0HYL2W84D" },
};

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
  // Since version 1.4 of the app everybody signs in with their own email, and nobody has to read out a code.
  own: (c) => ({
    subject: `${c} is your Sofalark code`,
    text: `Your Sofalark code is ${c}. It works for 10 minutes.\n\nType it in Sofalark on your own phone. Don't read it out to anyone: whoever has it can sign in as you.\n\nTo share Sofalark Pro with someone, add their email in the app under Settings. They get a code of their own.\n\nIf you didn't ask for this code, you can ignore this email.`,
  }),
  member: (c) => ({
    subject: `${c} is your Sofalark code`,
    text: `Your Sofalark code is ${c}. It works for 10 minutes.\n\nType it in Sofalark on your phone. Someone who has Sofalark Pro added your email to their plan, and signing in turns Pro on for you.\n\nDon't read the code out to anyone: whoever has it can sign in as you. If you didn't ask for it, you can ignore this email.`,
  }),
  signin: (c) => ({
    subject: `${c} is your Sofalark code`,
    text: `Your Sofalark code is ${c}. It works for 10 minutes.\n\nType it on the phone you want to sign in. That phone then uses one of your places.\n\nOnly read it out to someone you want to share Sofalark Pro with. If you didn't ask for it, you can ignore this email.`,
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

export function createApp({ root = APPLE_ROOT, send = resend, clock = () => Date.now(), ask = (...a) => fetch(...a) } = {}) {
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
    const known = await env.DB.prepare("SELECT 1 FROM accounts WHERE email = ?1 UNION SELECT 1 FROM members WHERE email = ?1").bind(to).first();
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

  async function sendCode(env, to, purpose, now, mail = purpose) {
    if (reviewer(env, to) || TESTERS.test(to)) return; // nobody reads mail there
    await slow(env, `mail:${to}`, 5, HOUR, now);
    await slow(env, `mailday:${to}`, 15, DAY, now);
    await dayMail(env, to, now);
    const code = sixDigits();
    await env.DB.prepare("INSERT INTO codes (email, purpose, hash, tries, expires) VALUES (?1, ?2, ?3, 0, ?4) ON CONFLICT (email, purpose) DO UPDATE SET hash = excluded.hash, tries = 0, expires = excluded.expires")
      .bind(to, purpose, await keyed(env, `${to}|${purpose}|${code}`), now + 10 * MIN).run();
    try { await send(env, to, mails[mail](code)); } catch (e) { console.error("mail failed:", e.message); throw new Stop(502, "mail"); }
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
  /** owner: this phone showed the purchase's receipt, or a code that only the owner of the email could read. */
  async function start(env, account, d, owner, typed) {
    const token = random(32);
    // Coming back with the code is saying yes again; coming back with only the receipt doesn't undo a removal.
    await env.DB.prepare(`INSERT INTO sessions (token, account, device, name, platform, owner) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
      ON CONFLICT (account, device) DO UPDATE SET token = excluded.token, name = excluded.name, platform = excluded.platform,
        owner = max(owner, excluded.owner), removed = CASE WHEN ?7 = 1 THEN 0 ELSE removed END, manage_until = 0`)
      .bind(await sha(token), account, d.device, d.name, d.platform, owner ? 1 : 0, typed ? 1 : 0).run();
    return token;
  }
  const hasPro = async (env, account, now) => Boolean(await env.DB.prepare("SELECT 1 FROM purchases WHERE account = ?1 AND revoked = 0 AND (store <> 'tester' OR ?2 = 1)").bind(account, testing(env, now) ? 1 : 0).first());

  /** Whose Pro this is: their own when they have one, else that of the buyer who shares with them. Sets s.plan. False: none. */
  async function plan(env, s, now) {
    s.plan = s.account; s.host = null;
    if (await hasPro(env, s.account, now)) return s.bought = true;
    s.bought = false;
    const m = await shared(env, s.email, now, 1);
    if (m) { s.plan = m.account; s.host = m.host; }
    return Boolean(m);
  }
  /** The plan this email has joined, or (joined = 0) the newest one it was added to. Only plans that have Pro. */
  const shared = (env, who, now, joined) => env.DB.prepare(`SELECT m.id, m.account, a.email AS host FROM members m JOIN accounts a ON a.id = m.account WHERE m.email = ?1 AND m.joined = ?2
    AND EXISTS (SELECT 1 FROM purchases p WHERE p.account = m.account AND p.revoked = 0 AND (p.store <> 'tester' OR ?3 = 1)) ORDER BY m.added DESC, m.id LIMIT 1`).bind(who, joined, testing(env, now) ? 1 : 0).first();
  const join = (env, who, id) => env.DB.batch([
    env.DB.prepare("UPDATE members SET joined = 0 WHERE email = ?1 AND joined = 1").bind(who),
    env.DB.prepare("UPDATE members SET joined = 1 WHERE id = ?1 AND email = ?2").bind(id, who),
  ]);
  /** One person, one plan; one phone, one person: what they held elsewhere is free again. */
  const settle = (env, s) => env.DB.batch([
    env.DB.prepare("DELETE FROM seats WHERE who = ?1 AND account <> ?2").bind(s.account, s.plan),
    env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND device = ?2 AND coalesce(who, account) <> ?3").bind(s.plan, s.device, s.account),
  ]);

  /** How many devices an account has room for: the first five, and every screen it bought. In SQL, so that it can be part of one statement. */
  const ROOM = `(${LIMIT} + (SELECT coalesce(sum(count), 0) FROM screens WHERE account = ?1 AND revoked = 0))`;
  const room = async (env, account) => (await env.DB.prepare(`SELECT ${ROOM} AS n`).bind(account).first()).n;
  /** The money for screens went back: they go, and with them the phones that came last. */
  async function takeBack(env, store, id) {
    const r = await env.DB.prepare("UPDATE screens SET revoked = 1 WHERE store = ?1 AND id = ?2 AND revoked = 0 RETURNING account").bind(store, id).first();
    if (r?.account) await env.DB.prepare(`DELETE FROM seats WHERE account = ?1 AND device NOT IN (SELECT device FROM seats WHERE account = ?1 ORDER BY added, id LIMIT ${ROOM})`).bind(r.account).run();
  }

  /** Takes a place if there is one. One statement, so two phones can't both get the last. */
  async function claim(env, s, now) {
    // iOS calls every phone just "iPhone": the second one becomes "iPhone (2)".
    const { results } = await env.DB.prepare("SELECT name FROM seats WHERE account = ?1 AND device <> ?2").bind(s.plan, s.device).all();
    const taken = new Set(results.map((r) => r.name)), base = s.name;
    for (let i = 2; taken.has(s.name) && i < 99; i++) s.name = `${base} (${i})`;
    await env.DB.prepare(`INSERT INTO seats (account, device, id, name, platform, added, seen, who)
      SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?6, ?7 WHERE (SELECT count(*) FROM seats WHERE account = ?1) < ${ROOM}
      ON CONFLICT (account, device) DO UPDATE SET seen = CASE WHEN excluded.seen - seen > ${DAY / 2} THEN excluded.seen ELSE seen END`)
      .bind(s.plan, s.device, random(8), s.name, s.platform, now, s.account).run();
  }
  async function state(env, s, now) {
    const pro = await plan(env, s, now);
    if (pro && !s.removed) await claim(env, s, now);
    const { results } = await env.DB.prepare(`SELECT s.device, s.id, s.name, s.platform, s.added, s.seen, coalesce(s.who, s.account) AS who, a.email
      FROM seats s LEFT JOIN accounts a ON a.id = coalesce(s.who, s.account) WHERE s.account = ?1 ORDER BY s.added, s.id`).bind(s.plan).all();
    const mine = results.some((d) => d.device === s.device && d.who === s.account), admin = own(s, now) && s.plan === s.account;
    // Whoever is shared with sees their own phones, and only how many places the others use.
    const seen = s.plan === s.account ? results : results.filter((d) => d.who === s.account);
    const more = {}, limit = await room(env, s.plan);
    if (admin && pro) {
      const m = await env.DB.prepare("SELECT id, email, joined FROM members WHERE account = ?1 ORDER BY added, id").bind(s.account).all();
      more.members = m.results.map((x) => ({ id: x.id, email: x.email, joined: Boolean(x.joined), devices: results.filter((d) => d.who !== s.account && d.email === x.email).length }));
      more.most = limit - 1; // the places are counted by phone, so more people would never fit
      more.screens = Math.max(0, MOST - limit); // how many more can be bought
    }
    if (s.host) more.plan = mask(s.host);
    if (!pro) { const i = await shared(env, s.email, now, 0); if (i) more.invite = mask(i.host); }
    return {
      email: mask(s.email), limit, used: results.length, owner: Boolean(s.owner) && s.plan === s.account, admin, bought: s.bought, manage: own(s, now),
      state: !pro ? "nopro" : s.removed ? "removed" : mine ? "active" : "full", ...more,
      devices: seen.map((d) => ({ id: d.id, name: d.name, platform: d.platform, added: d.added, seen: d.seen, me: d.device === s.device && d.who === s.account, ...(admin && d.who !== s.account ? { who: d.email } : {}) })),
    };
  }
  const receipt = async (jws, now) => { try { return await purchase(jws, { root, now, ...APP }); } catch (e) { console.warn("receipt refused:", e.message); throw new Stop(400, "receipt"); } };

  const receiptOfScreens = async (jws, now) => { try { return await purchase(jws, { root, now, bundle: APP.bundle, screens: SCREEN }); } catch (e) { console.warn("receipt refused:", e.message); throw new Stop(400, "receipt"); } };

  /** What a phone shows for a purchase: the App Store's signed text (receipt), or Google Play's token or Amazon's receipt, which only they can explain. */
  async function proof(env, body, now, screens = false) {
    if (body.google === undefined && body.amazon === undefined) return { store: "apple", ...await (screens ? receiptOfScreens : receipt)(body.receipt, now) };
    try {
      if (body.amazon !== undefined) {
        if (!env.AMAZON_KEY) throw new google.NoAnswer("AMAZON_KEY is missing");
        return { store: "amazon", ...await amazon.purchase(body.amazon, { key: env.AMAZON_KEY, ask, ...AMAZON, ...(screens ? { screens: AMAZON_SCREENS } : {}) }) };
      }
      const key = google.account(env);
      if (!key) throw new google.NoAnswer("GOOGLE_KEY is missing");
      return { store: "google", ...await google.purchase(body.google, { key, ask, now, ...PLAY, ...(screens ? { screens: PLAY_SCREENS } : {}) }) };
    } catch (e) {
      if (e instanceof google.NoAnswer) { console.error("The store:", e.message); throw new Stop(503, "store"); }
      console.warn("Purchase refused:", e.message); throw new Stop(400, "receipt");
    }
  }

  /** Ties a purchase to an account. A purchase belongs to one account at a time. */
  async function attach(env, s, body, now) {
    const p = await proof(env, body, now), move = body.move === true;
    if (p.revoked) { // asked at the store just now, and perhaps the first we hear of it: over everywhere. (Apple's text can be an old one.)
      if (p.store !== "apple") await env.DB.prepare("INSERT INTO purchases (store, id, account, revoked, added) VALUES (?1, ?2, NULL, 1, ?3) ON CONFLICT (store, id) DO UPDATE SET revoked = 1").bind(p.store, p.id, now).run();
      throw new Stop(409, "refunded");
    }
    await env.DB.prepare("INSERT INTO purchases (store, id, account, test, added) VALUES (?5, ?1, ?2, ?3, ?4) ON CONFLICT DO NOTHING").bind(p.id, s.account, p.test ? 1 : 0, now, p.store).run();
    const row = await env.DB.prepare("SELECT p.account, p.revoked, a.email FROM purchases p LEFT JOIN accounts a ON a.id = p.account WHERE p.store = ?2 AND p.id = ?1").bind(p.id, p.store).first();
    if (row.revoked) throw new Stop(409, "refunded");
    if (row.account !== s.account) {
      if (row.account && !move) throw new Stop(409, "linked", { email: mask(row.email) });
      // The people it is shared with come along.
      await env.DB.batch([
        env.DB.prepare("UPDATE sessions SET owner = 0 WHERE account = ?1").bind(row.account),
        env.DB.prepare("DELETE FROM seats WHERE account = ?1").bind(row.account),
        env.DB.prepare("UPDATE OR IGNORE members SET account = ?1 WHERE account = ?2 AND email <> ?3").bind(s.account, row.account, s.email),
        env.DB.prepare("DELETE FROM members WHERE account = ?1").bind(row.account),
        env.DB.prepare("UPDATE screens SET account = ?1 WHERE account = ?2").bind(s.account, row.account),
        env.DB.prepare("UPDATE purchases SET account = ?1 WHERE store = ?3 AND id = ?2").bind(s.account, p.id, p.store),
      ]);
    }
    await env.DB.prepare("UPDATE sessions SET owner = 1 WHERE token = ?1").bind(s.token).run();
    s.owner = 1;
    await plan(env, s, now); await settle(env, s);
  }
  /** This phone speaks for its email: it had the receipt or the code, or a code for changes a moment ago. */
  const own = (s, now) => Boolean(s.owner) || s.manage_until > now;
  const right = (s, now) => { if (!own(s, now)) throw new Stop(403, "manage"); };
  /** Only the buyer, on a phone that speaks for them. */
  async function admin(env, s, now) {
    if (!await plan(env, s, now)) throw new Stop(403, "nopro");
    if (s.plan !== s.account) throw new Stop(403, "member");
    right(s, now);
  }

  const routes = {
    /** Sends a code to an address. The answer is the same whether the address is known or not. */
    async "POST /v1/code"({ env, body, ip, now }) {
      const to = email(body.email);
      await slow(env, `ip:${ip}`, 20, HOUR, now);
      await slow(env, `ipday:${ip}`, 20, DAY, now);
      const pro = await env.DB.prepare("SELECT 1 FROM purchases p JOIN accounts a ON a.id = p.account WHERE a.email = ?1 AND p.revoked = 0").bind(to).first();
      const member = !pro && (await shared(env, to, now, 1) || await shared(env, to, now, 0));
      await sendCode(env, to, "signin", now, member ? "member" : body.v >= 2 ? "own" : "signin");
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
        env.DB.prepare("DELETE FROM members WHERE account = ?1").bind(id),
        env.DB.prepare("DELETE FROM screens WHERE account = ?1").bind(id), // or there would soon be none left to try buying
      ]);
      if (tester) await env.DB.prepare("INSERT INTO purchases (store, id, account, test, added) VALUES ('tester', ?1, ?1, 1, ?2) ON CONFLICT DO NOTHING").bind(id, now).run();
      // Up to version 1.3 the buyer read their code out to friends: there, knowing it doesn't make anybody the owner.
      const token = await start(env, id, d, body.v >= 2, true), s = await fresh(env, token);
      if (!await plan(env, s, now)) { const m = await shared(env, who, now, 0); if (m) { await join(env, who, m.id); await plan(env, s, now); } }
      await settle(env, s);
      return { token, ...await state(env, s, now) };
    },
    /** Another phone of the buyer: the store's receipt is enough, nothing to type. Only once the buyer has signed in somewhere. */
    async "POST /v1/join"({ env, body, ip, now }) {
      const d = device(body);
      await slow(env, `join:${ip}`, 60, HOUR, now);
      const p = await proof(env, body, now);
      const row = p.revoked ? null : await env.DB.prepare("SELECT account FROM purchases WHERE store = ?2 AND id = ?1 AND revoked = 0 AND account IS NOT NULL").bind(p.id, p.store).first();
      if (!row) throw new Stop(404, "notlinked");
      const token = await start(env, row.account, d, true, false), s = await fresh(env, token);
      await plan(env, s, now); await settle(env, s);
      return { token, ...await state(env, s, now) };
    },
    /** The update policy. Open, no sign-in: every app asks on launch, signed in or not. One platform with ?platform=ios, or all of them. */
    "GET /v1/version"({ url }) {
      const p = url?.searchParams.get("platform");
      return p && Object.hasOwn(VERSIONS, p) ? { platform: p, ...VERSIONS[p] } : VERSIONS;
    },
    async "GET /v1/me"({ env, s, now }) { return state(env, s, now); },

    /** Watch profiles belong to the plan (household), so everyone sharing the Pro sees and picks from the same set. */
    async "GET /v1/profiles"({ env, s, now }) {
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      const { results } = await env.DB.prepare("SELECT id, name, created FROM profiles WHERE account = ?1 ORDER BY created, id").bind(s.plan).all();
      return { profiles: results };
    },
    async "POST /v1/profiles"({ env, s, body, now }) {
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      const name = String(body.name ?? "").trim();
      if (!name || [...name].length > 40) throw new Stop(400, "name");
      const { n } = await env.DB.prepare("SELECT count(*) AS n FROM profiles WHERE account = ?1").bind(s.plan).first();
      if (n >= MOST_PROFILES) throw new Stop(409, "full");
      const id = random(12);
      await env.DB.prepare("INSERT INTO profiles (id, account, name, created) VALUES (?1, ?2, ?3, ?4)").bind(id, s.plan, name, now).run();
      const { results } = await env.DB.prepare("SELECT id, name, created FROM profiles WHERE account = ?1 ORDER BY created, id").bind(s.plan).all();
      return { id, profiles: results };
    },
    async "POST /v1/profiles/rename"({ env, s, body, now }) {
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      const name = String(body.name ?? "").trim();
      if (!name || [...name].length > 40) throw new Stop(400, "name");
      const row = await env.DB.prepare("UPDATE profiles SET name = ?3 WHERE id = ?1 AND account = ?2 RETURNING id").bind(String(body.id ?? ""), s.plan, name).first();
      if (!row) throw new Stop(404, "nothing");
      const { results } = await env.DB.prepare("SELECT id, name, created FROM profiles WHERE account = ?1 ORDER BY created, id").bind(s.plan).all();
      return { profiles: results };
    },
    async "POST /v1/profiles/remove"({ env, s, body, now }) {
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      const row = await env.DB.prepare("DELETE FROM profiles WHERE id = ?1 AND account = ?2 RETURNING id").bind(String(body.id ?? ""), s.plan).first();
      if (!row) throw new Stop(404, "nothing");
      const { results } = await env.DB.prepare("SELECT id, name, created FROM profiles WHERE account = ?1 ORDER BY created, id").bind(s.plan).all();
      return { profiles: results };
    },

    /**
     * Two-way watch-history sync for one profile and one source (given as its fingerprint, never an address).
     * The device sends the items it changed, each stamped with `at`; the server keeps the newer of each by `at`
     * (last-writer-wins), then hands back the profile's recent items for this source so the device can merge.
     * Large libraries: send changes in batches of at most 500; the reply carries up to 1000 recent items, `more`
     * flags when older ones were left out (the device keeps its own local copies of those).
     */
    async "POST /v1/sync"({ env, s, body, now }) {
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      const profile = String(body.profile ?? ""), source = String(body.source ?? "");
      if (!profile || !source || source.length > 64) throw new Stop(400, "bad");
      if (!await env.DB.prepare("SELECT 1 FROM profiles WHERE id = ?1 AND account = ?2").bind(profile, s.plan).first()) throw new Stop(404, "nothing");
      const items = Array.isArray(body.items) ? body.items : [];
      if (items.length > 500) throw new Stop(413, "large");
      const stmts = [];
      for (const it of items) {
        const item = String(it.item ?? ""), at = Number(it.at) || 0;
        if (!item || item.length > 128 || !at) continue;
        stmts.push(env.DB.prepare(
          `INSERT INTO history (profile, source, item, fav, place, done, length, kind, episode, seen, at)
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)
           ON CONFLICT (profile, source, item) DO UPDATE SET
             fav=excluded.fav, place=excluded.place, done=excluded.done, length=excluded.length,
             kind=excluded.kind, episode=excluded.episode, seen=excluded.seen, at=excluded.at
           WHERE excluded.at > history.at`)
          .bind(profile, source, item, it.fav ? 1 : 0, Number(it.place) || 0, it.done ? 1 : 0, Number(it.length) || 0,
                String(it.kind ?? "").slice(0, 8), it.episode != null ? String(it.episode).slice(0, 400) : null, Number(it.seen) || 0, at));
      }
      if (stmts.length) await env.DB.batch(stmts);
      const { results } = await env.DB.prepare(
        `SELECT item, fav, place, done, length, kind, episode, seen, at FROM history
         WHERE profile = ?1 AND source = ?2 ORDER BY at DESC LIMIT 1001`).bind(profile, source).all();
      const more = results.length > 1000, rows = more ? results.slice(0, 1000) : results;
      return { items: rows.map((r) => ({ item: r.item, fav: Boolean(r.fav), place: r.place, done: Boolean(r.done), length: r.length, kind: r.kind, ...(r.episode != null ? { episode: r.episode } : {}), seen: r.seen, at: r.at })), more };
    },
    async "POST /v1/purchase"({ env, s, body, now }) { await slow(env, `buy:${s.account}`, 60, DAY, now); await attach(env, s, body, now); return state(env, s, now); },
    /**
     * Screens on top of the first five. The app shows what the store gave it, and lets the store count the purchase as delivered only
     * after this said yes; until then it asks again. So the same purchase may come twice, and counts once.
     */
    async "POST /v1/screens"({ env, s, body, now }) {
      await slow(env, `buy:${s.account}`, 60, DAY, now);
      const find = (store, id) => env.DB.prepare("SELECT p.account, p.revoked, a.email FROM screens p LEFT JOIN accounts a ON a.id = p.account WHERE p.store = ?1 AND p.id = ?2").bind(store, id).first();
      // Once delivered, a store may no longer explain it.
      const shown = typeof body.google === "string" ? ["google", body.google] : typeof body.amazon === "string" ? ["amazon", body.amazon.split("|")[1] || ""] : null;
      const old = shown && await find(shown[0], await google.mark(shown[1]));
      if (old && !old.revoked && old.account === s.account) return state(env, s, now);
      if (!await plan(env, s, now)) throw new Stop(403, "nopro");
      if (s.plan !== s.account) throw new Stop(403, "member");
      const p = await proof(env, body, now, true);
      if (p.revoked) { await takeBack(env, p.store, p.id); throw new Stop(409, "refunded"); }
      // Paid is paid: even when two phones buy at the same moment and it becomes more than the most.
      await env.DB.prepare("INSERT INTO screens (store, id, account, count, test, added) VALUES (?1, ?2, ?3, ?4, ?5, ?6) ON CONFLICT DO NOTHING").bind(p.store, p.id, s.account, p.count, p.test ? 1 : 0, now).run();
      const row = await find(p.store, p.id);
      if (row.revoked) throw new Stop(409, "refunded");
      if (row.account !== s.account) throw new Stop(409, "linked", row.email ? { email: mask(row.email) } : {});
      return state(env, s, now);
    },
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
      if (body.v >= 2) s.owner = 1; // the newer app: whoever could read this code owns the email
      await env.DB.prepare("UPDATE sessions SET manage_until = ?1, owner = ?3 WHERE token = ?2").bind(s.manage_until, s.token, s.owner).run();
      return state(env, s, now);
    },
    /** Lets somebody sign in with their own email and use this Pro. No email goes out: they get a code when they sign in. */
    async "POST /v1/members/add"({ env, s, body, now }) {
      await admin(env, s, now);
      const who = email(body.email);
      if (who === s.email) throw new Stop(400, "self");
      if (who === REVIEW || TESTERS.test(who)) throw new Stop(400, "email");
      await slow(env, `add:${s.account}`, 20, DAY, now);
      await env.DB.prepare(`INSERT INTO members (id, account, email, added) SELECT ?1, ?2, ?3, ?4 WHERE (SELECT count(*) FROM members WHERE account = ?2) < ?5 ON CONFLICT (account, email) DO NOTHING`)
        .bind(random(8), s.account, who, now, await room(env, s.account) - 1).run();
      if (!await env.DB.prepare("SELECT 1 FROM members WHERE account = ?1 AND email = ?2").bind(s.account, who).first()) throw new Stop(409, "members");
      return state(env, s, now);
    },
    async "POST /v1/members/remove"({ env, s, body, now }) {
      await admin(env, s, now);
      const m = typeof body.id === "string" && await env.DB.prepare("SELECT email FROM members WHERE account = ?1 AND id = ?2").bind(s.account, body.id).first();
      if (!m) throw new Stop(404, "gone");
      await env.DB.batch([
        env.DB.prepare("DELETE FROM members WHERE account = ?1 AND email = ?2").bind(s.account, m.email),
        env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND who <> ?1 AND who = (SELECT id FROM accounts WHERE email = ?2)").bind(s.account, m.email),
      ]);
      return state(env, s, now);
    },
    /** Somebody who was signed in already when they were added says yes. */
    async "POST /v1/members/join"({ env, s, now }) {
      right(s, now);
      if (!await plan(env, s, now)) {
        const m = await shared(env, s.email, now, 0);
        if (!m) throw new Stop(404, "gone");
        await join(env, s.email, m.id); await plan(env, s, now); await settle(env, s);
      }
      return state(env, s, now);
    },
    /** Out of the plan with all their phones. */
    async "POST /v1/members/leave"({ env, s, now }) {
      right(s, now);
      await env.DB.batch([
        env.DB.prepare("DELETE FROM members WHERE email = ?1 AND joined = 1").bind(s.email),
        env.DB.prepare("DELETE FROM seats WHERE who = ?1 AND account <> ?1").bind(s.account),
      ]);
      return state(env, s, now);
    },
    async "POST /v1/devices/remove"({ env, s, body, now }) {
      const t = await seat(env, s, body.id, now);
      if (t.who !== s.account) { // a phone of somebody this is shared with: signed out. They can come back while their email is on the plan.
        await env.DB.batch([
          env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND device = ?2").bind(s.plan, t.device),
          env.DB.prepare("DELETE FROM sessions WHERE account = ?1 AND device = ?2").bind(t.who, t.device),
        ]);
      } else await env.DB.batch([
        env.DB.prepare("DELETE FROM seats WHERE account = ?1 AND device = ?2").bind(s.plan, t.device),
        // A phone that speaks for its email remembers it; anyone else is signed out and needs a new code.
        env.DB.prepare("UPDATE sessions SET removed = 1 WHERE account = ?1 AND device = ?2 AND owner = 1").bind(s.account, t.device),
        env.DB.prepare("DELETE FROM sessions WHERE account = ?1 AND device = ?2 AND owner = 0").bind(s.account, t.device),
      ]);
      if (t.device === s.device && t.who === s.account) { if (!s.owner) return { state: "signedout" }; s.removed = 1; }
      else if (s.removed) { await env.DB.prepare("UPDATE sessions SET removed = 0 WHERE token = ?1").bind(s.token).run(); s.removed = 0; }
      return state(env, s, now);
    },
    async "POST /v1/devices/rename"({ env, s, body, now }) {
      const t = await seat(env, s, body.id, now), name = label(body.name);
      await env.DB.batch([
        env.DB.prepare("UPDATE seats SET name = ?1 WHERE account = ?2 AND device = ?3").bind(name, s.plan, t.device),
        env.DB.prepare("UPDATE sessions SET name = ?1 WHERE account = ?2 AND device = ?3").bind(name, t.who, t.device),
      ]);
      return state(env, s, now);
    },
    async "POST /v1/signout"({ env, s }) {
      await env.DB.batch([
        env.DB.prepare("DELETE FROM seats WHERE coalesce(who, account) = ?1 AND device = ?2").bind(s.account, s.device),
        env.DB.prepare("DELETE FROM sessions WHERE token = ?1").bind(s.token),
      ]);
      return { state: "signedout" };
    },
    /** The email address, the device list and all sign-ins go. The purchase itself is Apple's or Google's and stays with the buyer. */
    async "POST /v1/delete"({ env, s, now }) { right(s, now); await erase(env, [s.account]); return { state: "signedout" }; },
    /** The App Store tells about refunds here. */
    async "POST /v1/apple"({ env, body, now }) {
      let kind, id, test, screens;
      try {
        const n = await verify(body.signedPayload, root, now);
        kind = n.notificationType;
        if (!["REFUND", "REVOKE", "REFUND_REVERSED"].includes(kind)) return {};
        const t = await verify(n.data.signedTransactionInfo, root, now);
        screens = t.productId === SCREEN;
        if (t.bundleId !== APP.bundle || t.productId !== APP.product && !screens) return {};
        id = String(t.originalTransactionId); test = t.environment === "Sandbox" ? 1 : 0;
      } catch (e) { console.warn("notice refused:", e.message); throw new Stop(400, "receipt"); }
      const off = kind === "REFUND_REVERSED" ? 0 : 1;
      if (screens) { // one we never saw is remembered as worth nothing
        await env.DB.prepare("INSERT INTO screens (store, id, account, count, test, revoked, added) VALUES ('apple', ?1, NULL, 0, ?2, ?3, ?4) ON CONFLICT DO NOTHING").bind(id, test, off, now).run();
        if (off) await takeBack(env, "apple", id);
        else await env.DB.prepare("UPDATE screens SET revoked = 0 WHERE store = 'apple' AND id = ?1").bind(id).run();
        return {};
      }
      await env.DB.prepare("INSERT INTO purchases (store, id, account, test, revoked, added) VALUES ('apple', ?1, NULL, ?2, ?3, ?4) ON CONFLICT (store, id) DO UPDATE SET revoked = excluded.revoked").bind(id, test, off, now).run();
      return {};
    },
  };
  const open = new Set(["GET /v1/version", "POST /v1/code", "POST /v1/signin", "POST /v1/join", "POST /v1/apple"]);

  const fresh = async (env, token) => env.DB.prepare("SELECT s.*, a.email FROM sessions s JOIN accounts a ON a.id = s.account WHERE s.token = ?1").bind(await sha(token)).first();
  /** A device this phone may change: itself; with the right to it, all the buyer sees, or one's own on somebody else's plan. */
  async function seat(env, s, id, now) {
    await plan(env, s, now);
    const t = typeof id === "string" && await env.DB.prepare("SELECT device, coalesce(who, account) AS who FROM seats WHERE account = ?1 AND id = ?2").bind(s.plan, id).first();
    if (!t || s.plan !== s.account && t.who !== s.account) throw new Stop(404, "gone");
    if (t.device !== s.device || t.who !== s.account) right(s, now);
    return t;
  }
  async function erase(env, accounts) {
    for (const a of accounts) await env.DB.batch([
      env.DB.prepare("DELETE FROM codes WHERE email = (SELECT email FROM accounts WHERE id = ?1)").bind(a),
      env.DB.prepare("DELETE FROM members WHERE account = ?1 OR email = (SELECT email FROM accounts WHERE id = ?1)").bind(a),
      env.DB.prepare("DELETE FROM purchases WHERE account = ?1 AND revoked = 0").bind(a),
      // Unlike Pro, a store can't show these again. Their number stays, without an owner and as used, so that nobody can bring them to another email.
      env.DB.prepare("UPDATE screens SET account = NULL, revoked = 1 WHERE account = ?1").bind(a),
      env.DB.prepare("UPDATE purchases SET account = NULL WHERE account = ?1").bind(a),
      env.DB.prepare("DELETE FROM seats WHERE account = ?1 OR who = ?1").bind(a),
      env.DB.prepare("DELETE FROM sessions WHERE account = ?1").bind(a),
      env.DB.prepare("DELETE FROM accounts WHERE id = ?1").bind(a),
    ]);
  }

  return {
    async fetch(req, env) {
      const url = new URL(req.url), path = url.pathname, name = `${req.method} ${path}`, now = clock(req);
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
        return answer(await run({ env, body, s, url, ip: from(req), now }));
      } catch (e) {
        if (e instanceof Stop) return answer({ error: e.message, ...e.more }, e.status);
        console.error(name, e.message);
        return answer({ error: "server" }, 500);
      }
    },
    /** Every hour: purchases Google gave the money back for, old codes, old counts, and sign-ins that have had no Pro for a month. */
    async scheduled(_event, env) {
      const now = clock();
      await env.DB.batch([
        env.DB.prepare("DELETE FROM codes WHERE expires < ?1").bind(now),
        env.DB.prepare("DELETE FROM hits WHERE at < ?1").bind(now - DAY),
      ]);
      if (!testing(env, now)) await env.DB.prepare("DELETE FROM purchases WHERE store = 'tester'").run();
      try {
        const key = google.account(env);
        if (key) for (const id of await google.voided({ key, ask, now, ...PLAY })) { await takeBack(env, "google", id); await env.DB.prepare("INSERT INTO purchases (store, id, account, revoked, added) VALUES ('google', ?1, NULL, 1, ?2) ON CONFLICT (store, id) DO UPDATE SET revoked = 1 WHERE revoked = 0").bind(id, now).run(); }
      } catch (e) { console.error("Google's refunds:", e.message); }
      const { results } = await env.DB.prepare("SELECT id FROM accounts WHERE created < ?1 AND NOT EXISTS (SELECT 1 FROM purchases p WHERE p.account = accounts.id AND p.revoked = 0) AND NOT EXISTS (SELECT 1 FROM screens c WHERE c.account = accounts.id AND c.revoked = 0) AND NOT EXISTS (SELECT 1 FROM members m WHERE m.email = accounts.email) LIMIT 100").bind(now - 30 * DAY).all();
      await erase(env, results.map((r) => r.id));
    },
  };
}
