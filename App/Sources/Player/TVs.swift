import Foundation
import SofalarkCore
import SwiftUI

/// A TV that takes films over DLNA, as most Samsung, LG, Sony and Philips TVs do, also those without AirPlay.
struct TV: Identifiable, Equatable, Sendable {
    let id: String, name: String, control: URL, service: String
}

/// Finds such TVs and talks to them. The usual way is to call out to the whole Wi-Fi at once, for which Apple wants a special permission.
/// So every address in the Wi-Fi is asked by itself: the TVs answer that as well.
enum Dlna {
    static func find(seconds: Double = 4) async -> [TV] {
        let places = await Task.detached(priority: .userInitiated) { ask(seconds) }.value
        return await withTaskGroup(of: TV?.self) { g in
            for p in places { g.addTask { await describe(p) } }
            var out: [TV] = []
            for await t in g { if let t = t, !out.contains(where: { $0.id == t.id }) { out.append(t) } }
            return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// This phone's address in the Wi-Fi and the size of its network.
    private static func wifi() -> (me: UInt32, mask: UInt32)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var i = list
        while let x = i {
            defer { i = x.pointee.ifa_next }
            guard let a = x.pointee.ifa_addr, let m = x.pointee.ifa_netmask, a.pointee.sa_family == UInt8(AF_INET), String(cString: x.pointee.ifa_name) == "en0" else { continue }
            func n(_ p: UnsafeMutablePointer<sockaddr>) -> UInt32 { p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) } }
            return (n(a), n(m))
        }
        return nil
    }

    /// The addresses of the descriptions of everything that answers.
    private static func ask(_ seconds: Double) -> Set<URL> {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0 else { return [] }
        defer { close(s) }
        var wait = timeval(tv_sec: 0, tv_usec: 200_000), room: Int32 = 512 * 1024
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size)); setsockopt(s, SOL_SOCKET, SO_RCVBUF, &room, 4)
        var hosts: [UInt32] = []
        if let w = wifi() {
            let mask = w.mask | 0xFFFF_FC00 // at most a thousand
            let net = w.me & mask, last = net | ~mask
            if last > net + 1 { hosts = Array((net + 1)..<last) }
        }
        #if targetEnvironment(simulator)
        hosts.append(0x7F00_0001) // the tests' made-up TV
        #endif
        func send(_ kind: String) {
            for (n, h) in hosts.enumerated() {
                var to = sockaddr_in()
                to.sin_family = sa_family_t(AF_INET); to.sin_port = UInt16(1900).bigEndian; to.sin_addr.s_addr = h.bigEndian; to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                let text = "M-SEARCH * HTTP/1.1\r\nHOST: \(h >> 24).\(h >> 16 & 255).\(h >> 8 & 255).\(h & 255):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(kind)\r\nUSER-AGENT: iOS UPnP/1.1 Sofalark\r\n\r\n"
                let d = Array(text.utf8)
                _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, d, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                if n % 64 == 63 { usleep(10_000) }
            }
        }
        var found = Set<URL>(), b = [UInt8](repeating: 0, count: 4096)
        let end = Date().addingTimeInterval(seconds); var round = 0
        while Date() < end {
            if round == 0 { send("urn:schemas-upnp-org:device:MediaRenderer:1") } else if round == 5 { send("urn:schemas-upnp-org:service:AVTransport:1") } else if round == 9 { send("ssdp:all") }
            round += 1
            while true {
                let n = recv(s, &b, b.count, 0)
                guard n > 0 else { break }
                let lines = String(decoding: b[0..<n], as: UTF8.self).components(separatedBy: "\r\n")
                if lines.first?.contains(" 200") == true, let l = lines.first(where: { $0.lowercased().hasPrefix("location:") }), let u = URL(string: l.dropFirst(9).trimmingCharacters(in: .whitespaces)), u.scheme == "http" { found.insert(u) }
            }
        }
        return found
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5; c.timeoutIntervalForResource = 8
        return URLSession(configuration: c)
    }()
    private static func describe(_ u: URL) async -> TV? {
        guard let (d, _) = try? await session.data(from: u) else { return nil }
        let x = String(decoding: d, as: UTF8.self)
        for s in all("service", in: x) {
            guard let t = tag("serviceType", in: s), t.contains("AVTransport"), let c = tag("controlURL", in: s), let to = URL(string: unescaped(c), relativeTo: tag("URLBase", in: x).flatMap { URL(string: $0) } ?? u)?.absoluteURL else { continue }
            return TV(id: tag("UDN", in: x) ?? to.absoluteString, name: tag("friendlyName", in: x).map(unescaped) ?? "TV", control: to, service: t)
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

    struct Refusal: Error { let why: String }
    @discardableResult static func say(_ tv: TV, _ action: String, _ more: String = "") async throws -> String {
        var r = URLRequest(url: tv.control)
        r.httpMethod = "POST"
        r.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type"); r.setValue("\"\(tv.service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        r.httpBody = Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(tv.service)\"><InstanceID>0</InstanceID>\(more)</u:\(action)></s:Body></s:Envelope>".utf8)
        guard let (d, a) = try? await session.data(for: r) else { throw Refusal(why: "It didn't answer.") }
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
            } catch { first = first ?? error }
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
/// on from need the app to be open.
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

    func search() {
        guard !searching else { return }
        searching = true
        Task {
            let new = await Dlna.find()
            found = (new + found.filter { f in !new.contains { $0.id == f.id } }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            searching = false
        }
    }

    func play(_ p: Playable, on t: TV, from at: Double, length long: Double = 0, then next: [Playable] = []) {
        report()
        watch?.cancel(); jump?.cancel()
        tv = t; item = p; queue = next; busy = true; paused = false; seconds = at; length = long > 0 ? long : p.episode?.seconds ?? 0
        note = "Asking \(t.name)…"
        watch = Task {
            var why: String?
            for u in p.forTV {
                do { try await Dlna.play(t, u, p.title); why = nil; break } catch { why = why ?? (error as? Dlna.Refusal)?.why ?? "" }
            }
            guard !Task.isCancelled else { return }
            if let w = why { clear(); note = "\(t.name) didn't take it. \(w)"; return }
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
        jump?.cancel(); jump = nil
        tv = nil; item = nil; queue = []; busy = false; paused = false; seconds = 0; length = 0; note = nil
        let w = watch; watch = nil; w?.cancel()
    }
    private func report() { if let p = item, !p.live, !busy, length > 0, seconds > 0 { Playback.shared.onStopped?(p, seconds, length) } }
}

extension Playable {
    /// What a TV gets, best first. TVs like a channel as one plain stream better than in pieces.
    var forTV: [URL] {
        guard live, url.pathExtension.lowercased() == "m3u8", url.path.contains("/live/"), let c = URL(string: url.absoluteString.replacingOccurrences(of: ".m3u8", with: ".ts")) else { return [url] }
        return [c, url]
    }
}
