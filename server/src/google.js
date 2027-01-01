// Asks Google Play about a purchase, with a service account (the secret GOOGLE_KEY, the JSON file Google Cloud gives out).
const API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/", SCOPE = "https://www.googleapis.com/auth/androidpublisher";
export const TOKEN_URL = "https://oauth2.googleapis.com/token";

const url64 = (b) => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const text = (o) => url64(new TextEncoder().encode(JSON.stringify(o)));

/** Something is wrong between us and Google, not with the purchase: worth trying again later. */
export class NoAnswer extends Error {}

/** The service account, or null when none is set up. */
export function account(env) {
  if (!env.GOOGLE_KEY) return null;
  const k = JSON.parse(env.GOOGLE_KEY);
  if (!k.client_email || !k.private_key) throw new NoAnswer("GOOGLE_KEY is not a service account's file");
  return k;
}

let kept = null; // a pass works for an hour
async function pass(k, ask, now) {
  if (kept && kept.who === k.client_email && kept.until > now) return kept.pass;
  const der = Uint8Array.from(atob(k.private_key.replace(/-----[^-]+-----|\s/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const at = Math.floor(now / 1000), t = `${text({ alg: "RS256", typ: "JWT" })}.${text({ iss: k.client_email, scope: SCOPE, aud: TOKEN_URL, iat: at, exp: at + 3600 })}`;
  const assertion = `${t}.${url64(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(t)))}`;
  const r = await ask(TOKEN_URL, { method: "POST", signal: AbortSignal.timeout(10_000), body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }) });
  if (!r.ok) throw new NoAnswer(`Google's sign-in said ${r.status}`);
  const a = await r.json();
  kept = { who: k.client_email, pass: a.access_token, until: now + (a.expires_in - 300) * 1000 };
  return kept.pass;
}
async function get(k, ask, now, path) {
  let r;
  try { r = await ask(API + path, { headers: { authorization: `Bearer ${await pass(k, ask, now)}` }, signal: AbortSignal.timeout(10_000) }); }
  catch (e) { throw e instanceof NoAnswer ? e : new NoAnswer(e.message); }
  if (r.status === 401) kept = null;
  return r;
}

/** What we remember of a purchase: enough to know it again, and of no use to anybody else. */
export const mark = async (token) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)))].map((x) => x.toString(16).padStart(2, "0")).join("");

/** The purchase behind the token Google Play gave the phone, or an error when it isn't a paid Sofalark Pro. With [screens], a pattern: extra screens, and how many. */
export async function purchase(token, { key, ask, now, app, product, screens }) {
  if (typeof token !== "string" || !/^[A-Za-z0-9._-]{20,2000}$/.test(token)) throw new Error("not a purchase token");
  const r = await get(key, ask, now, `${app}/purchases/productsv2/tokens/${token}`);
  if ([400, 404, 410].includes(r.status)) throw new Error(`Google doesn't know it: ${r.status}`);
  if (!r.ok) throw new NoAnswer(`Google said ${r.status}`);
  const p = await r.json(), line = (p.productLineItem || []).find((l) => screens ? screens.test(l.productId) : l.productId === product);
  if (!line) throw new Error("other product");
  if (line.productOfferDetails?.consumptionState === "CONSUMPTION_STATE_CONSUMED") throw new Error("used up");
  const state = p.purchaseStateContext?.purchaseState;
  if (state !== "PURCHASED" && state !== "CANCELLED") throw new Error(`state ${state}`);
  // Test purchases can only be made by the people on the list of license testers in the Play Console.
  const count = screens ? Number(screens.exec(line.productId)[1]) * (line.productOfferDetails?.quantity || 1) : 1;
  return { id: await mark(token), count, test: Boolean(p.testPurchaseContext), revoked: state === "CANCELLED" };
}

/** Purchases whose money went back in the last month. */
export async function voided({ key, ask, now, app }) {
  const out = []; let next = "";
  for (let i = 0; i < 10; i++) {
    const r = await get(key, ask, now, `${app}/purchases/voidedpurchases?type=0&startTime=${now - 29 * 86_400_000}${next && `&token=${encodeURIComponent(next)}`}`);
    if (!r.ok) throw new NoAnswer(`Google said ${r.status}`);
    const a = await r.json();
    for (const v of a.voidedPurchases || []) if (v.purchaseToken) out.push(await mark(v.purchaseToken));
    next = a.tokenPagination?.nextPageToken; if (!next) break;
  }
  return out;
}
