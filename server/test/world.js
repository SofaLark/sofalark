// A stand-in for Apple's signing and a server running in Cloudflare's own engine, with everything on this computer.
import { execFileSync } from "node:child_process";
import { createPrivateKey, generateKeyPairSync, sign } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { build } from "esbuild";
import { Miniflare } from "miniflare";

const here = new URL("..", import.meta.url).pathname;

/** Root, intermediate and signing certificate, shaped like Apple's. */
export function fakeApple({ leafOid = "1.2.840.113635.100.6.11.1", middleOid = "1.2.840.113635.100.6.2.1", cn = "Test Apple" } = {}) {
  const d = mkdtempSync(join(tmpdir(), "apple-")), f = (n) => join(d, n), run = (...a) => execFileSync("openssl", a, { stdio: ["ignore", "pipe", "ignore"] });
  const key = (n, c) => run("ecparam", "-name", c, "-genkey", "-noout", "-out", f(n + ".key"));
  const make = (n, ca, ext) => {
    writeFileSync(f(n + ".ext"), ext);
    run("req", "-new", "-key", f(n + ".key"), "-subj", `/CN=${cn} ${n}`, "-out", f(n + ".csr"));
    run("x509", "-req", "-in", f(n + ".csr"), ...(ca ? ["-CA", f(ca + ".pem"), "-CAkey", f(ca + ".key")] : ["-signkey", f(n + ".key")]), "-set_serial", String(Date.now()) + n.length, "-days", "3000", "-sha384", "-extfile", f(n + ".ext"), "-out", f(n + ".pem"));
    run("x509", "-in", f(n + ".pem"), "-outform", "der", "-out", f(n + ".der"));
    return readFileSync(f(n + ".der")).toString("base64");
  };
  key("root", "secp384r1"); key("middle", "secp384r1"); key("leaf", "prime256v1");
  const root = make("root", null, "basicConstraints=critical,CA:TRUE\n");
  const middle = make("middle", "root", `basicConstraints=critical,CA:TRUE\n${middleOid}=DER:0500\n`);
  const leaf = make("leaf", "middle", `basicConstraints=critical,CA:FALSE\n${leafOid}=DER:0500\n`);
  const k = createPrivateKey(readFileSync(f("leaf.key"))), b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const seal = (body, head = {}) => {
    const t = `${b64({ alg: "ES256", x5c: [leaf, middle, root], ...head })}.${b64({ signedDate: Date.now(), ...body })}`;
    return `${t}.${sign("sha256", Buffer.from(t), { key: k, dsaEncoding: "ieee-p1363" }).toString("base64url")}`;
  };
  const buy = (n, more = {}) => seal({ bundleId: "com.sofalark.app", productId: "com.sofalark.app.pro", type: "Non-Consumable", inAppOwnershipType: "PURCHASED", environment: "Production", transactionId: String(n), originalTransactionId: String(n), ...more });
  const screens = (n, quantity, more = {}) => buy(n, { productId: "com.sofalark.app.screen", type: "Consumable", quantity, ...more });
  const noticeOfScreens = (kind, n, quantity) => seal({ notificationType: kind, data: { signedTransactionInfo: screens(n, quantity, { revocationDate: Date.now() }) } });
  const notice = (kind, n) => seal({ notificationType: kind, data: { signedTransactionInfo: buy(n, { revocationDate: Date.now() }) } });
  return { root, middle, leaf, seal, buy, notice, screens, noticeOfScreens };
}

/** The real server code; only the mailbox, the clock and the root certificate are replaced. */
export async function startServer(apple, { port, mails = "95", review, testers, google = true, amazon = true } = {}) {
  const pair = generateKeyPairSync("rsa", { modulusLength: 2048, publicKeyEncoding: { type: "spki", format: "pem" }, privateKeyEncoding: { type: "pkcs8", format: "pem" } });
  const entry = `import { createApp } from "${here}src/app.js";
    import { verify } from "node:crypto";
    let skip = 0, down = false; const box = [], back = [], used = [];
    // A pretend Google: checks the signature like the real one, and reads what a purchase is from its token.
    const says = (o, status = 200) => new Response(JSON.stringify(o), { status });
    const ask = async (u, o = {}) => {
      if (down) return says({}, 503);
      if (u.startsWith("https://appstore-sdk.amazon.com/version/1.0/verifyReceiptId/developer/")) { // a pretend Amazon
        const x = u.split("/"), k = decodeURIComponent(x[7]), who = decodeURIComponent(x[9]), r = decodeURIComponent(x[11]); if (x.length !== 12) return says({}, 404);
        if (k !== "shared+key/1=") return says({}, 496);
        if (r.startsWith("unknown")) return says({}, 400);
        if (who.startsWith("stranger")) return says({}, 497);
        if (r.startsWith("over")) return says({}, 410);
        return says({ productId: r.startsWith("other") ? "coins" : r.startsWith("screens") ? "sofalark_screens_" + r[7] : "sofalark_pro", productType: r.startsWith("screens") ? "CONSUMABLE" : "ENTITLED", receiptId: r, cancelDate: r.startsWith("gone") || back.includes(r) ? 1 : null, testTransaction: r.startsWith("test") });
      }
      if (u === "https://oauth2.googleapis.com/token") {
        const [h, b, g] = new URLSearchParams(o.body).get("assertion").split("."), c = JSON.parse(Buffer.from(b, "base64url"));
        const fine = verify("sha256", Buffer.from(h + "." + b), ${JSON.stringify(pair.publicKey)}, Buffer.from(g, "base64url")) && c.iss === "reader@x.iam.gserviceaccount.com" && c.aud === u && c.scope.endsWith("/androidpublisher") && c.exp - c.iat === 3600;
        return fine ? says({ access_token: "pass", expires_in: 3599 }) : says({}, 401);
      }
      if (o.headers?.authorization !== "Bearer pass") return says({}, 401);
      const p = new URL(u).pathname.replace("/androidpublisher/v3/applications/com.sofalark.app/purchases/", "");
      if (p === "voidedpurchases") { const i = Number(new URL(u).searchParams.get("token") || 0); return says({ ...(back[i] ? { voidedPurchases: [{ purchaseToken: back[i] }] } : {}), ...(back[i + 1] ? { tokenPagination: { nextPageToken: String(i + 1) } } : {}) }); }
      const t = p.replace("productsv2/tokens/", ""); if (t.startsWith("unknown")) return says({}, 404);
      return says({ productLineItem: [{ productId: t.startsWith("other") ? "coins" : t.startsWith("screens") ? "screens_" + t[7] : "pro", productOfferDetails: { quantity: 1, consumptionState: used.includes(t) ? "CONSUMPTION_STATE_CONSUMED" : "CONSUMPTION_STATE_YET_TO_BE_CONSUMED" } }],
        purchaseStateContext: { purchaseState: t.startsWith("pending") ? "PENDING" : t.startsWith("gone") ? "CANCELLED" : "PURCHASED" }, ...(t.startsWith("test") ? { testPurchaseContext: { fopType: "TEST" } } : {}) });
    };
    const app = createApp({ ask, root: ${JSON.stringify(apple.root)}, clock: () => Date.now() + skip,
      send: async (env, to, m) => { if (to.startsWith("broken")) throw new Error("no"); box.push({ to, ...m }); } });
    export default { async fetch(req, env, ctx) {
      const u = new URL(req.url);
      if (u.pathname === "/test/mail") return Response.json(box);
      if (u.pathname === "/test/skip") { skip += Number(u.searchParams.get("ms")); return Response.json(skip); }
      if (u.pathname === "/test/night") { await app.scheduled({}, env); return Response.json(1); }
      if (u.pathname === "/test/void") { back.push(u.searchParams.get("token")); return Response.json(1); }
      if (u.pathname === "/test/use") { used.push(u.searchParams.get("token")); return Response.json(1); }
      if (u.pathname === "/test/google") { down = u.searchParams.get("up") !== "1"; return Response.json(1); }
      return app.fetch(req, env, ctx); } };`;
  const out = await build({ stdin: { contents: entry, resolveDir: here }, bundle: true, format: "esm", write: false, external: ["node:*"], logLevel: "error" });
  const mf = new Miniflare({ ...(port ? { port, host: "127.0.0.1" } : {}), workers: [{ config: { name: "accounts", compatibilityDate: "2026-12-01", compatibilityFlags: ["nodejs_compat"],
    manifest: { mainModule: "index.js", modulesRoot: here, modules: { "index.js": { type: "esm", contents: out.outputFiles[0].text } } },
    env: { DB: { type: "d1", id: "sofalark" }, CODE_KEY: { type: "json", value: "k".repeat(40) }, MAILS_A_DAY: { type: "json", value: mails }, ...(amazon ? { AMAZON_KEY: { type: "json", value: "shared+key/1=" } } : {}), ...(google ? { GOOGLE_KEY: { type: "json", value: JSON.stringify({ client_email: "reader@x.iam.gserviceaccount.com", private_key: pair.privateKey }) } } : {}), ...(testers ? { TEST_CODE: { type: "json", value: testers.code }, TEST_UNTIL: { type: "json", value: testers.until } } : {}), ...(review ? { REVIEW_CODE: { type: "json", value: review } } : {}) } } }] });
  const url = await mf.ready, db = await mf.getD1Database("DB");
  for (const m of readdirSync(here + "migrations").sort()) {
    const sql = readFileSync(`${here}migrations/${m}`, "utf8").replace(/--.*$/gm, "");
    for (const s of sql.split(";").map((x) => x.trim()).filter(Boolean)) await db.prepare(s).run();
  }
  const raw = async (path, { token, body, method = body === undefined ? "GET" : "POST", ip = "10.0.0.1" } = {}) => {
    const r = await mf.dispatchFetch(new URL(path, url), { method, headers: { "cf-connecting-ip": ip, ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body) });
    const t = await r.text();
    let j; try { j = JSON.parse(t); } catch { j = { text: t }; }
    return { status: r.status, ...j };
  };
  const post = (path, body = {}, token, ip) => raw(path, { body, token, ip });
  const mail = async () => (await raw("/test/mail", {}).then((r) => Object.keys(r).filter((k) => k !== "status").map((k) => r[k])));
  const last = async (to) => (await mail()).filter((m) => m.to === to).at(-1);
  const code = async (to) => /\d{6}/.exec((await last(to)).subject)[0];
  let n = 0;
  const phone = (name = "iPhone") => ({ device: `device-${String(++n).padStart(12, "0")}`, name, platform: "ios" });
  let ips = 0;
  /** v: 2 as the app does since 1.4, nothing as before. */
  const signin = async (email, d, v) => {
    const ip = `10.1.${++ips >> 8}.${ips & 255}`;
    await post("/v1/code", { email, v }, undefined, ip);
    return post("/v1/signin", { email, code: await code(email.trim().toLowerCase()), v, ...d }, undefined, ip);
  };
  return { mf, url, db, raw, post, mail, last, code, phone, signin, skip: (ms) => raw(`/test/skip?ms=${ms}`), night: () => raw("/test/night"), stop: () => mf.dispose() };
}
