import { X509Certificate } from "node:crypto";

/** Apple Root CA - G3, SHA-256 63:34:3A:BF:…:65:3E:91:79, valid to 2039. Everything the App Store signs leads to it. */
export const APPLE_ROOT = "MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==";
const LEAF = "1.2.840.113635.100.6.11.1"; // "signs App Store receipts"
const MIDDLE = "1.2.840.113635.100.6.2.1"; // Apple's intermediate authority

const bytes = (s) => {
  if (typeof s !== "string") throw new Error("not text");
  return Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
};
const json = (part) => JSON.parse(new TextDecoder().decode(bytes(part)));

/** Reads one DER element: its tag, its content, and where the next one starts. */
function der(b, at) {
  if (at + 2 > b.length) throw new Error("short");
  const tag = b[at];
  let len = b[at + 1], from = at + 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n < 1 || n > 3) throw new Error("length");
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + b[from++];
  }
  if (from + len > b.length) throw new Error("short");
  return { tag, body: b.subarray(from, from + len), next: from + len };
}
const children = (b) => { const out = []; for (let i = 0; i < b.length;) { const e = der(b, i); out.push(e); i = e.next; } return out; };
function oid(b) {
  const out = [Math.floor(b[0] / 40), b[0] % 40];
  let v = 0;
  for (const x of b.subarray(1)) { v = v * 128 + (x & 0x7f); if (!(x & 0x80)) { out.push(v); v = 0; } }
  return out.join(".");
}
/** The names of a certificate's extensions, read from their proper place and not searched for in the bytes. */
export function extensions(raw) {
  const inner = children(children(der(new Uint8Array(raw), 0).body)[0].body);
  const list = inner.find((e) => e.tag === 0xa3);
  return list ? children(der(list.body, 0).body).map((e) => oid(children(e.body)[0].body)) : [];
}

/** The content of something the App Store signed. Throws when the signature doesn't lead to Apple. */
export async function verify(jws, root = APPLE_ROOT, now = Date.now()) {
  const parts = typeof jws === "string" ? jws.split(".") : [];
  if (parts.length !== 3) throw new Error("not a signed text");
  const head = json(parts[0]);
  if (head.alg !== "ES256" || !Array.isArray(head.x5c) || head.x5c.length !== 3) throw new Error("header");
  const [leaf, middle, top] = head.x5c.map((c) => new X509Certificate(Buffer.from(bytes(c))));
  const known = new X509Certificate(Buffer.from(bytes(root)));
  if (!top.raw.equals(known.raw)) throw new Error("root");
  if (!middle.ca || !middle.verify(known.publicKey) || !leaf.verify(middle.publicKey)) throw new Error("chain");
  if (!extensions(leaf.raw).includes(LEAF) || !extensions(middle.raw).includes(MIDDLE)) throw new Error("purpose");

  const spki = leaf.publicKey.export({ type: "spki", format: "der" });
  const key = await crypto.subtle.importKey("spki", spki, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, bytes(parts[2]), new TextEncoder().encode(parts[0] + "." + parts[1]));
  if (!ok) throw new Error("signature");

  const body = json(parts[1]);
  const at = body.signedDate;
  if (typeof at !== "number" || at > now + 600_000) throw new Error("date");
  for (const c of [leaf, middle, known]) if (at < Date.parse(c.validFrom) || at > Date.parse(c.validTo)) throw new Error("certificate not valid then");
  return body;
}

/** The purchase inside a transaction, or an error when it isn't somebody's own Sofalark Pro. With [screens], the product's name: extra screens, and how many. */
export async function purchase(jws, opts) {
  const t = await verify(jws, opts.root, opts.now), count = opts.screens ? t.quantity : 1;
  if (t.bundleId !== opts.bundle || t.productId !== (opts.screens || opts.product) || t.type !== (opts.screens ? "Consumable" : "Non-Consumable")) throw new Error("other product");
  if (!Number.isInteger(count) || count < 1 || count > 10) throw new Error("quantity");
  if (t.inAppOwnershipType !== "PURCHASED") throw new Error("not the buyer");
  if (t.environment !== "Production" && t.environment !== "Sandbox") throw new Error("environment");
  if (!/^\d{1,30}$/.test(String(t.originalTransactionId))) throw new Error("number");
  // Sandbox is Apple's own testing: TestFlight and the people who review the app. Customers can't make such purchases.
  return { id: String(t.originalTransactionId), count, test: t.environment === "Sandbox", revoked: Boolean(t.revocationDate) };
}
