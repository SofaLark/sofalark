package com.sofalark.app.cast;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import java.io.IOException;
import java.net.DatagramSocket;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;

/**
 * The home network, for talking to TVs. A phone often has a second way out (mobile data when the Wi-Fi is weak, or a VPN) and
 * Android then sends everything there, where no TV is: so TVs are always spoken to over the Wi-Fi itself, when the phone allows it.
 */
public final class Lan {
    private Lan() {}
    private static volatile Network home;
    /** This phone's address in the home network, or null when it isn't in one. */
    static volatile Inet4Address mine;
    static volatile int prefix = 24;
    public static volatile boolean vpn;
    /** The VPN keeps the app away from the Wi-Fi. */
    public static volatile boolean shut;

    /** Looks what the phone is connected to now. */
    @SuppressWarnings("deprecation")
    public static void look(Context context) {
        Network found = null; Inet4Address address = null; int bits = 24; boolean tunnel = false;
        ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
        try {
            for (Network n : cm.getAllNetworks()) {
                NetworkCapabilities c = cm.getNetworkCapabilities(n);
                if (c == null) continue;
                if (c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) { tunnel = true; continue; }
                if (!c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) continue;
                LinkProperties p = cm.getLinkProperties(n);
                if (p == null || found != null) continue;
                for (LinkAddress a : p.getLinkAddresses()) if (a.getAddress() instanceof Inet4Address) { found = n; address = (Inet4Address) a.getAddress(); bits = a.getPrefixLength(); break; }
            }
        } catch (RuntimeException e) { /* some phones are strict here: as if there were only one network */ }
        boolean closed = false;
        if (found != null) try (DatagramSocket s = new DatagramSocket()) { found.bindSocket(s); } catch (IOException e) { found = null; closed = true; }
        if (address == null) try { // the TV may be in this phone's own hotspot, which isn't listed as a network
            for (java.net.NetworkInterface i : java.util.Collections.list(java.net.NetworkInterface.getNetworkInterfaces())) {
                if (address != null || !i.isUp() || !i.getName().matches("(wlan|swlan|softap|ap|eth)[0-9_a-z]*")) continue;
                for (java.net.InterfaceAddress a : i.getInterfaceAddresses()) if (a.getAddress() instanceof Inet4Address && a.getAddress().isSiteLocalAddress()) { address = (Inet4Address) a.getAddress(); bits = a.getNetworkPrefixLength(); }
            }
        } catch (IOException | RuntimeException e) { /* then there is none */ }
        home = found; mine = address; prefix = bits; vpn = tunnel; shut = closed;
    }

    static void bind(DatagramSocket s) { Network n = home; if (n != null) try { n.bindSocket(s); } catch (IOException e) { /* the usual way, then */ } }

    static HttpURLConnection open(String url) throws IOException {
        Network n = home;
        return (HttpURLConnection) (n == null ? new URL(url).openConnection() : n.openConnection(new URL(url)));
    }

    /** Whether something listens there. */
    static boolean listens(InetAddress a, int port, int ms) {
        try (Socket s = new Socket()) {
            Network n = home;
            if (n != null) n.bindSocket(s);
            s.connect(new InetSocketAddress(a, port), ms);
            return true;
        } catch (IOException e) { return false; }
    }

    /** The other addresses of the home network; at most the 254 around this phone's. */
    static List<InetAddress> neighbours() {
        List<InetAddress> all = new ArrayList<>();
        Inet4Address me = mine;
        if (me == null) return all;
        byte[] b = me.getAddress();
        int ip = (b[0] & 255) << 24 | (b[1] & 255) << 16 | (b[2] & 255) << 8 | b[3] & 255;
        int bits = Math.min(30, Math.max(24, prefix)), size = 1 << (32 - bits), first = ip & -size;
        for (int i = 1; i < size - 1; i++) {
            int x = first + i;
            if (x == ip) continue;
            try { all.add(InetAddress.getByAddress(new byte[] {(byte) (x >> 24), (byte) (x >> 16), (byte) (x >> 8), (byte) x})); } catch (IOException e) { /* always four bytes */ }
        }
        return all;
    }
}
