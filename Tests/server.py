"""Serves the made-up test films with jumping (Range), the way media servers do. python3 server.py <folder>"""
import base64, http.server, json, os, re, subprocess, sys, time, urllib.parse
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
    def service(self):
        """A service with 40 channels: its guide file knows only the first, and that for two hours. Asked for alone, it knows every second one."""
        q = dict(urllib.parse.parse_qsl(urllib.parse.urlparse(self.path).query)); a = q.get("action"); t0 = int(time.time()) // 3600 * 3600; n = int(q.get("stream_id", 0)); b64 = lambda x: base64.b64encode(x.encode()).decode()
        if self.path.startswith("/xmltv.php"):
            f = lambda t: time.strftime("%Y%m%d%H%M%S +0000", time.gmtime(t)); return f"<?xml version='1.0'?><tv><programme start='{f(t0)}' stop='{f(t0 + 7200)}' channel='c1'><title>From the file</title></programme></tv>", "application/xml"
        return json.dumps({None: {"user_info": {"auth": 1, "status": "Active"}}, "get_live_categories": [{"category_id": "1", "category_name": "Quiet ones"}],
            "get_live_streams": [{"num": i, "name": f"Quiet {i}", "stream_id": i, "epg_channel_id": f"c{i}", "category_id": "1"} for i in range(1, 41)],
            "get_vod_categories": [{"category_id": "1", "category_name": "Films"}], "get_series_categories": [{"category_id": "1", "category_name": "Series"}],
            "get_vod_streams": [{"name": f"Film {i} ({2000 + i})", "stream_id": i, "container_extension": "mp4", "category_id": "1", "tmdb": str(i)} for i in range(1, 6)],
            "get_series": [{"name": "Lighthouse Road", "series_id": 1, "category_id": "1", "tmdb": "2", "cast": "Ada Vane, Tom Reed"}, {"name": "Coastline", "series_id": 2, "category_id": "1", "cast": "Ann O'Hara"}],
            "get_simple_data_table": {"epg_listings": [{"title": b64("Asked alone"), "description": "", "start_timestamp": str(t0 + i * 3600), "stop_timestamp": str(t0 + (i + 1) * 3600)} for i in range(-30, 30)] if n % 2 else []},
            "get_short_epg": {"epg_listings": []}}.get(a, [])), "application/json"
    def do_GET(self):
        if self.path.startswith(("/player_api.php", "/xmltv.php")):
            t, kind = self.service(); b = t.encode(); self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b); return
        if self.path.startswith(("/live/", "/edge/")): return self.live()
        if self.path.startswith("/people/"): # who is in which film, as on the website
            b = {"to": "Tom Reed\tm1 m3 m999\nTommy Lane\tm4\nTom Nobody\tm5555\n"}.get(self.path[8:10], "").encode(); print("PEOPLE", self.path, flush=True)
            self.send_response(200 if b else 404); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b); return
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
        # drop: takes two seconds to answer, as real ones do, and ends every connection after a third of the film. slow: half as fast as the film plays (they are a minute long)
        drop, slow = self.path.startswith("/drop/"), self.path.startswith("/slow/")
        if drop: time.sleep(2); print("DROP", self.headers.get("Range"), flush=True)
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
                f.seek(a); left = b - a + 1; t0 = time.time(); sent = 0
                while left > 0:
                    if stall and f.tell() > size / 10: time.sleep(60); return
                    d = f.read(min(16384 if slow else 65536, left))
                    if not d: break
                    self.wfile.write(d); left -= len(d); sent += len(d)
                    if drop and sent > size / 3: self.close_connection = True; return
                    if slow and (wait := sent / (size / 60 * .5) - (time.time() - t0) - 12) > 0: time.sleep(wait) # the first twelve seconds of that at once
        except (BrokenPipeError, ConnectionResetError): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
