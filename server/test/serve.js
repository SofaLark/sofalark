// For the app's own tests: the server on port 8788, and on 8789 a pretend App Store (/buy?n=1, /refund?n=1).
import { createServer } from "node:http";
import { fakeApple, startServer } from "./world.js";
const apple = fakeApple(), w = await startServer(apple, { port: 8788, mails: "100000" });
createServer(async (req, res) => {
  const u = new URL(req.url, "http://x"), n = u.searchParams.get("n");
  if (u.pathname === "/refund") await w.post("/v1/apple", { signedPayload: apple.notice("REFUND", n) });
  res.end(u.pathname === "/buy" ? apple.buy(n) : "ok");
}).listen(8789, "127.0.0.1", () => console.log("ready"));
