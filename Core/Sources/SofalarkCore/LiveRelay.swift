import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A live channel on its way to a TV (AirPlay). Given the channel's own address, the TV would fetch it itself: for the server that
/// is one more device, of an unknown kind, and many answer it with an error. So the phone fetches the channel, as it does for its
/// own screen, and hands it on. The TV sees only made-up names, never the address, which may hold a login.
public final class LiveRelay {
    public struct Answer: Equatable {
        public var status: Int
        public var type: String
        public var contentRange: String?
        public var body: Data
    }
    public typealias Fetch = (URLRequest, @escaping (Data?, HTTPURLResponse?) -> Void) -> Void

    public let id = UUID().uuidString
    public static let first = "live.m3u8"
    private let start: URL
    private let agent: String
    private let fetch: Fetch
    private let pause: Double
    private let lock = NSLock()
    /// Where the server sent us for the channel: asked there again, not through the front door for every refresh.
    private var settled: URL?
    private var addresses: [String: URL] = [:], names: [URL: String] = [:], order: [String] = [], count = 0
    private var kept: [(name: String, answer: Answer)] = []
    private var closed = false
    private var lastTrouble = 0
    /// The server's last refusal (a status, -1 for no answer), 0 when there was none.
    public var trouble: Int { lock.lock(); defer { lock.unlock() }; return lastTrouble }

    private var lists = 0, pieces = 0, format = ""
    /// How far the TV got, for the note when it refuses a channel: no address, no name.
    public var story: String {
        lock.lock(); defer { lock.unlock() }
        return "list \(lists), pieces \(pieces)" + (format.isEmpty ? "" : ", " + format) + (lastTrouble == 0 ? "" : ", server \(lastTrouble)")
    }

    public init(url: URL, agent: String, pause: Double = 1.2, fetch: @escaping Fetch) {
        start = url; self.agent = agent; self.pause = pause; self.fetch = fetch
    }
    public func close() { lock.lock(); closed = true; kept = []; lock.unlock() }

    public func handle(_ name: String, range: String? = nil, done: @escaping (Answer) -> Void) {
        lock.lock()
        let url = name == Self.first ? settled ?? start : addresses[name]
        let have = range == nil ? kept.first { $0.name == name }?.answer : nil
        let off = closed
        lock.unlock()
        if let a = have, !off { done(a); return }
        guard let u = url, !off else { done(Self.gone); return }
        load(name, u, range, left: name.hasSuffix(".m3u8") ? 4 : 2, done)
    }
    private static let gone = Answer(status: 404, type: "text/plain", contentRange: nil, body: Data("not here".utf8))

    private func load(_ name: String, _ url: URL, _ range: String?, left: Int, _ done: @escaping (Answer) -> Void) {
        var r = URLRequest(url: url)
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        if let g = range { r.setValue(g, forHTTPHeaderField: "Range") }
        fetch(r) { [weak self] data, response in
            guard let self = self else { done(Self.gone); return }
            let status = response?.statusCode ?? -1
            guard let body = data, (200..<300).contains(status) else {
                self.lock.lock()
                self.lastTrouble = status
                var next = url
                if name == Self.first { self.settled = nil; next = self.start }
                let off = self.closed
                self.lock.unlock()
                // The phone's own connection may still count for a moment after the change to the TV.
                // Neither it nor the address behind a redirect lasts: once more from the front.
                let again = (status != 404 && status != 410) || next != url
                if left > 1, !off, again {
                    DispatchQueue.global().asyncAfter(deadline: .now() + self.pause) { self.load(name, next, range, left: left - 1, done) }
                } else { done(Answer(status: status < 400 ? 502 : status, type: "text/plain", contentRange: nil, body: Data())) }
                return
            }
            let from = response?.url ?? url
            if Self.isPlaylist(body) {
                self.lock.lock()
                if name == Self.first { self.settled = from }
                self.lists += 1
                let text = Self.rewrite(String(decoding: body, as: UTF8.self), base: from) { self.name(for: $0, playlist: $1) }
                self.lock.unlock()
                done(Answer(status: 200, type: "application/vnd.apple.mpegurl", contentRange: nil, body: Data(text.utf8)))
                return
            }
            let a = Answer(status: status, type: Self.type(name, body), contentRange: response?.value(forHTTPHeaderField: "Content-Range"), body: body)
            self.lock.lock()
            self.pieces += 1
            if self.format.isEmpty { self.format = Self.streams(body) }
            self.lock.unlock()
            if status == 200 {
                self.lock.lock()
                self.kept.append((name, a)); if self.kept.count > 3 { self.kept.removeFirst() }
                self.lock.unlock()
            }
            done(a)
        }
    }

    /// Call with the lock held.
    private func name(for url: URL, playlist: Bool) -> String {
        if let n = names[url] { return n }
        count += 1
        let known = ["ts", "aac", "m4s", "mp4", "m4a", "m4v", "cmfv", "cmfa", "vtt", "key", "mp3", "ac3", "ec3"]
        let e = url.pathExtension.lowercased()
        let n = playlist ? "p\(count).m3u8" : "s\(count).\(known.contains(e) ? e : "ts")"
        names[url] = n; addresses[n] = url
        if !playlist { order.append(n) }
        if order.count > 600, let u = addresses.removeValue(forKey: order.removeFirst()) { names[u] = nil }
        return n
    }

    /// What a piece of MPEG-TS holds, from its own table of contents: "h264+aac". Empty when it isn't one.
    static func streams(_ d: Data) -> String {
        let b = [UInt8](d.prefix(188 * 400))
        guard b.count >= 188, b[0] == 0x47 else { return "" }
        var table = -1
        for p in stride(from: 0, to: b.count - 187, by: 188) where b[p] == 0x47 && b[p + 1] & 0x40 != 0 && b[p + 3] & 0x10 != 0 {
            let pid = Int(b[p + 1] & 0x1F) << 8 | Int(b[p + 2])
            guard pid == 0 || pid == table else { continue }
            var i = p + 4
            if b[p + 3] & 0x20 != 0 { i += 1 + Int(b[i]) }
            guard i < p + 187 else { continue }
            i += 1 + Int(b[i])
            guard i + 12 < p + 188 else { continue }
            let end = min(p + 188, i + 3 + (Int(b[i + 1] & 0x0F) << 8 | Int(b[i + 2])) - 4)
            if pid == 0 {
                var e = i + 8
                while e + 4 <= end { if b[e] != 0 || b[e + 1] != 0 { table = Int(b[e + 2] & 0x1F) << 8 | Int(b[e + 3]); break }; e += 4 }
            } else {
                var e = i + 12 + (Int(b[i + 10] & 0x0F) << 8 | Int(b[i + 11])), found: [String] = []
                while e + 5 <= end {
                    switch b[e] {
                    case 0x1B: found.append("h264")
                    case 0x24: found.append("h265")
                    case 0x01, 0x02: found.append("mpeg2")
                    case 0x03, 0x04: found.append("mp2")
                    case 0x0F, 0x11: found.append("aac")
                    case 0x81: found.append("ac3")
                    case 0x87: found.append("eac3")
                    default: found.append(String(format: "x%02x", b[e]))
                    }
                    e += 5 + (Int(b[e + 3] & 0x0F) << 8 | Int(b[e + 4]))
                }
                return found.joined(separator: "+")
            }
        }
        return ""
    }

    static func isPlaylist(_ d: Data) -> Bool {
        String(decoding: d.prefix(64), as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} \r\n\t")).hasPrefix("#EXTM3U")
    }
    static func type(_ name: String, _ body: Data) -> String {
        switch name.split(separator: ".").last ?? "" {
        case "m4s", "mp4", "m4v", "cmfv", "cmfa", "m4a": return "video/mp4"
        case "aac": return "audio/aac"
        case "mp3": return "audio/mpeg"
        case "ac3": return "audio/ac3"
        case "ec3": return "audio/eac3"
        case "vtt": return "text/vtt"
        case "key": return "application/octet-stream"
        default: return body.first == 0x47 || body.count > 64 ? "video/mp2t" : "application/octet-stream" // a key is 16 bytes
        }
    }

    /// The same playlist with our names in place of every address.
    static func rewrite(_ text: String, base: URL, name: (URL, Bool) -> String) -> String {
        // Low-latency extras ask for pieces that aren't there yet; without them it is an ordinary live channel.
        let dropped = ["#EXT-X-PART:", "#EXT-X-PART-INF", "#EXT-X-PRELOAD-HINT", "#EXT-X-RENDITION-REPORT", "#EXT-X-SERVER-CONTROL"]
        func address(_ s: String) -> URL? {
            let u = URL(string: s, relativeTo: base) ?? s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "%:/?#[]@!$&'()*+,;=-._~").union(.alphanumerics)).flatMap { URL(string: $0, relativeTo: base) }
            guard let a = u?.absoluteURL, a.scheme == "http" || a.scheme == "https" else { return nil }
            return a
        }
        var out: [String] = [], nextIsPlaylist = false
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || dropped.contains(where: line.hasPrefix) { continue }
            if !line.hasPrefix("#") {
                out.append(address(line).map { name($0, nextIsPlaylist) } ?? line)
                nextIsPlaylist = false
                continue
            }
            if line.hasPrefix("#EXT-X-STREAM-INF") { nextIsPlaylist = true }
            if let a = line.range(of: "URI=\""), let b = line[a.upperBound...].firstIndex(of: "\""), let u = address(String(line[a.upperBound..<b])) {
                let list = line.hasPrefix("#EXT-X-MEDIA:") || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF")
                out.append(line[..<a.upperBound] + name(u, list) + line[b...])
            } else { out.append(line) }
        }
        return out.joined(separator: "\n") + "\n"
    }
}
