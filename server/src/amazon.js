// Asks Amazon about a purchase made on a Fire TV, with the developer account's shared key (the secret AMAZON_KEY).
import { mark, NoAnswer } from "./google.js";
const API = "https://appstore-sdk.amazon.com/version/1.0/verifyReceiptId/developer/";

/** The purchase the device shows as "user|receipt", or an error when it isn't a paid Sofalark Pro. With [screens], a pattern: extra screens, and how many. */
export async function purchase(shown, { key, ask, product, screens }) {
  const m = typeof shown === "string" && /^([A-Za-z0-9._=+/:-]{8,300})\|([A-Za-z0-9._=+/:-]{8,1500})$/.exec(shown);
  if (!m) throw new Error("not a receipt");
  let r;
  try { r = await ask(`${API}${encodeURIComponent(key)}/user/${encodeURIComponent(m[1])}/receiptId/${encodeURIComponent(m[2])}`, { signal: AbortSignal.timeout(10_000) }); }
  catch (e) { throw new NoAnswer(e.name); } // never the address: the key is in it
  const id = await mark(m[2]);
  if (r.status === 410) return { id, count: 0, test: false, revoked: true };
  // 400: no such receipt. 497: not this person's.
  if (r.status === 400 || r.status === 497) throw new Error(`Amazon doesn't know it: ${r.status}`);
  if (!r.ok) throw new NoAnswer(`Amazon said ${r.status}`); // 496: our key is wrong
  const p = await r.json();
  const n = screens && screens.exec(p.productId);
  if (screens ? !n || p.productType !== "CONSUMABLE" : p.productId !== product || p.productType !== "ENTITLED") throw new Error("other product");
  return { id, count: n ? Number(n[1]) : 1, test: p.testTransaction === true, revoked: p.cancelDate != null };
}
