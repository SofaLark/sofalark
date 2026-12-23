import Foundation

/// Many sources sort movies and series by the platform they were made for, each in its own spelling: "EN | NETFLIX KIDS 4K",
/// "NF - Drama", "Disney Plus". This reads the platform from such a group's name. Nothing but the source's own names is used.
public enum Platforms {
    private static let words: [(name: String, spelled: [[String]])] = [
        ("Netflix", [["netflix"]]),
        ("Disney+", [["disney+"], ["disney", "+"], ["disney", "plus"], ["disneyplus"]]),
        ("Prime Video", [["prime", "video"], ["amazon"], ["primevideo"]]),
        ("Apple TV+", [["apple", "tv+"], ["apple", "tv"], ["appletv+"], ["appletv"], ["apple+"], ["apple", "plus"]]),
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
    private static let codes = ["NF": "Netflix", "NFLX": "Netflix", "D+": "Disney+", "DSNP": "Disney+", "AMZN": "Prime Video", "ATV+": "Apple TV+", "ATVP": "Apple TV+",
                                "HMAX": "HBO Max", "P+": "Paramount+", "PMTP": "Paramount+", "PCOK": "Peacock", "DSCP": "Discovery+"]
    /// Names that are ordinary words too: only when nothing else is left of the group's name.
    private static let alone = ["max": "HBO Max", "prime": "Prime Video"]
    private static let filler: Set<String> = ["movies", "movie", "films", "film", "series", "shows", "show", "tv", "vod", "originals", "original", "4k", "uhd", "fhd", "hd", "sd", "hdr", "hevc",
                                              "en", "uk", "us", "usa", "ca", "multi", "and", "new"]
    private static let notALanguage: Set<String> = ["VOD", "SRS", "MOV", "TV", "UHD", "FHD", "HD", "SD", "HDR", "NEW", "TOP", "ALL", "HBO", "AMC", "MAX", "NF"]

    static func name(_ group: String) -> String? {
        let own = group.split { !($0.isLetter || $0.isNumber || $0 == "+") }.map(String.init)
        let w = own.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")) }
        for p in words where p.spelled.contains(where: { s in w.count >= s.count && (0...(w.count - s.count)).contains { Array(w[$0..<($0 + s.count)]) == s } }) { return p.name }
        for o in own { if let n = codes[o] { return n } }
        let left = w.filter { !filler.contains($0) }
        return left.count == 1 ? alone[left[0]] : nil
    }
    /// The language or country many sources put in front: "EN" in "EN | Netflix".
    static func language(_ group: String) -> String {
        let s = group.drop { !($0.isLetter || $0.isNumber) }
        let code = s.prefix { $0.isLetter }
        guard (2...3).contains(code.count), code == code.uppercased()[...], !notALanguage.contains(String(code)) else { return "" }
        let next = s.dropFirst(code.count).first { !$0.isWhitespace }
        guard let n = next, !n.isLetter, !n.isNumber, n != "+", n != "&" else { return "" }
        return String(code)
    }

    /// One shelf for each platform (and language, when a platform comes in several), with the source's groups that belong to it.
    public static func shelves(_ groups: [Group]) -> [(shelf: Group, of: [String])] {
        var out: [(shelf: Group, of: [String])] = []
        for kind in [Kind.movie, .series] {
            var found: [String: [(language: String, id: String)]] = [:]
            for g in groups where g.kind == kind { if let p = name(g.name) { found[p, default: []].append((language(g.name), g.id)) } }
            for p in words.map(\.name) {
                guard let all = found[p] else { continue }
                var languages: [String] = []
                for a in all where !languages.contains(a.language) { languages.append(a.language) }
                for l in languages {
                    let title = languages.count == 1 || l.isEmpty ? p : "\(p) \(l)"
                    out.append((Group(id: "\(kind.rawValue):platform:\(p):\(l)", name: title, kind: kind), all.filter { $0.language == l }.map(\.id)))
                }
            }
        }
        return out
    }
}
