import Foundation

/// Many sources sort movies and series by the platform they were made for, each in its own spelling: "EN | NETFLIX KIDS 4K",
/// "NF - Drama", "Disney Plus". This reads the platform from such a group's name.
public enum Platforms {
    private static let words: [(name: String, spelled: [[String]])] = [
        ("Netflix", [["netflix"]]),
        ("Disney+", [["disney+"], ["disney", "+"], ["disney", "plus"], ["disneyplus"]]),
        ("Prime Video", [["prime", "video"], ["amazon"], ["primevideo"]]),
        ("Apple TV", [["apple", "tv+"], ["apple", "tv"], ["appletv+"], ["appletv"], ["apple+"], ["apple", "plus"]]),
        ("HBO Max", [["hbo"], ["hbomax"]]),
        ("Paramount+", [["paramount+"], ["paramount", "+"], ["paramount", "plus"]]),
        ("Hulu", [["hulu"]]),
        ("Peacock", [["peacock"]]),
        ("Crave", [["crave"]]),
        ("Discovery+", [["discovery+"], ["discovery", "+"], ["discovery", "plus"]]),
        ("Crunchyroll", [["crunchyroll"]]),
        ("Starz", [["starz"]]),
        ("Showtime", [["showtime"]]),
        ("AMC+", [["amc+"], ["amc", "+"], ["amc", "plus"]]),
        ("Shudder", [["shudder"]]),
        ("BritBox", [["britbox"]]),
    ]
    /// Short forms, only as a word of its own in capitals.
    private static let codes = ["NF": "Netflix", "NFLX": "Netflix", "D+": "Disney+", "DSNP": "Disney+", "AMZN": "Prime Video", "ATV+": "Apple TV", "ATVP": "Apple TV",
                                "HMAX": "HBO Max", "P+": "Paramount+", "PMTP": "Paramount+", "PCOK": "Peacock", "DSCP": "Discovery+"]
    /// Names that are ordinary words too: only when nothing else is left of the group's name.
    private static let alone = ["max": "HBO Max", "prime": "Prime Video"]
    private static let filler: Set<String> = ["movies", "movie", "films", "film", "series", "shows", "show", "tv", "vod", "originals", "original", "4k", "uhd", "fhd", "hd", "sd", "hdr", "hevc",
                                              "en", "uk", "us", "usa", "ca", "multi", "and", "new"]

    static func name(_ group: String) -> String? {
        let own = group.split { !($0.isLetter || $0.isNumber || $0 == "+") }.map(String.init)
        let w = own.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")) }
        for p in words where p.spelled.contains(where: { s in w.count >= s.count && (0...(w.count - s.count)).contains { Array(w[$0..<($0 + s.count)]) == s } }) { return p.name }
        for o in own { if let n = codes[o] { return n } }
        let left = w.filter { !filler.contains($0) }
        return left.count == 1 ? alone[left[0]] : nil
    }
    /// The source's groups that belong to a platform, in the order the platforms are shown.
    public static func groups(_ groups: [Group], _ kind: Kind) -> [String: Set<String>] {
        var found: [String: Set<String>] = [:]
        for g in groups where g.kind == kind { if let p = name(g.name) { found[p, default: []].insert(g.id) } }
        return found
    }
    public static let order = words.map(\.name)

    public struct Shelf: Sendable {
        public var group: Group
        public var entries: [Entry]
        /// The source's own groups these titles are in, those with the most first.
        public var inside: [Group]
    }
    /// One shelf for each platform: what the source files under it, and what the list knows was made for it. A platform the
    /// source doesn't name needs three titles, or it isn't worth a shelf.
    public static func shelves(_ kind: Kind, _ entries: [Entry], _ groups: [Group], _ list: PlatformList) -> [Shelf] {
        let named = Self.groups(groups, kind)
        var of: [String: [String]] = [:] // group: platforms
        for (p, ids) in named { for i in ids { of[i, default: []].append(p) } }
        var found: [String: [Entry]] = [:]
        for e in entries where e.kind == kind {
            let own = of[e.group] ?? []
            for p in own { found[p, default: []].append(e) }
            for p in list.platforms(e) where !own.contains(p) { found[p, default: []].append(e) }
        }
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { p in
            guard let e = found[p], named[p] != nil || e.count >= 3 else { return nil }
            var n: [String: Int] = [:], first: [String: Int] = [:]
            for (i, x) in e.enumerated() { n[x.group, default: 0] += 1; if first[x.group] == nil { first[x.group] = i } }
            let inside = n.keys.sorted { (-n[$0]!, first[$0]!) < (-n[$1]!, first[$1]!) }.prefix(40).compactMap { byID[$0] }
            return Shelf(group: Group(id: id(kind, p), name: p, kind: kind), entries: e, inside: inside)
        }
    }

    public static func id(_ kind: Kind, _ platform: String) -> String { "\(kind.rawValue):platform:\(platform)" }
}

/// Which platform a title was made for, for sources that don't sort by platform. A list comes with the app and a newer one from
/// the website, made from Wikidata (tools/platforms.py there): the phone looks titles up in it by itself.
public struct PlatformList: Sendable {
    private var ids: [String: UInt32] = [:] // "m603" or "s1399"
    private struct Named: Sendable { var kind: UInt8, year: Int, platforms: UInt32, known: Bool }
    private var names: [String: [Named]] = [:]
    public static let none = PlatformList(Data())
    /// The day a list was made: its first line, "# 2026-12-25". Lists are compared by it.
    public static func day(_ data: Data) -> String {
        guard let l = data.prefix(40).split(separator: 10).first, l.first == UInt8(ascii: "#") else { return "" }
        return String(decoding: l.dropFirst(), as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
    /// Something else than a whole list (a Wi-Fi's login page, half a file) must not replace the one we have.
    public static func whole(_ data: Data) -> Bool {
        data.count < 5_000_000 && data.last == 10 && day(data).count == 10 && PlatformList(data).count > 6000
    }
    public var count: Int { names.count }

    public init(_ data: Data) {
        for line in data.split(separator: 10) {
            let f = line.split(separator: 9, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard f.count == 5, let p = Platforms.order.firstIndex(of: f[0]), let k = f[1].utf8.first else { continue }
            let bit = UInt32(1) << UInt32(p)
            if !f[2].isEmpty { ids[f[1] + f[2], default: 0] |= bit }
            let n = Self.key(f[4]), y = Int(f[3]) ?? 0
            guard n.count > 1 else { continue }
            if let i = names[n]?.firstIndex(where: { $0.kind == k && $0.year == y }) { names[n]![i].platforms |= bit }
            else { names[n, default: []].append(Named(kind: k, year: y, platforms: bit, known: !f[2].isEmpty)) }
        }
    }

    public func platforms(_ e: Entry) -> [String] {
        let bits = find(e)
        return bits == 0 ? [] : Platforms.order.enumerated().filter { bits & (1 << UInt32($0.offset)) != 0 }.map(\.element)
    }
    private func find(_ e: Entry) -> UInt32 {
        guard e.kind != .live else { return 0 }
        let k = UInt8(ascii: e.kind == .movie ? "m" : "s")
        if let t = e.tmdb, let b = ids[(e.kind == .movie ? "m" : "s") + String(t)] { return b }
        guard let all = names[Self.key(e.title)] else { return 0 }
        let year = e.year.flatMap { Int($0.prefix(4)) } ?? 0
        var bits: UInt32 = 0, near: UInt32 = 0
        for n in all where n.kind == k || n.kind == UInt8(ascii: "?") {
            // The source knows the number and it is not this one: another title of the same name.
            if e.tmdb != nil, n.known { continue }
            if n.year != 0, year != 0 { if n.year == year { bits |= n.platforms } else if abs(n.year - year) == 1 { near |= n.platforms } }
            // Without a year a film's name says too little. A series' does, but for the one name everybody knows from elsewhere.
            else if e.kind == .series, Self.key(e.title) != "theoffice" { bits |= n.platforms }
        }
        return bits == 0 ? near : bits // two films called Prey: 2021 on one platform, 2022 on another
    }

    /// "EN - Marvel's Loki (2021) [4K]" and "marvels loki" are the same name.
    static func key(_ title: String) -> String {
        var s = Substring(title)
        // What sources put in front: "EN - ", "4K | ", "|FR| "
        for _ in 0..<2 {
            s = s.drop { $0 == "|" || $0 == " " || $0 == "┃" || $0 == "│" }
            guard let i = s.firstIndex(where: { $0 == "|" || $0 == "┃" || $0 == "│" || $0 == "-" || $0 == "–" }) else { break }
            let head = s[..<i], word = head.trimmingCharacters(in: .whitespaces), dash = s[i] == "-" || s[i] == "–"
            guard (2...5).contains(word.count), word.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "+" }), !word.allSatisfy(\.isNumber), !dash || head.last == " " else { break }
            s = s[s.index(after: i)...]
        }
        var out: [UInt8] = [], depth = 0
        out.reserveCapacity(s.utf8.count)
        let plain = s.utf8.allSatisfy { $0 < 128 } ? String(s) : s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        for c in plain.utf8 {
            switch c {
            case UInt8(ascii: "("), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: ")"), UInt8(ascii: "]"): depth = max(0, depth - 1)
            case UInt8(ascii: "&"): if depth == 0 { out += Array("and".utf8) }
            case 48...57, 97...122: if depth == 0 { out.append(c) }
            case 65...90: if depth == 0 { out.append(c + 32) }
            case 128...: if depth == 0 { out.append(c) }
            default: break
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
