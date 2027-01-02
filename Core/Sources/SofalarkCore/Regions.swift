import Foundation

/// Groups that begin with the same country or language ("USA | News", "[EN] Kids", "UK Sports") belong together.
public struct Region: Identifiable, Equatable, Sendable {
    public let name: String
    public let groups: [Group]
    public var id: String { name }

    /// A word and then a sign that parts it from the rest, or a short one in capitals.
    public static func prefix(_ name: String) -> String {
        let s = name.drop { !$0.isLetter && !$0.isNumber }
        let word = s.prefix { $0.isLetter }, after = s[word.endIndex...]
        guard (2...12).contains(word.count) else { return "" }
        if let c = after.drop(while: { $0.isWhitespace }).first, "|┃:/\\-–—·•»>])".contains(c) { return String(word) }
        return word.count <= 4 && after.first?.isWhitespace == true && word.allSatisfy(\.isUppercase) ? String(word) : ""
    }

    /// In the order in which each first appears. A beginning that only one group has is none; those come last, as "Other". Empty when there are none at all.
    public static func of(_ groups: [Group]) -> [Region] {
        var order: [String] = [], by: [String: [Group]] = [:]
        for g in groups { let k = prefix(g.name).lowercased(); if by[k] == nil { order.append(k) }; by[k, default: []].append(g) }
        let together = order.filter { !$0.isEmpty && by[$0]!.count > 1 }
        guard !together.isEmpty else { return [] }
        let out = together.map { Region(name: $0.count <= 4 ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst(), groups: by[$0]!) }
        let known = Set(together), rest = groups.filter { !known.contains(prefix($0.name).lowercased()) }
        guard !rest.isEmpty else { return out }
        // A name that is only a genre ("Horror", "Western Movies") has no country or language to group it, so it would
        // otherwise land in "Other". Gather those into one "Genres" section; true leftovers stay in "Other".
        let genres = rest.filter { Genres.name($0.name) != nil }
        let leftover = rest.filter { Genres.name($0.name) == nil }
        var extra: [Region] = []
        if !genres.isEmpty {
            let sorted = genres.sorted { (Genres.name($0.name) ?? "", $0.name) < (Genres.name($1.name) ?? "", $1.name) }
            extra.append(Region(name: "Genres", groups: sorted))
        }
        if !leftover.isEmpty { extra.append(Region(name: "Other", groups: leftover)) }
        return out + extra
    }
}
