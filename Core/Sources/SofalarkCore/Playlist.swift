import Foundation

/// Reads M3U playlists: channels, movies and episodes ("Show S01E02"), with the tags that are in common use.
public enum Playlist {
    static let filmEndings: Set<String> = ["mp4", "m4v", "mov", "mkv", "avi", "wmv", "flv", "mpg", "mpeg", "webm"]

    public static func read(_ data: Data) throws -> Catalogue {
        var out = Catalogue()
        var groupsSeen = Set<String>()
        var ids: [String: Int] = [:]
        var info: (attributes: [String: String], title: String)?
        var groupLine: String?, agent: String?
        var sawHeader = false, sawAnything = false

        for raw in data.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            var bytes = raw
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
            while let c = bytes.first, c == 32 || c == 9 { bytes = bytes.dropFirst() }
            while let c = bytes.last, c == 32 || c == 9 { bytes = bytes.dropLast() }
            let line = String(decoding: bytes, as: UTF8.self)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if line.hasPrefix("#EXTM3U") {
                    sawHeader = true
                    let a = attributes(line.dropFirst(7)).attributes
                    if let g = a["url-tvg"] ?? a["x-tvg-url"] ?? a["tvg-url"], let first = g.split(separator: ",").first { out.guide = String(first) }
                } else if line.hasPrefix("#EXTINF:") {
                    sawAnything = true
                    let r = attributes(line.dropFirst(8).drop { $0 == "-" || $0 == "." || ($0 >= "0" && $0 <= "9") })
                    info = (r.attributes, r.rest)
                } else if line.hasPrefix("#EXTGRP:") {
                    groupLine = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("#EXTVLCOPT:http-user-agent=") {
                    agent = String(line.dropFirst(27))
                } else if line.hasPrefix("#EXT-X-STREAM-INF") || line.hasPrefix("#EXT-X-TARGETDURATION") {
                    throw SourceError.notAPlaylist // the address of one stream, not a list of them
                }
                continue
            }
            defer { info = nil; agent = nil; groupLine = nil }
            guard line.contains("://"), let i = info ?? (sawHeader ? ([:], (line as NSString).lastPathComponent) : nil) else { continue }
            let title = clean(i.title.isEmpty ? (i.attributes["tvg-name"] ?? "Untitled") : i.title)
            let group = clean((i.attributes["group-title"].flatMap { $0.isEmpty ? nil : $0 } ?? groupLine ?? "Other").components(separatedBy: ";")[0])
            let path = pathOf(line), ending = endingOf(path)
            let art = i.attributes["tvg-logo"].flatMap { $0.contains("://") ? $0 : nil }
            let isFilm = path.contains("/movie/") || path.contains("/series/") || filmEndings.contains(ending)

            if isFilm, let e = episode(title) {
                let sid = "s:" + group + "|" + e.show
                if ids[sid] == nil {
                    ids[sid] = 1
                    out.entries.append(Entry(id: sid, kind: .series, title: e.show, group: add(group, .series), art: art))
                }
                let n = out.episodes[sid]?.count ?? 0
                out.episodes[sid, default: []].append(Episode(id: "\(sid)|\(e.season)|\(e.number)|\(n)", season: e.season, number: e.number,
                                                             title: e.rest, ending: ending, art: art, address: line))
                continue
            }
            let kind: Kind = isFilm ? .movie : .live
            var id = (isFilm ? "m:" : "l:") + group + "|" + title
            let count = ids[id, default: 0] + 1
            ids[id] = count
            if count > 1 { id += "#\(count)" }
            var entry = Entry(id: id, kind: kind, title: title, group: add(group, kind), art: art, number: i.attributes["tvg-chno"].flatMap { Int($0) },
                              ending: ending.isEmpty ? nil : ending, address: line, agent: agent)
            if let g = i.attributes["tvg-id"], !g.isEmpty { entry.guideID = g }
            if isFilm { let y = year(title); entry.title = y.title; entry.year = y.year }
            out.entries.append(entry)
        }
        guard sawHeader || sawAnything else { throw SourceError.notAPlaylist }
        guard !out.entries.isEmpty else { throw SourceError.empty }
        return out

        func add(_ name: String, _ kind: Kind) -> String {
            let id = kind.rawValue + ":" + name
            if groupsSeen.insert(id).inserted { out.groups.append(Group(id: id, name: name, kind: kind)) }
            return id
        }
    }

    /// key="value" pairs and what follows the comma after them (the title may hold commas and quotes itself).
    /// Works on bytes: big playlists have a hundred thousand of these lines.
    static func attributes(_ text: Substring) -> (attributes: [String: String], rest: String) {
        let s = Array(text.utf8), n = s.count
        let comma = UInt8(ascii: ","), equals = UInt8(ascii: "="), quote = UInt8(ascii: "\"")
        func space(_ c: UInt8) -> Bool { c == 32 || c == 9 }
        func str(_ a: Int, _ b: Int) -> String { String(decoding: s[a..<b], as: UTF8.self) }
        var out: [String: String] = [:]
        var i = 0
        while i < n {
            if s[i] == comma {
                i += 1
                while i < n, space(s[i]) { i += 1 }
                return (out, str(i, n))
            }
            if space(s[i]) { i += 1; continue }
            let keyStart = i
            while i < n, s[i] != equals, s[i] != comma, !space(s[i]) { i += 1 }
            let keyEnd = i
            guard i < n, s[i] == equals else { continue }
            i += 1
            let quoted = i < n && s[i] == quote
            if quoted { i += 1 }
            let from = i
            while i < n, quoted ? s[i] != quote : (s[i] != comma && !space(s[i])) { i += 1 }
            if i > from { out[str(keyStart, keyEnd).lowercased()] = str(from, i) }
            if quoted, i < n { i += 1 }
        }
        return (out, "")
    }

    static func clean(_ s: String) -> String {
        // Nearly always clean already.
        var before: UInt8 = 32, dirty = false
        for c in s.utf8 { if c < 32 || c == 0xC2 || c == 0xE2 || (c == 32 && before == 32) { dirty = true; break }; before = c }
        if !dirty, before != 32 || s.isEmpty { return s }
        return s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func endingOf(_ path: String) -> String {
        let u = path.utf8
        guard let dot = u.lastIndex(of: UInt8(ascii: ".")), u.distance(from: dot, to: u.endIndex) <= 6, !u[dot...].contains(UInt8(ascii: "/")) else { return "" }
        return path[u.index(after: dot)...].lowercased()
    }

    static func pathOf(_ address: String) -> String {
        let u = address.utf8, slash = UInt8(ascii: "/")
        guard let colon = u.firstIndex(of: UInt8(ascii: ":")), let host = u.index(colon, offsetBy: 3, limitedBy: u.endIndex) else { return address }
        guard let start = u[host...].firstIndex(of: slash) else { return "" }
        let end = u[start...].firstIndex { $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: "#") || $0 == UInt8(ascii: "|") } ?? u.endIndex
        return String(address[start..<end])
    }

    private static let episodePattern = try! NSRegularExpression(pattern: #"^(.+?)[\s._-]*\b[sS](\d{1,3})[\s._-]*[eE][pP]?(\d{1,4})\b[\s._:-]*(.*)$"#)
    private static let yearPattern = try! NSRegularExpression(pattern: #"^(.+?)\s*[\(\[]((?:19|20)\d{2})[\)\]]\s*$"#)

    static func episode(_ title: String) -> (show: String, season: Int, number: Int, rest: String)? {
        guard title.utf8.contains(where: { $0 >= 48 && $0 <= 57 }), title.utf8.contains(where: { $0 | 32 == 101 }) else { return nil }
        let n = title as NSString
        guard let m = episodePattern.firstMatch(in: title, range: NSRange(location: 0, length: n.length)),
              let s = Int(n.substring(with: m.range(at: 2))), let e = Int(n.substring(with: m.range(at: 3))) else { return nil }
        let show = clean(n.substring(with: m.range(at: 1))).trimmingCharacters(in: CharacterSet(charactersIn: " -:|._"))
        guard !show.isEmpty else { return nil }
        let rest = clean(n.substring(with: m.range(at: 4)))
        return (show, s, e, rest.isEmpty ? "Episode \(e)" : rest)
    }

    static func year(_ title: String) -> (title: String, year: String?) {
        guard let last = title.utf8.last, last == UInt8(ascii: ")") || last == UInt8(ascii: "]") else { return (title, nil) }
        let n = title as NSString
        guard let m = yearPattern.firstMatch(in: title, range: NSRange(location: 0, length: n.length)) else { return (title, nil) }
        return (n.substring(with: m.range(at: 1)), n.substring(with: m.range(at: 2)))
    }

    /// iPhones play live channels as HLS (.m3u8) only. Services that hand out the raw form (.ts, or a bare number) offer both.
    public static func liveAddress(_ address: String) -> URL? {
        guard var c = URLComponents(string: address) else { return nil }
        var path = c.percentEncodedPath
        let parts = path.split(separator: "/"), last = parts.last.map(String.init) ?? ""
        if last.lowercased().hasSuffix(".ts") { path = String(path.dropLast(3)) + ".m3u8" }
        else if last.allSatisfy({ $0.isNumber }), !last.isEmpty, parts.count == 3 || (parts.count == 4 && parts[0] == "live") {
            path = (parts.count == 3 ? "/live" : "") + path + ".m3u8"
        }
        c.percentEncodedPath = path
        return c.url
    }
}
