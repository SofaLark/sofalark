import Foundation

/// An actor and their titles in the viewer's own source.
public struct Person: Identifiable, Hashable, Sendable {
    public var name: String
    public var entries: [Entry]
    public var id: String { name }
}

/// Finds the viewer's titles by actor. Two things name the actors: the source itself (many do for series), and a list made from Wikidata
/// (tools/people.py of the website), which gives the TMDB numbers of a person's titles. That list is in pieces by the first two letters
/// of a name; what is typed is compared on the phone.
public struct People: Sendable {
    private struct Named: Sendable { var text: String, name: String, at: [Int] }
    private let entries: [Entry]
    private var numbered: [String: [Int]] = [:] // "m603": the same film can be there in several versions
    private var named: [Named] = []

    public init(_ all: [Entry]) {
        entries = all.filter { $0.kind != .live && ($0.tmdb != nil || $0.cast != nil) }
        var place: [String: Int] = [:]
        for (i, e) in entries.enumerated() {
            if let t = e.tmdb { numbered[(e.kind == .movie ? "m" : "s") + String(t), default: []].append(i) }
            for n in Self.names(e.cast) {
                let k = Self.words(n).joined(separator: " ")
                guard !k.isEmpty else { continue }
                if let p = place[k] { named[p].at.append(i) } else { place[k] = named.count; named.append(Named(text: " " + k, name: n, at: [i])) }
            }
        }
    }
    /// Without numbers from the source there is nothing the list could be compared with.
    public var hasNumbers: Bool { !numbered.isEmpty }

    /// People in whose name every typed word begins a word, those with the most titles here first. `list`: the piece for `piece(typed)`.
    public func find(_ typed: String, _ list: Data? = nil, limit: Int = 20) -> [Person] {
        let w = Self.words(typed)
        guard w.reduce(0, { $0 + $1.count }) >= 3 else { return [] }
        let starts = w.map { " " + $0 }
        var found: [String: (name: String, at: [Int], seen: Set<Int>)] = [:]
        func add(_ k: String, _ name: String, _ at: [Int]) {
            var f = found[k] ?? (name, [], [])
            for i in at where f.seen.insert(i).inserted { f.at.append(i) }
            found[k] = f
        }
        for n in named where starts.allSatisfy(n.text.contains) { add(String(n.text.dropFirst()), n.name, n.at) }
        if let list, hasNumbers {
            // Tens of thousands of lines: the bytes of plain letters are looked at first, and only what can fit is read as text.
            let plain = w.filter { $0.utf8.allSatisfy { $0 < 128 } }.max { $0.utf8.count < $1.utf8.count }.map { Array($0.utf8) }
            for line in list.split(separator: 10) {
                guard let tab = line.firstIndex(of: 9), tab > line.startIndex else { continue }
                let n = line[line.startIndex..<tab]
                if let plain, !Self.might(n, plain) { continue }
                let name = String(decoding: n, as: UTF8.self), k = Self.words(name).joined(separator: " "), text = " " + k
                guard starts.allSatisfy(text.contains) else { continue }
                let at = line[line.index(after: tab)...].split(separator: 32).flatMap { numbered[String(decoding: $0, as: UTF8.self)] ?? [] }
                if !at.isEmpty { add(k, name, at) }
            }
        }
        let whole = w.joined(separator: " ")
        return found.sorted { a, b in
            if (a.key == whole) != (b.key == whole) { return a.key == whole }
            return a.value.at.count != b.value.at.count ? a.value.at.count > b.value.at.count : a.key < b.key
        }.prefix(limit).map { _, v in
            let year = { (i: Int) in entries[i].year.flatMap { Int($0.prefix(4)) } ?? 0 }
            return Person(name: v.name, entries: v.at.enumerated().sorted { (-year($0.element), $0.offset) < (-year($1.element), $1.offset) }.map { entries[$0.element] })
        }
    }
    /// Whether these bytes can hold the word. A name with accents, an apostrophe and the like always can: it is read as text.
    private static func might(_ name: Data, _ word: [UInt8]) -> Bool {
        name.withUnsafeBytes { b in
            let n = b.count, m = word.count
            var i = 0
            while i < n {
                if b[i] >= 128 || b[i] == 39 { return true }
                if i + m <= n {
                    var j = 0
                    while j < m, b[i + j] | (b[i + j] >= 65 && b[i + j] <= 90 ? 32 : 0) == word[j] { j += 1 }
                    if j == m { return true }
                }
                i += 1
            }
            return false
        }
    }

    /// "Penélope Cruz" and "PENELOPE CRUZ" are one person. The list's maker does the same.
    static func words(_ s: String) -> [String] {
        Search.fold(s).filter { $0 != "'" && $0 != "’" }.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
    /// "Jane Doe, John Roe" as sources write it.
    static func names(_ cast: String?) -> [String] {
        guard let cast else { return [] }
        var seen = Set<String>()
        return cast.split { ",/|;".contains($0) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { (3...60).contains($0.count) && seen.insert($0).inserted }
    }
    /// Which piece of the list has everybody that fits: that of any typed word will do. Mostly the first, so that it stays the same while typing goes on.
    public static func piece(_ typed: String) -> String? {
        let w = words(typed)
        guard w.reduce(0, { $0 + $1.count }) >= 3 else { return nil }
        let ok = { (x: String) in x.count >= 2 && x.prefix(2).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        return (w.first { $0.count >= 3 && ok($0) } ?? w.first(where: ok)).map { String($0.prefix(2)) }
    }
    /// Something else than a piece of the list (a Wi-Fi's login page, half a file) must not be kept.
    public static func whole(_ d: Data) -> Bool {
        guard (5...20_000_000).contains(d.count), d.last == 10, let l = d.split(separator: 10, maxSplits: 1).first, let tab = l.firstIndex(of: 9), tab > l.startIndex else { return false }
        let next = l.index(after: tab)
        return next < l.endIndex && (l[next] == UInt8(ascii: "m") || l[next] == UInt8(ascii: "s"))
    }
}
