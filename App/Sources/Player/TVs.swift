import Foundation
import SofalarkCore
import SwiftUI

/// A TV that takes films over DLNA, as most Samsung, LG, Sony and Philips TVs do, also those without AirPlay.
struct TV: Identifiable, Equatable, Sendable {
    let id: String, name: String, control: URL, service: String
    /// Where it describes itself, for finding it again.
    let place: URL
}

/// Finds such TVs and talks to them. The usual way is to call out to the whole Wi-Fi at once, for which Apple wants a special permission.
/// So every address in the Wi-Fi is asked by itself: the TVs answer that as well.
enum Dlna {
    /// What a search was like.
    struct Look: Sendable { var tvs: [TV] = [], answered = 0 }

    /// [at]: only this address, as the viewer typed it. [blocked] hears whether iOS lets the app into the home network at all: the first
    /// time it asks the viewer, and says no until "Allow" is chosen.
    static func find(at: String? = nil, blocked: @escaping @Sendable (Bool) -> Void) async -> Look {
        let hosts = at.map { number($0).map { [$0] } ?? [] } ?? neighbours()
        let places = await Task.detached(priority: .userInitiated) { ask(hosts, 4, blocked) }.value
        var l = Look(tvs: await describe(places), answered: places.count)
        guard l.tvs.isEmpty || at != nil else { return l }
        // Some TVs only answer a call to the whole Wi-Fi, which Apple doesn't let every app send. Samsung's and Sony's always describe themselves at the same place.
        let near = at != nil ? hosts : hosts.filter { $0 & 0xFFFF_FF00 == (wifi()?.me ?? 0) & 0xFFFF_FF00 }
        let more = await Task.detached(priority: .userInitiated) { knock(near) }.value
        for t in await describe(more) where !l.tvs.contains(where: { $0.id == t.id }) { l.tvs.append(t) }
        l.answered += more.count
        return l
    }
    static func describe(_ places: Set<URL>) async -> [TV] {
        await withTaskGroup(of: TV?.self) { g in
            for p in places { g.addTask { await describe(p) } }
            var out: [TV] = []
            for await t in g { if let t = t, !out.contains(where: { $0.id == t.id }) { out.append(t) } }
            return out
        }
    }

    static func number(_ ip: String) -> UInt32? {
        let p = ip.split(separator: ".", omittingEmptySubsequences: false).map { UInt32($0) ?? 256 }
        return p.count == 4 && p.allSatisfy { $0 < 256 } ? p.reduce(0) { $0 << 8 | $1 } : nil
    }
    static func text(_ n: UInt32) -> String { "\(n >> 24).\(n >> 16 & 255).\(n >> 8 & 255).\(n & 255)" }

    /// This phone's address in the Wi-Fi and the size of its network; whether a VPN is on.
    static func networks() -> (wifi: (me: UInt32, mask: UInt32)?, vpn: Bool) {
        var list: UnsafeMutablePointer<ifaddrs>?, home: (me: UInt32, mask: UInt32)?, vpn = false
        guard getifaddrs(&list) == 0 else { return (nil, false) }
        defer { freeifaddrs(list) }
        var i = list
        while let x = i {
            defer { i = x.pointee.ifa_next }
            guard let a = x.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: x.pointee.ifa_name)
            if ["utun", "ipsec", "ppp", "tap"].contains(where: { name.hasPrefix($0) }) { vpn = true } // iOS has such ones for itself too, but without an address of this kind
            func n(_ p: UnsafeMutablePointer<sockaddr>) -> UInt32 { p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) } }
            if name == "en0", let m = x.pointee.ifa_netmask { home = (n(a), n(m)) }
        }
        return (home, vpn)
    }
    private static func wifi() -> (me: UInt32, mask: UInt32)? { networks().wifi }
    private static func neighbours() -> [UInt32] {
        var hosts: [UInt32] = []
        if let w = wifi() {
            let mask = w.mask | 0xFFFF_FC00 // at most a thousand
            let net = w.me & mask, last = net | ~mask
            if last > net + 1 { hosts = Array((net + 1)..<last).filter { $0 != w.me } }
        }
        #if targetEnvironment(simulator)
        hosts.append(0x7F00_0001) // the tests' made-up TV
        #endif
        return hosts
    }

    private static func address(_ h: UInt32, _ port: UInt16) -> sockaddr_in {
        var to = sockaddr_in()
        to.sin_family = sa_family_t(AF_INET); to.sin_port = port.bigEndian; to.sin_addr.s_addr = h.bigEndian; to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        return to
    }
    /// Over the Wi-Fi itself, also while a VPN or mobile data is the usual way out.
    private static func overWifi(_ s: Int32, _ hosts: [UInt32]) {
        guard !hosts.contains(0x7F00_0001) else { return }
        var n = if_nametoindex("en0")
        if n != 0 { setsockopt(s, IPPROTO_IP, IP_BOUND_IF, &n, socklen_t(MemoryLayout<UInt32>.size)) }
    }

    /// The addresses of the descriptions of everything that answers.
    private static func ask(_ hosts: [UInt32], _ seconds: Double, _ blocked: @Sendable (Bool) -> Void) -> Set<URL> {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0, !hosts.isEmpty else { return [] }
        defer { close(s) }
        var wait = timeval(tv_sec: 0, tv_usec: 200_000), room: Int32 = 512 * 1024
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size)); setsockopt(s, SOL_SOCKET, SO_RCVBUF, &room, 4)
        overWifi(s, hosts)
        /// Whether any of it went out.
        func send(_ kind: String) -> Bool {
            var out = false
            for (n, h) in hosts.enumerated() {
                var to = address(h, 1900)
                let words = "M-SEARCH * HTTP/1.1\r\nHOST: \(text(h)):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(kind)\r\nUSER-AGENT: iOS UPnP/1.1 Sofalark\r\n\r\n"
                let d = Array(words.utf8)
                let r = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, d, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                if r > 0 { out = true }
                if n % 64 == 63 { usleep(10_000) }
            }
            return out
        }
        let renderer = "urn:schemas-upnp-org:device:MediaRenderer:1"
        // The first time iOS asks the viewer whether the app may look around in the Wi-Fi. The search begins when that is settled.
        var open = send(renderer)
        if !open {
            blocked(true)
            let patience = Date().addingTimeInterval(25)
            while !open, Date() < patience { usleep(700_000); open = send(renderer) }
            guard open else { return [] }
        }
        blocked(false)
        var found = Set<URL>(), b = [UInt8](repeating: 0, count: 4096)
        let end = Date().addingTimeInterval(seconds); var round = 0
        while Date() < end {
            round += 1
            if round == 3 { _ = send(renderer) } else if round == 6 { _ = send("urn:schemas-upnp-org:service:AVTransport:1") } else if round == 10 { _ = send("ssdp:all") }
            while true {
                let n = recv(s, &b, b.count, 0)
                guard n > 0 else { break }
                let lines = String(decoding: b[0..<n], as: UTF8.self).components(separatedBy: "\r\n")
                if lines.first?.contains(" 200") == true, let l = lines.first(where: { $0.lowercased().hasPrefix("location:") }), let u = URL(string: l.dropFirst(9).trimmingCharacters(in: .whitespaces)), u.scheme == "http" { found.insert(u) }
            }
        }
        return found
    }

    /// Looks at every address whether a Samsung or Sony TV describes itself there. About five seconds.
    private static func knock(_ hosts: [UInt32]) -> Set<URL> {
        var found = Set<URL>()
        for (port, page) in [(UInt16(9197), "/dmr"), (UInt16(52323), "/dmr.xml")] {
            for start in stride(from: 0, to: hosts.count, by: 80) { // an app may have only so many connections at once
                var open: [(s: Int32, host: UInt32)] = []
                func there(_ h: UInt32) { if let u = URL(string: "http://\(text(h)):\(port)\(page)") { found.insert(u) } }
                for h in hosts[start..<min(start + 80, hosts.count)] {
                    let s = socket(AF_INET, SOCK_STREAM, 0)
                    guard s >= 0 else { continue }
                    _ = fcntl(s, F_SETFL, O_NONBLOCK)
                    overWifi(s, hosts)
                    var to = address(h, port)
                    let r = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                    if r != 0, errno == EINPROGRESS { open.append((s, h)); continue }
                    if r == 0 { there(h) }
                    close(s)
                }
                let end = Date().addingTimeInterval(0.7)
                while !open.isEmpty {
                    let left = Int32(end.timeIntervalSinceNow * 1000)
                    guard left > 0 else { break }
                    var p = open.map { pollfd(fd: $0.s, events: Int16(POLLOUT), revents: 0) }
                    guard poll(&p, nfds_t(p.count), left) > 0 else { break }
                    for i in p.indices.reversed() where p[i].revents != 0 {
                        var e: Int32 = 0, n = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(open[i].s, SOL_SOCKET, SO_ERROR, &e, &n) == 0, e == 0 { there(open[i].host) }
                        close(open[i].s); open.remove(at: i)
                    }
                }
                for o in open { close(o.s) }
            }
        }
        return found
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5; c.timeoutIntervalForResource = 8
        return URLSession(configuration: c)
    }()
    /// For what a TV thinks about: Samsung's look at the film before they answer, and the first time they ask the viewer whether the phone may connect.
    private static let patient: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 22
        return URLSession(configuration: c)
    }()
    private static func describe(_ u: URL) async -> TV? {
        guard let (d, _) = try? await session.data(from: u) else { return nil }
        let x = String(decoding: d, as: UTF8.self)
        for s in all("service", in: x) {
            guard let t = tag("serviceType", in: s), t.contains("AVTransport"), let c = tag("controlURL", in: s), let to = URL(string: unescaped(c), relativeTo: tag("URLBase", in: x).flatMap { URL(string: $0) } ?? u)?.absoluteURL else { continue }
            return TV(id: tag("UDN", in: x) ?? to.absoluteString, name: tag("friendlyName", in: x).map(unescaped) ?? "TV", control: to, service: t, place: u)
        }
        return nil
    }

    // MARK: XML, as much as is needed

    static func all(_ t: String, in x: String) -> [String] {
        guard let r = try? NSRegularExpression(pattern: "<\(t)(?:\\s[^>]*)?>(.*?)</\(t)>", options: .dotMatchesLineSeparators) else { return [] }
        return r.matches(in: x, range: NSRange(x.startIndex..., in: x)).compactMap { Range($0.range(at: 1), in: x).map { String(x[$0]).trimmingCharacters(in: .whitespacesAndNewlines) } }
    }
    static func tag(_ t: String, in x: String) -> String? { all(t, in: x).first }
    static func escaped(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    static func unescaped(_ s: String) -> String { s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&") }
    /// "0:12:33" in seconds.
    static func seconds(_ t: String?) -> Double? {
        guard let p = t?.split(separator: ":"), p.count == 3, let h = Double(p[0].drop { $0 == "+" }), let m = Double(p[1]), let s = Double(p[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }

    // MARK: talking

    struct Refusal: Error { let why: String; var silent = false }
    @discardableResult static func say(_ tv: TV, _ action: String, _ more: String = "") async throws -> String {
        var r = URLRequest(url: tv.control)
        r.httpMethod = "POST"
        r.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type"); r.setValue("\"\(tv.service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        r.httpBody = Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(tv.service)\"><InstanceID>0</InstanceID>\(more)</u:\(action)></s:Body></s:Envelope>".utf8)
        let s = action == "SetAVTransportURI" || action == "Play" ? patient : session
        if s === patient { r.timeoutInterval = 20 }
        guard let (d, a) = try? await s.data(for: r) else { throw Refusal(why: "It didn't answer.", silent: true) }
        let x = String(decoding: d, as: UTF8.self), code = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw Refusal(why: tag("errorDescription", in: x) ?? "It answered \(code).") }
        return x
    }
    /// TVs are picky about the description of a film: the full one, then a plain one, then none.
    static func play(_ tv: TV, _ u: URL, _ title: String) async throws {
        let ending = u.pathExtension.lowercased()
        let mime = ["mkv": "video/x-matroska", "mp4": "video/mp4", "m4v": "video/mp4", "avi": "video/x-msvideo", "m3u8": "application/vnd.apple.mpegurl"][ending] ?? "video/mpeg"
        func about(_ f: String) -> String {
            escaped("<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\"><item id=\"0\" parentID=\"0\" restricted=\"1\"><dc:title>\(escaped(title))</dc:title><upnp:class>object.item.videoItem</upnp:class><res protocolInfo=\"http-get:*:\(mime):\(f)\">\(escaped(u.absoluteString))</res></item></DIDL-Lite>")
        }
        var first: Error?
        for d in [about("DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000"), about("*"), ""] {
            do {
                try await say(tv, "SetAVTransportURI", "<CurrentURI>\(escaped(u.absoluteString))</CurrentURI><CurrentURIMetaData>\(d)</CurrentURIMetaData>")
                try await say(tv, "Play", "<Speed>1</Speed>")
                return
            } catch {
                first = first ?? error
                if (error as? Refusal)?.silent == true { throw error } // another wording doesn't make it answer
            }
        }
        throw first ?? Refusal(why: "")
    }
    static func state(_ tv: TV) async -> String? { (try? await say(tv, "GetTransportInfo")).flatMap { tag("CurrentTransportState", in: $0) } }
    static func place(_ tv: TV) async -> (at: Double?, length: Double?) {
        guard let x = try? await say(tv, "GetPositionInfo") else { return (nil, nil) }
        return (seconds(tag("RelTime", in: x)), seconds(tag("TrackDuration", in: x)).flatMap { $0 > 0 ? $0 : nil })
    }
    static func seek(_ tv: TV, _ to: Double) async throws {
        let s = Int(to)
        try await say(tv, "Seek", "<Unit>REL_TIME</Unit><Target>\(String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60))</Target>")
    }
}

/// What plays on such a TV. The TV fetches the film by itself, so it goes on while the phone sleeps; the next episode and the place to go
/// on from need the app to be open, and so does a film that goes through the phone.
@MainActor
final class TVs: ObservableObject {
    static let shared = TVs()
    @Published private(set) var found: [TV] = []
    @Published private(set) var searching = false
    @Published private(set) var tv: TV?
    @Published private(set) var item: Playable?
    @Published private(set) var queue: [Playable] = []
    @Published private(set) var busy = false
    @Published private(set) var paused = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var length = 0.0
    /// What the viewer should know: why something didn't work, or that it takes a moment.
    @Published var note: String?
    private var watch: Task<Void, Never>?
    private var jump: Task<Void, Never>?
    private var startedAt = Date.distantPast

    /// iOS doesn't let the app into the home network, or not yet.
    @Published private(set) var blocked = false
    /// Why a typed address didn't lead to a TV.
    @Published private(set) var trouble: String?
    /// What the last search was like, for telling us when it finds nothing. No names, no logins.
    @Published private(set) var details = ""
    @Published private(set) var vpn = false
    @Published private(set) var offWifi = false
    /// The film goes through this phone: the app has to stay open.
    @Published private(set) var carried = false

    /// [at]: only there, as the viewer typed it.
    func search(at: String? = nil) {
        guard !searching else { return }
        searching = true; trouble = nil; blocked = false
        Task {
            let n = Dlna.networks(), before = Set(found.map(\.id))
            vpn = n.vpn; offWifi = n.wifi == nil
            let known = Set((UserDefaults.standard.stringArray(forKey: "tvs") ?? []).compactMap { URL(string: $0) })
            let again = Task { add(await Dlna.describe(known)) } // where they were before
            let l = await Dlna.find(at: at) { b in Task { @MainActor in TVs.shared.blocked = b } }
            await again.value
            add(l.tvs)
            if at != nil, !blocked, l.tvs.isEmpty { trouble = "Nothing there answered as a TV that films can be sent to. Check the address, and that the TV is on." }
            if at != nil, l.tvs.contains(where: { before.contains($0.id) }) { trouble = nil }
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            var d: [String] = []
            if let w = n.wifi { d.append("Wi-Fi " + Dlna.text(w.me)) } else { d.append("no Wi-Fi") }
            d.append("\(l.answered) answered"); d.append(vpn ? "VPN on" : "no VPN"); d.append(blocked ? "local network off" : "local network on")
            d.append("iOS " + UIDevice.current.systemVersion); d.append(v)
            details = d.joined(separator: ", ")
            searching = false
        }
    }
    private func add(_ new: [TV]) {
        guard !new.isEmpty else { return }
        found = (new + found.filter { f in !new.contains { $0.id == f.id } }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        UserDefaults.standard.set(found.prefix(8).map(\.place.absoluteString), forKey: "tvs")
    }

    func play(_ p: Playable, on t: TV, from at: Double, length long: Double = 0, then next: [Playable] = []) {
        report()
        watch?.cancel(); jump?.cancel(); jump = nil
        if let old = tv, old.id != t.id { Task { try? await Dlna.say(old, "Stop") } }
        tv = t; item = p; queue = next; busy = true; paused = false; seconds = at; length = long > 0 ? long : p.episode?.seconds ?? 0
        note = "Asking \(t.name)… If the TV asks whether this phone may connect, choose Allow."
        watch = Task {
            await free(t)
            guard !Task.isCancelled else { return }
            var no = await attempt(t, p)
            // Many accounts allow one viewer at a time, and a service takes a moment to see that the phone has stopped.
            if no?.took == true, !Task.isCancelled {
                note = "Trying \(t.name) once more…"
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { no = await attempt(t, p) }
            }
            guard !Task.isCancelled else { return }
            if let n = no { clear(); note = "\(t.name) didn't take it. \(n.why)"; return }
            note = nil
            if !p.live, at > 30 {
                note = "Going to where you were…"
                let there = await move(t, at, fresh: true)
                guard !Task.isCancelled else { return }
                if !there { seconds = 0 }
                note = there ? nil : "\(t.name) can't start in the middle of this one."
            }
            busy = false; startedAt = Date()
            await follow(t, p)
        }
    }

    /// What is on the TV has to stop first. Many refuse something new while they play, others say yes and go on with the old, and a service
    /// that allows one viewer at a time turns the new one away.
    private func free(_ t: TV) async {
        func idle(_ s: String?) -> Bool { s == nil || s == "STOPPED" || s == "NO_MEDIA_PRESENT" }
        guard !idle(await Dlna.state(t)), !Task.isCancelled else { return }
        let asking = note
        note = "Stopping what is on \(t.name)…"
        _ = try? await Dlna.say(t, "Stop")
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            if idle(await Dlna.state(t)) { break }
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        if !Task.isCancelled { note = asking }
    }

    private struct No { let why: String; var took = false }
    /// The ways to a TV, one after the other: each address straight, then through this phone, because many Samsung TVs refuse a media service's own. Nil: it plays.
    private func attempt(_ t: TV, _ p: Playable) async -> No? {
        var said: String?, took = false
        for u in p.forTV { for phone in [false, true] {
            if Task.isCancelled { return No(why: "") }
            letGo()
            var to = u
            if phone {
                guard let x = await throughPhone(p, u) else { continue }
                if Task.isCancelled { return No(why: "") }
                to = x; carried = true; UIApplication.shared.isIdleTimerDisabled = true
            }
            do { try await Dlna.play(t, to, p.title) } catch {
                let e = error as? Dlna.Refusal
                said = e?.why ?? said
                if e?.silent == true, await Dlna.state(t) == nil { return No(why: "It doesn't answer. If the TV asks whether this phone may connect, choose Allow, then try again.") }
                continue
            }
            if await plays(t) { return nil }
            if Task.isCancelled { return No(why: "") }
            took = true
            _ = try? await Dlna.say(t, "Stop")
            try? await Task.sleep(nanoseconds: 700_000_000)
        } }
        letGo()
        return took ? No(why: "It couldn't play it. The service may be busy, or allow only one viewer at a time.", took: true) : No(why: said ?? "")
    }
    /// Whether the TV really plays: many say yes to an address and give up a moment later. One that never says how it is doing is believed.
    private func plays(_ t: TV) async -> Bool {
        var idle = 0, mute = 0
        for i in 0..<20 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return false }
            switch await Dlna.state(t) {
            case "PLAYING":
                idle = 0
                if i >= 2 { return true }
                if let a = await Dlna.place(t).at, a > 0 { return true }
            case nil: mute += 1; if mute >= 4 { return true }
            case "STOPPED", "NO_MEDIA_PRESENT": idle += 1; if idle >= 5 { return false }
            default: idle = 0
            }
        }
        let s = await Dlna.state(t)
        return s == nil || s == "PLAYING" || s?.hasPrefix("PAUSED") == true
    }
    /// The address at which this phone hands the film or channel on.
    private func throughPhone(_ p: Playable, _ u: URL) async -> URL? {
        if p.live, u.pathExtension.lowercased() != "m3u8" { return nil } // only channels in pieces can be handed on
        let base: String? = await withCheckedContinuation { c in FilmServer.shared.start(forTV: true) { c.resume(returning: $0) } }
        guard let b = base, !b.contains("127.0.0.1") else { return nil }
        if p.live {
            let r = Playback.relay(p)
            FilmServer.shared.live = r
            return URL(string: "\(b)/hls/\(r.id)/\(LiveRelay.first)")
        }
        let f = FilmPass.Film(url: u, agent: p.entry.agent ?? Playback.agent)
        FilmServer.shared.film = f
        return URL(string: "\(b)/hls/\(f.id)/film.\(u.pathExtension.isEmpty ? "mpg" : u.pathExtension.lowercased())")
    }
    private func letGo() {
        guard carried else { return }
        carried = false; FilmServer.shared.stop(); UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Has the TV go to another place, and looks whether it did: many say yes and stay where they are. One that never says where it is, is believed.
    private func move(_ t: TV, _ at: Double, fresh: Bool = false) async -> Bool {
        if fresh { for _ in 0..<20 { try? await Task.sleep(nanoseconds: 1_000_000_000); if Task.isCancelled { return false }; if await Dlna.state(t) == "PLAYING", (await Dlna.place(t).at ?? 1) >= 1 { break } } }
        let before = await Dlna.place(t).at
        let near = min(25, max(4, abs(at - (before ?? 0)) / 2))
        for n in 0..<2 {
            do { try await Dlna.seek(t, at) } catch { try? await Task.sleep(nanoseconds: 1_500_000_000); continue }
            if before == nil { return true }
            var right = 0
            for _ in 0..<(n == 0 ? 9 : 7) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return false }
                let s = await Dlna.state(t) ?? "", now = await Dlna.place(t).at
                if s == "PLAYING" || s.hasPrefix("PAUSED"), let x = now, abs(x - at) < near { right += 1; if right == 2 { return true } } else { right = 0 }
            }
        }
        return false
    }

    /// Asks the TV every few seconds how far it is, remembers the place, and goes on to the next episode.
    private func follow(_ t: TV, _ p: Playable) async {
        var played = false, silent = 0, n = 0
        while !Task.isCancelled, tv == t, item == p {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            if jump != nil { continue }
            let state = await Dlna.state(t), place = await Dlna.place(t)
            guard !Task.isCancelled, tv == t, item == p else { return }
            guard let s = state else {
                silent += 1
                if silent > 20 { clear(); note = "\(t.name) doesn't answer any more."; return }
                continue
            }
            silent = 0
            if s == "PLAYING" { played = true }
            paused = s.hasPrefix("PAUSED")
            let sure = Date().timeIntervalSince(startedAt) > 8 // before that some TVs still tell where the last film was
            if let l = place.length, !p.live { length = l }
            if sure, let a = place.at, s != "STOPPED" { seconds = a; n += 1; if n % 5 == 0 { report() } }
            if played, sure, s == "STOPPED" || s == "NO_MEDIA_PRESENT" {
                let finished = !p.live && length > 0 && seconds > length - max(60, length * 0.03)
                report()
                if finished, let next = queue.first {
                    let rest = Array(queue.dropFirst())
                    if Playback.shared.allows(next) { play(next, on: t, from: 0, then: rest) } else { clear(); Playback.shared.onRefused?(next) }
                } else { clear() } // somebody stopped it with the TV's own remote
                return
            }
        }
    }

    func toggle() {
        guard let t = tv else { return }
        let p = !paused
        paused = p
        Task { do { if p { try await Dlna.say(t, "Pause") } else { try await Dlna.say(t, "Play", "<Speed>1</Speed>") }; note = nil } catch { paused = !p; note = "\(t.name) can't pause this." } }
    }
    /// Several taps count together.
    func seek(_ to: Double) {
        guard let t = tv, let p = item, !p.live, !busy else { return }
        let at = max(0, length > 0 ? min(to, length - 5) : to)
        seconds = at
        jump?.cancel()
        jump = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            note = "Moving…"
            let done = await move(t, at)
            if Task.isCancelled { return }
            note = done ? nil : "\(t.name) can't move in this one."
            jump = nil
        }
    }
    func next() {
        guard let t = tv, let n = queue.first else { return }
        if Playback.shared.allows(n) { play(n, on: t, from: 0, then: Array(queue.dropFirst())) } else { stop(); Playback.shared.onRefused?(n) }
    }
    func stop() {
        report()
        let t = tv
        clear()
        if let t = t { Task { try? await Dlna.say(t, "Stop") } }
    }
    private func clear() {
        jump?.cancel(); jump = nil; letGo()
        tv = nil; item = nil; queue = []; busy = false; paused = false; seconds = 0; length = 0; note = nil
        let w = watch; watch = nil; w?.cancel()
    }
    private func report() { if let p = item, !p.live, !busy, length > 0, seconds > 0 { Playback.shared.onStopped?(p, seconds, length) } }
}

extension Playable {
    /// What a TV gets, best first. A plain stream can take a service ten seconds to begin, and a TV doesn't wait that long: in pieces first.
    var forTV: [URL] {
        guard live, url.pathExtension.lowercased() == "m3u8", url.path.contains("/live/"), let c = URL(string: url.absoluteString.replacingOccurrences(of: ".m3u8", with: ".ts")) else { return [url] }
        return [url, c]
    }
}
