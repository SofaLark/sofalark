import java.io.*;
import java.net.*;
import java.util.regex.*;

/**
 * A make-believe TV for trying casting out inside the emulator (its network has no other devices). Answers the search, takes
 * an address, fetches it and "plays" it: time runs, and what it was sent is printed. Refuses addresses that aren't in its own
 * network when started with "picky", as some Samsung TVs do. "deaf": says yes to every jump and stays where it is. "slow": the same
 * for its first six seconds, while it loads. "samsung": picky, looks at the film before it answers and says no when that takes more
 * than 8 seconds. "gives up": says yes to a plain stream (.ts) and stops a moment later. "asks": the viewer has to allow the phone
 * first, which takes 10 seconds. "locked": takes nothing new while it plays. "hidden": hears no search, as behind many routers, and is where Samsung TVs are (9197/dmr); run it
 * on the computer, which the emulator sees as its neighbour 10.0.2.2.
 * javac, d8, adb push, then: CLASSPATH=/data/local/tmp/tv.jar app_process / FakeTv [picky|deaf|slow] [length in seconds]
 */
public class FakeTv {
    static volatile String url, state = "STOPPED"; static volatile boolean deaf, slow, allowed; static volatile String kind = ""; static volatile long begun; static volatile long base, since; static volatile long length = 240;
    static long at() { return state.equals("PLAYING") ? base + (System.currentTimeMillis() - since) : base; }
    static void say(String s) { System.out.println(new java.text.SimpleDateFormat("HH:mm:ss").format(new java.util.Date()) + " " + s); }
    static String time(long ms) { long s = ms / 1000; return String.format("%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60); }
    static String tag(String x, String t) { Matcher m = Pattern.compile("(?s)<" + t + "[^>]*>(.*?)</" + t + ">").matcher(x); return m.find() ? m.group(1) : ""; }
    public static void main(String[] a) throws Exception {
        if (a.length > 0) kind = a[0]; final boolean picky = kind.equals("picky") || kind.equals("samsung"); deaf = a.length > 0 && a[0].equals("deaf"); slow = a.length > 0 && a[0].equals("slow"); if (a.length > 1) length = Long.parseLong(a[1]);
        String ip = null; NetworkInterface net = null;
        for (NetworkInterface n : java.util.Collections.list(NetworkInterface.getNetworkInterfaces())) for (InetAddress x : java.util.Collections.list(n.getInetAddresses())) if (x instanceof Inet4Address && !x.isLoopbackAddress() && (ip == null || n.getName().startsWith("wlan"))) { ip = x.getHostAddress(); net = n; }
        final boolean hidden = kind.equals("hidden"); final int door = hidden ? 9197 : 8200; final String me = "http://" + ip + ":" + door; say("TV at " + me + " on " + net.getName() + (picky ? ", picky" : ""));
        if (!hidden) search(net, me);
        ServerSocket s = new ServerSocket(door);
        while (true) { Socket c = s.accept(); new Thread(() -> { try { answer(c, picky); } catch (Exception e) { say("answer: " + e); } finally { try { c.close(); } catch (IOException e) { } } }).start(); }
    }
    static void search(NetworkInterface net, String me) throws Exception {
        final MulticastSocket m = new MulticastSocket(1900); m.joinGroup(new InetSocketAddress("239.255.255.250", 1900), net);
        new Thread(() -> { try { while (true) {
            DatagramPacket p = new DatagramPacket(new byte[2000], 2000); m.receive(p); String q = new String(p.getData(), 0, p.getLength());
            if (!q.startsWith("M-SEARCH")) continue;
            byte[] r = ("HTTP/1.1 200 OK\r\nLOCATION: " + me + "/tv.xml\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\nUSN: uuid:fake\r\n\r\n").getBytes();
            new DatagramSocket().send(new DatagramPacket(r, r.length, p.getSocketAddress()));
        } } catch (Exception e) { say("search: " + e); } }).start();
    }
    static void answer(Socket c, boolean picky) throws Exception {
        DataInputStream in = new DataInputStream(new BufferedInputStream(c.getInputStream())); String first = in.readLine(), l, act = ""; int n = 0; if (first == null) return;
        while ((l = in.readLine()) != null && !l.isEmpty()) { String k = l.toLowerCase(); if (k.startsWith("content-length:")) n = Integer.parseInt(l.substring(15).trim()); if (k.startsWith("soapaction")) act = l.replaceAll(".*#|\"", ""); }
        byte[] b = new byte[n]; in.readFully(b); String x = new String(b, "UTF-8"), out = ""; int code = 200;
        if (first.contains("/tv.xml") || first.contains("/dmr")) out = "<root><device><friendlyName>Living room TV</friendlyName><UDN>uuid:fake</UDN><serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/ctl</controlURL></service></serviceList></device></root>";
        else {
            if (!act.startsWith("Get")) say(act + " " + (act.equals("Seek") ? tag(x, "Target") : ""));
            switch (act) {
                case "SetAVTransportURI":
                    String u = tag(x, "CurrentURI").replace("&amp;", "&");
                    if (picky && u.contains("8077")) { code = 500; out = "<errorDescription>Resource not found</errorDescription>"; say("refused, not from my own network"); break; }
                    if (kind.equals("locked") && !state.equals("STOPPED")) { code = 500; out = "<errorDescription>Transport is locked</errorDescription>"; say("refused, still playing"); break; }
                    if (kind.equals("asks") && !allowed) { allowed = true; say("asking the viewer"); Thread.sleep(10000); }
                    if (kind.equals("samsung")) { long t0 = System.currentTimeMillis(); try { HttpURLConnection h = (HttpURLConnection) new URL(u).openConnection(); h.setReadTimeout(8000); h.setConnectTimeout(4000); int r = h.getResponseCode(), first1 = h.getInputStream().read(); h.disconnect(); say("looked: " + r + " " + h.getContentType() + " after " + (System.currentTimeMillis() - t0) + " ms"); }
                        catch (Exception e) { code = 500; out = "<errorDescription>Resource not found</errorDescription>"; say("refused after " + (System.currentTimeMillis() - t0) + " ms: " + e.getClass().getSimpleName()); break; } }
                    url = u; base = 0; state = "STOPPED"; say("address " + u.replaceAll("//.*/", "//.../") + " " + tag(x, "CurrentURIMetaData").replaceAll("(?s).*protocolInfo=(.{0,90}).*", "$1")); break;
                case "Play": if (state.equals("STOPPED")) begun = System.currentTimeMillis(); since = System.currentTimeMillis(); if (state.equals("STOPPED")) fetch(url); state = "PLAYING"; if (kind.equals("gives")  && url.contains(".ts")) { state = "TRANSITIONING"; new Thread(() -> { try { Thread.sleep(2000); } catch (Exception e) { } state = "STOPPED"; say("gave up"); }).start(); } break;
                case "Pause": base = at(); state = "PAUSED_PLAYBACK"; break;
                case "Stop": state = "STOPPED"; url = null; break;
                case "Seek": if (deaf || slow && System.currentTimeMillis() - begun < 6000) { say("(stays at " + time(at()) + ")"); break; } String[] t = tag(x, "Target").split(":"); base = (Integer.parseInt(t[0]) * 3600L + Integer.parseInt(t[1]) * 60 + Integer.parseInt(t[2])) * 1000; since = System.currentTimeMillis(); break;
                case "GetTransportInfo": if (at() > length * 1000) { state = "STOPPED"; base = 0; } out = "<CurrentTransportState>" + state + "</CurrentTransportState>"; break;
                case "GetPositionInfo": out = "<TrackDuration>" + time(length * 1000) + "</TrackDuration><RelTime>" + time(at()) + "</RelTime>"; break;
            }
        }
        byte[] r = out.getBytes("UTF-8"); c.getOutputStream().write(("HTTP/1.1 " + code + " X\r\nContent-Type: text/xml\r\nContent-Length: " + r.length + "\r\nConnection: close\r\n\r\n").getBytes()); c.getOutputStream().write(r); c.getOutputStream().flush();
    }
    static void fetch(final String u) {
        new Thread(() -> { try {
            HttpURLConnection h = (HttpURLConnection) new URL(u).openConnection(); say("fetch: " + h.getResponseCode() + " " + h.getContentType() + " length " + h.getHeaderField("Content-Length") + " ranges " + h.getHeaderField("Accept-Ranges"));
            InputStream i = h.getInputStream(); ByteArrayOutputStream head = new ByteArrayOutputStream(); byte[] b = new byte[65536]; long t = 0; int n; FileOutputStream f = new FileOutputStream("/data/local/tmp/got.bin"); long t0 = System.currentTimeMillis();
            while (u.equals(url) && (n = i.read(b)) > 0) { if (t < 12000000) f.write(b, 0, n); t += n; if (t > 12000000) Thread.sleep(200); }
            f.close(); h.disconnect(); say("got " + t / 1024 + " KB in " + (System.currentTimeMillis() - t0) + " ms");
        } catch (Exception e) { say("fetch: " + e); } }).start();
    }
}
