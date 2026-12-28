"""A make-believe TV without AirPlay: answers the search, takes an address, and "plays" it: time runs. Ignores the first jump, as TVs do
that are still loading. python3 tv.py"""
import http.server, re, socket, threading, time, urllib.request
S = {"url": None, "state": "STOPPED", "base": 0.0, "since": 0.0, "jumps": 0}
at = lambda: S["base"] + (time.time() - S["since"] if S["state"] == "PLAYING" else 0)
clock = lambda s: "%d:%02d:%02d" % (s // 3600, s // 60 % 60, s % 60)
def search():
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); u.bind(("0.0.0.0", 1900))
    while True:
        d, a = u.recvfrom(2000)
        if d.startswith(b"M-SEARCH"): u.sendto(b"HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:8200/tv.xml\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\nUSN: uuid:fake\r\n\r\n", a)
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def say(self, text, code=200):
        b = text.encode(); self.send_response(code); self.send_header("Content-Type", "text/xml"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.say("<root><device><friendlyName>Living room TV</friendlyName><UDN>uuid:fake</UDN><serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/ctl</controlURL></service></serviceList></device></root>")
    def do_POST(self):
        x = self.rfile.read(int(self.headers["Content-Length"])).decode(); a = re.sub(r'.*#|"', "", self.headers["SOAPACTION"]); tag = lambda t: (re.search(f"(?s)<{t}[^>]*>(.*?)</{t}>", x) or [None, ""])[1]; out = ""
        if not a.startswith("Get"): print("TV", a, tag("Target"), re.sub(r"//.*/", "//.../", tag("CurrentURI")), flush=True)
        if a == "SetAVTransportURI":
            u = tag("CurrentURI").replace("&amp;", "&")
            try: urllib.request.urlopen(u, timeout=5).read(100)
            except Exception: return self.say("<errorDescription>Resource not found</errorDescription>", 500)
            S.update(url=u, state="STOPPED", base=0.0, jumps=0)
        elif a == "Play": S.update(since=time.time(), state="PLAYING")
        elif a == "Pause": S.update(base=at(), state="PAUSED_PLAYBACK")
        elif a == "Stop": S.update(state="STOPPED", url=None)
        elif a == "Seek":
            S["jumps"] += 1; h, m, s = map(int, tag("Target").split(":"))
            if S["jumps"] > 1: S.update(base=h * 3600 + m * 60 + s, since=time.time())
        elif a == "GetTransportInfo": out = f"<CurrentTransportState>{S['state']}</CurrentTransportState>"
        elif a == "GetPositionInfo": out = f"<TrackDuration>0:05:00</TrackDuration><RelTime>{clock(at())}</RelTime>"
        self.say(out)
threading.Thread(target=search, daemon=True).start()
http.server.ThreadingHTTPServer(("0.0.0.0", 8200), H).serve_forever()
