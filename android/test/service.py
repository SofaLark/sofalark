"""A made-up media service for trying the app out: channels, films, series, a guide. python3 service.py <folder with film.mp4, subs.mkv, live.ts, p1-6.jpg, c1-6.jpg; noindex.mkv, a film whose index is gone, for the second season>
python3 service.py <folder> 8079 is a second one, for trying the backup server out.
Login: any address of this computer on port 8077 (the emulator sees it as 10.0.2.2:int(sys.argv[2]) if len(sys.argv) > 2 else 8077), viewer / sofa."""
import base64, http.server, json, os, re, sys, time, urllib.parse
ROOT = sys.argv[1]
PEOPLE = {"to.tsv": "Tom Reed\tm1 m2 s2 m999\nTommy Lane\tm3\nTom Nobody\tm5555\n", "ad.tsv": "Ada Vane\tm1 m4\n", "re.tsv": "Tom Reed\tm1 m2 s2 m999\n"}
SHOWS = ["Morning in the Harbour", "News at Noon", "The Garden Hour", "Two Kitchens", "Lighthouse Stories", "Evening Match", "Night Train"]
CHANNELS = ["Harbour One", "Sofa Sports", "News Coast", "Kids Corner", "Movie Nook", "Nature View"]
FILMS = ["The Quiet Harbour (2021)", "Lamp and Shadow (2019)", "Northern Mile (2024)", "Paper Boats (2018)", "A Winter Garden (2023)", "Seven Kettles (2020)"]
COUNTRIES = [f"{c} | {n}" for c in ("USA", "Canada", "UK", "France") for n in ("News", "Kids", "Movies")]
PACE = [0.0]; WAYS = [0, 0]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): print(time.strftime("%H:%M:%S"), self.command, re.sub(r"(username|password)=[^&]*", r"\1=x", self.path), self.headers.get("Range", ""), flush=True)
    def say(self, code, body=b"", kind="application/json", **h):
        if not isinstance(body, bytes): body = json.dumps(body).encode()
        self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
        for k, v in h.items(): self.send_header(k.replace("_", "-"), v)
        self.end_headers(); self.command == "HEAD" or self.wfile.write(body)
    def do_HEAD(self): self.do_GET()
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query)); me = "http://" + self.headers["Host"]
        if u.path in ("/player_api.php", "/xmltv.php"):
            if (q.get("username"), q.get("password")) != ("viewer", "sofa"): return self.say(200, {"user_info": {"auth": 0}})
            if u.path == "/xmltv.php": return self.guide()
            return self.say(200, self.api(q, me))
        p = u.path.split("/")
        if p[1] == "pace": PACE[0] = float(p[2]); return self.say(200, "ok") # /pace/0.7: films come in at 0.7 times what they need. 0: as fast as it goes
        if p[1] == "gone": WAYS[1] = WAYS[0]; return self.say(200, "ok") # /gone: the addresses given so far are no good any more
        if p[1] == "people": # PEOPLE_AT=http://127.0.0.1:8077/people/ when building the test app
            print("PEOPLE", p[2], flush=True); return self.say(200, PEOPLE[p[2]].encode(), "text/tab-separated-values") if p[2] in PEOPLE else self.say(404)
        if p[1] == "live":
            if p[-1].startswith("6."): return self.say(404)
            if p[-1].startswith("5."): return self.say(407) # what one real service says for channels that are out of order
            if p[-1].startswith("4."): time.sleep(60); return # never answers
            if p[-1].startswith("3."): time.sleep(9) # slow, but it comes
            if os.environ.get("SLOW") and p[-1].endswith(".ts"): time.sleep(12) # SLOW=1: plain streams take their time to begin, as at some real services
            if p[-1] in ("1.m3u8", "2.m3u8"): return self.say(302, Location=me + "/edge/live.m3u8")
            if p[-1].endswith("m3u8"): return self.say(404)
            if len(p) == 5: return self.say(302, Location=me + "/edge/live.ts")
        if p[1] == "edge" and p[2] == "live.m3u8": # the last four pieces of ten seconds; hls/0.ts and on: ffmpeg -i live.ts -c copy -f segment -segment_time 10
            n = int(time.time()) // 10; all_ = len([f for f in os.listdir(os.path.join(ROOT, "hls")) if f.endswith(".ts")])
            return self.say(200, "\n".join(["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:11", f"#EXT-X-MEDIA-SEQUENCE:{n - 4}"] + [x for i in range(n - 4, n) for x in ((["#EXT-X-DISCONTINUITY"] if i % all_ == 0 else []) + ["#EXTINF:10.0,", f"{i % all_}.ts"])] + [""]).encode(), "application/x-mpegURL")
        if p[1] == "edge" and p[2] != "live.ts": return self.stream(os.path.join(ROOT, "hls", os.path.basename(p[2])), False)
        if p[1] == "edge": return self.stream(os.path.join(ROOT, "live.ts"), True)
        f = {"movie": "subs.mkv" if p[-1].endswith("mkv") else "film.mp4", "series": "noindex.mkv" if p[-1].endswith("mkv") else "film.mp4"}.get(p[1], p[-1])
        if p[1] in ("movie", "series"): print("LONG WAY", self.headers.get("Range"), flush=True); time.sleep(2); WAYS[0] += 1; return self.say(302, Location=f"{me}/file/{WAYS[0]}/{os.path.basename(f)}") # as real services do
        if p[1] == "file":
            print("FILE", p[2], self.headers.get("Range"), flush=True)
            if int(p[2]) <= WAYS[1]: return self.say(403)
        self.stream(os.path.join(ROOT, os.path.basename(f)), False)
    def api(self, q, me):
        a = q.get("action"); cat = lambda *n: [{"category_id": str(i + 1), "category_name": x} for i, x in enumerate(n)]
        return {None: {"user_info": {"auth": 1, "status": "Active", "exp_date": None}}, "get_live_categories": cat("General", "Sport", *COUNTRIES, "Games tonight", "Quiet ones"), "get_vod_categories": cat("EN | Drama", "EN | Netflix", "Family"), "get_series_categories": cat("Series", "Disney+ Series"),
            "get_live_streams": [{"num": i + 1, "name": n, "stream_id": i + 1, "stream_icon": f"{me}/c{i+1}.jpg", "epg_channel_id": f"ch{i+1}", "category_id": "2" if i == 1 else "1"} for i, n in enumerate(CHANNELS) if q.get("category_id") in (None, "2" if i == 1 else "1")] + self.more(me, q),
            "get_vod_streams": [{"name": n, "stream_id": i + 1, "stream_icon": f"{me}/p{i+1}.jpg", "container_extension": "mkv" if i == 1 else "mp4", "category_id": str(i % 3 + 1), "rating": str(6 + i / 2), "tmdb": str(i + 1), "added": str(1700000000 + i)} for i, n in enumerate(FILMS)],
            "get_series": [{"name": n, "series_id": i + 1, "cover": f"{me}/p{6-i}.jpg", "category_id": str(i % 2 + 1), "last_modified": "1700000000", "tmdb": str(i + 1), "cast": ["Ada Vane, Tom Reed", "", "Ann O'Hara, Tom Reed"][i]} for i, n in enumerate(["Lighthouse Road", "The Night Shift", "Coastline"])],
            "get_vod_info": {"info": {"plot": "A keeper returns to the harbour she left as a girl, and finds the light still burning.", "genre": "Drama", "cast": "Ada Vane, Tom Reed", "director": "I. Marsh", "duration_secs": 240}},
            "get_series_info": {"info": {"plot": "Five keepers, one road.", "genre": "Drama"}, "episodes": {str(s): [{"id": str(s * 100 + n), "episode_num": n, "title": f"Part {n}", "container_extension": "mkv" if s == 2 else "mp4", "season": s, "info": {"duration_secs": 1320 if s == 2 else 240, "plot": "The storm comes closer."}} for n in range(1, 5)] for s in (1, 2)}},
            "get_short_epg": {"epg_listings": []}, "get_simple_data_table": {"epg_listings": self.whole(q)}}.get(a, [])
    def more(self, me, q):
        """Two channels in each country's groups, and a group whose channels are called after the match that is on: the names change every minute."""
        o = [{"num": 100 + 2 * i + j, "name": f"{c.split(' | ')[-1]} {j + 1}", "stream_id": 100 + 2 * i + j, "category_id": str(i + 3)} for i, c in enumerate(COUNTRIES) for j in (0, 1)]
        o += [{"num": 200 + j, "name": f"Game {j + 1}: started {time.strftime('%H:%M')}", "stream_id": 200 + j, "category_id": str(len(COUNTRIES) + 3)} for j in range(4)]
        # nothing in the guide file; every second one is known when asked for alone
        o += [{"num": 300 + j, "name": f"Quiet {j}", "stream_id": 300 + j, "category_id": str(len(COUNTRIES) + 4)} for j in range(60)]
        return [x for x in o if q.get("category_id") in (None, x["category_id"])]
    def whole(self, q):
        """What the service knows of one channel by itself: more than its guide file, for the odd ones."""
        n = int(q.get("stream_id", 0)); t0 = int(time.time()) // 3600 * 3600 - 3600; b = lambda x: base64.b64encode(x.encode()).decode()
        return [] if not (100 <= n < 200 or 300 <= n < 400) or n % 2 else [{"title": b(SHOWS[(i + n) % 7]), "description": b("Asked for alone."), "start_timestamp": str(t0 + i * 3600), "stop_timestamp": str(t0 + (i + 1) * 3600)} for i in range(30)]
    def guide(self):
        t0 = int(time.time()) // 3600 * 3600 - 3600; f = lambda t: time.strftime("%Y%m%d%H%M%S +0000", time.gmtime(t)); o = ["<?xml version='1.0'?><tv>"]
        for c in range(5):
            for i in range(14): o.append(f'<programme start="{f(t0 + i * 5400)}" stop="{f(t0 + (i + 1) * 5400)}" channel="ch{c+1}"><title>{SHOWS[(i + c) % 7]}</title><desc>Made up for the test.</desc></programme>')
        self.say(200, "".join(o + ["</tv>"]).encode(), "application/xml")
    def stream(self, p, live):
        if not os.path.isfile(p): return self.say(404)
        size = os.path.getsize(p); a, b = 0, size - 1; m = None if live else re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if m: a = int(m[1]); b = min(int(m[2]), b) if m[2] else b
        self.send_response(206 if m else 200); self.send_header("Content-Type", {"mp4": "video/mp4", ".ts": "video/mp2t", "jpg": "image/jpeg"}.get(p[-3:], "video/x-matroska"))
        if live: self.send_header("Connection", "close"); self.close_connection = True
        else: self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(b - a + 1))
        if m: self.send_header("Content-Range", f"bytes {a}-{b}/{size}")
        self.end_headers()
        if self.command == "HEAD": return
        try:
            with open(p, "rb") as f:
                f.seek(a); left = b - a + 1; t = time.time(); sent = 0; rate = size / 600 * 1.0
                while left > 0:
                    d = f.read(min(32768, left)); self.wfile.write(d); left -= len(d); sent += len(d)
                    if not live and PACE[0] and p.endswith(("film.mp4", "subs.mkv")): time.sleep(len(d) / (size / 240 * PACE[0]))
                    if live and (ahead := sent / rate - (time.time() - t) - 10) > 0: time.sleep(ahead) # ten seconds at once, then as it comes
        except (BrokenPipeError, ConnectionResetError): pass
http.server.ThreadingHTTPServer(("0.0.0.0", int(sys.argv[2]) if len(sys.argv) > 2 else 8077), H).serve_forever()
