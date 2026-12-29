import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Gunzip

/// What is on, by channel.
public struct Guide: Codable, Sendable {
    /// By guide name in small letters; sorted by start.
    public internal(set) var programmes: [String: [Programme]] = [:]
    /// Channel names the guide gives, for playlists whose channels carry no guide name.
    var names: [String: String] = [:]
    public init() {}
    public var isEmpty: Bool { programmes.isEmpty }
    /// Where most channels' programmes end: the middle one of all. A few that go on for days don't hide that the rest is over at noon.
    public var typicalEnd: Date {
        let e = programmes.values.compactMap { $0.last?.end }.sorted()
        return e.isEmpty ? .distantPast : e[e.count / 2]
    }
    /// Whether to get the guide again. `end`: its typical end. `stuck`: how long ago a fresh copy didn't reach further than the one before it.
    /// `dear`: over mobile data, where a big file costs the viewer something.
    public static func isOld(age: TimeInterval, end: Date, now: Date, dear: Bool, stuck: TimeInterval = .infinity) -> Bool {
        if age > 12 * 3600 { return true }
        return !dear && (age > 2 * 3600 || (age > 1800 && end < now.addingTimeInterval(12 * 3600) && stuck > 3 * 3600))
    }

    public func list(_ e: Entry) -> [Programme] {
        if let g = e.guideID?.lowercased(), let p = programmes[g] { return p }
        if let id = names[Self.plain(e.title)], let p = programmes[id] { return p }
        return []
    }
    public func now(_ e: Entry, at now: Date) -> Programme? { Self.now(list(e), at: now) }
    public func next(_ e: Entry, at now: Date) -> Programme? { list(e).first { $0.start > now } }

    /// Of two lists for the same channel the one that reaches further.
    public static func longer(_ a: [Programme], _ b: [Programme]) -> [Programme] { (b.last?.end ?? .distantPast) > (a.last?.end ?? .distantPast) ? b : a }

    public static func now(_ list: [Programme], at now: Date) -> Programme? {
        // the last one that has begun
        var lo = 0, hi = list.count
        while lo < hi { let m = (lo + hi) / 2; if list[m].start <= now { lo = m + 1 } else { hi = m } }
        guard lo > 0, list[lo - 1].end > now else { return nil }
        return list[lo - 1]
    }

    /// "UK: BBC One FHD" and "BBC One" are the same channel.
    static func plain(_ s: String) -> String {
        var t = s.lowercased()
        if let r = t.range(of: #"^[a-z]{2,3}\s*[:|\-]\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        let words = t.split { !$0.isLetter && !$0.isNumber && $0 != "+" }.filter { !["hd", "fhd", "uhd", "sd", "4k", "hevc", "h265", "raw"].contains($0) }
        return words.joined()
    }

    /// Reads an XMLTV file, packed or not, keeping what runs between `from` and `to`. The file may be hundreds of megabytes, so it
    /// is read piece by piece. `scratch` is a folder for the unpacked file.
    public static func read(file: URL, from: Date, to: Date, scratch: URL) throws -> Guide {
        let plain = scratch.appendingPathComponent(UUID().uuidString + ".xml")
        defer { try? FileManager.default.removeItem(at: plain) }
        guard gunzip_file(file.path, plain.path, 1_500_000_000) == 0, let stream = InputStream(url: plain) else { throw SourceError.notAPlaylist }
        let r = Reader(from: from, to: to)
        let p = XMLParser(stream: stream)
        p.delegate = r
        // A guide that breaks off half way is still worth showing.
        if !p.parse(), r.guide.programmes.isEmpty { throw SourceError.notAPlaylist }
        for k in r.guide.programmes.keys { r.guide.programmes[k]?.sort { $0.start < $1.start } }
        return r.guide
    }

    /// "20261222183000 -0400" (seconds and zone may be missing: then it is UTC).
    static func date(_ s: String) -> Date? {
        let u = Array(s.utf8)
        func num(_ a: Int, _ n: Int) -> Int? {
            guard u.count >= a + n else { return nil }
            var v = 0
            for c in u[a..<(a + n)] { guard c >= 48, c <= 57 else { return nil }; v = v * 10 + Int(c) - 48 }
            return v
        }
        guard let y = num(0, 4), let mo = num(4, 2), let d = num(6, 2), let h = num(8, 2), let mi = num(10, 2), (1...12).contains(mo), (1...31).contains(d) else { return nil }
        let sec = num(12, 2) ?? 0
        // days since 1970 (Howard Hinnant's civil calendar formula)
        let yy = mo <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        var t = (era * 146097 + doe - 719468) * 86400 + h * 3600 + mi * 60 + sec
        if let z = u.firstIndex(where: { $0 == 43 || $0 == 45 }), let zh = num(z + 1, 2) {
            let off = zh * 3600 + (num(z + 3, 2) ?? 0) * 60
            t -= u[z] == 45 ? -off : off
        }
        return Date(timeIntervalSince1970: Double(t))
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var guide = Guide()
        let from: Date, to: Date
        var channel = "", start: Date?, end: Date?, title = "", text = "", take = "", inName = false
        init(from: Date, to: Date) { self.from = from; self.to = to }

        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "channel": channel = (a["id"] ?? "").lowercased()
            case "display-name": inName = true; take = ""
            case "programme":
                channel = (a["channel"] ?? "").lowercased(); title = ""; text = ""
                start = a["start"].flatMap(Guide.date); end = a["stop"].flatMap(Guide.date)
                if let s = start, let x = end, x > from, s < to, x > s { } else { start = nil }
            case "title", "desc": take = ""
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inName || start != nil { take += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "display-name":
                inName = false
                let n = Guide.plain(take)
                if !n.isEmpty, guide.names[n] == nil { guide.names[n] = channel }
            case "title": if title.isEmpty { title = Playlist.clean(take) }
            case "desc": if text.isEmpty { text = take.trimmingCharacters(in: .whitespacesAndNewlines) }
            case "programme":
                if let s = start, let x = end, !channel.isEmpty, !title.isEmpty {
                    guide.programmes[channel, default: []].append(Programme(title: title, text: text.isEmpty ? nil : String(text.prefix(600)), start: s, end: x))
                }
                start = nil
            default: break
            }
        }
    }
}
