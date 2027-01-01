// For the app's own tests: the server on port 8788, and on 8789 a pretend App Store (/buy?n=1, /refund?n=1).
import { createServer } from "node:http";
import { fakeApple, startServer } from "./world.js";
const apple = fakeApple(), w = await startServer(apple, { port: 8788, mails: "100000" });
createServer(async (req, res) => {
  const u = new URL(req.url, "http://x"), n = u.searchParams.get("n");
  if (u.pathname === "/refund") await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", n) });
  if (u.pathname === "/buyer") { // somebody who bought Pro and has it on two phones
    const e = u.searchParams.get("email"), s = await w.signin(e, w.phone("Living room"), 2);
    await w.post("/v1/purchase", { receipt: apple.buy(String(Date.now())) }, s.token); await w.signin(e, w.phone("iPhone"), 2);
    if (u.searchParams.get("adds")) await w.post("/v1/members/add", { email: u.searchParams.get("adds") }, s.token);
  }
  if (u.pathname === "/friend") await w.signin(u.searchParams.get("email"), w.phone("Sam's phone"), 2); // somebody signs in on a phone of their own
  if (u.pathname === "/code") return res.end(await w.code(u.searchParams.get("email")));
  if (u.pathname === "/void") { await w.raw(`/test/void?token=${u.searchParams.get("token")}`); await w.night(); } // money back at Google Play
  if (u.pathname === "/google") await w.raw(`/test/google?up=${u.searchParams.get("up")}`); // 0: Google doesn't answer
  if (u.pathname === "/screens") return res.end(apple.screens(n, Number(u.searchParams.get("count"))));
  res.end(u.pathname === "/buy" ? apple.buy(n) : "ok");
}).listen(8789, "127.0.0.1", () => console.log("ready"));
