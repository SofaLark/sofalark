"""Serves the made-up test films with jumping (Range), the way media servers do. python3 server.py <folder>"""
import http.server, os, re, subprocess, sys, time
ROOT = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    started = None
    def live(self):
        """A channel like the services have them: talks to the app only, sends it on to another address, a sliding list of pieces."""
        def say(code, body=b"", **h):
            self.send_response(code); self.send_header("Content-Length", str(len(body)))
            for k, v in h.items(): self.send_header(k.replace("_", "-"), v)
            self.end_headers(); self.wfile.write(body)
        if not self.headers.get("User-Agent", "").startswith("Sofalark/"): return say(407)
        if self.path.startswith("/live/"): return say(302, Location="http://127.0.0.1:8099/edge/7.m3u8?token=abc")
        if self.path != "/edge/7.m3u8?token=abc": return say(403)
        H.started = H.started or time.time()
        n = int((time.time() - H.started) / 4) % 60; rows = []
        for i in range(n, n + 5):
            if i and i % 15 == 0: rows.append("#EXT-X-DISCONTINUITY")
            rows += ["#EXTINF:4.0,", f"/live{i % 15:02d}.ts"]
        text = "\r\n".join(["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:4", f"#EXT-X-MEDIA-SEQUENCE:{n}"] + rows) + "\r\n"
        say(200, text.encode(), Content_Type="application/x-mpegurl")
    def do_GET(self):
        if self.path.startswith(("/live/", "/edge/")): return self.live()
        if self.path.startswith("/shoot/"): # what is on the simulator's screen now, film and subtitles included
            os.makedirs("shots", exist_ok=True)
            subprocess.run(["xcrun", "simctl", "io", "booted", "screenshot", "shots/" + os.path.basename(self.path) + ".png"])
            self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers(); return
        if self.path == "/guide.xml": # half an hour to two hours each, from an hour ago to the day after tomorrow
            t0 = int(time.time()) // 3600 * 3600 - 3600; f = lambda t: time.strftime("%Y%m%d%H%M%S +0000", time.gmtime(t)); o = ["<?xml version='1.0'?><tv>"]
            for c in range(1, 25):
                t = t0; i = 0
                while c != 4 and t < t0 + 50 * 3600:
                    n = [1800, 5400, 3600, 7200][(i + c) % 4]; o.append(f'<programme start="{f(t)}" stop="{f(t + n)}" channel="ch{c}"><title>{["Morning in the Harbour", "News at Noon", "The Garden Hour", "Two Kitchens", "Evening Match"][(i * 2 + c) % 5]}</title><desc>Made up for the test.</desc></programme>'); t += n; i += 1
            b = "".join(o + ["</tv>"]).encode(); self.send_response(200); self.send_header("Content-Type", "application/xml"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b); return
        if self.path.startswith("/gone/"): self.send_response(503); self.send_header("Content-Length", "0"); self.end_headers(); return
        stall = self.path.startswith("/stall/") # sends the first tenth, and then nothing more
        p = os.path.join(ROOT, os.path.basename(self.path.split("?")[0]))
        if self.path in ("/shelves.m3u", "/free.m3u", "/cast.m3u", "/guide.m3u"): p = os.path.join(os.path.dirname(os.path.abspath(__file__)), self.path[1:])
        if not os.path.isfile(p): self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
        size = os.path.getsize(p); a, b = 0, size - 1
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if m: a = int(m[1]); b = min(int(m[2]), b) if m[2] else b
        self.send_response(206 if m else 200)
        self.send_header("Content-Type", "video/mp4" if p.endswith("mp4") else "video/mp2t" if p.endswith(".ts") else "video/x-matroska"); self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(b - a + 1))
        if m: self.send_header("Content-Range", f"bytes {a}-{b}/{size}")
        self.end_headers()
        try:
            with open(p, "rb") as f:
                f.seek(a); left = b - a + 1
                while left > 0:
                    if stall and f.tell() > size / 10: time.sleep(60); return
                    d = f.read(min(65536, left))
                    if not d: break
                    self.wfile.write(d); left -= len(d)
        except (BrokenPipeError, ConnectionResetError): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
