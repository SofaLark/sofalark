import Foundation

/// What can be watched without Pro: two movies and three episodes. Live channels are free, and so are the films that come with the app.
/// A title counts once it has really played, and stays free after that: it can be finished, or seen again.
/// Kept as short codes, not names, so the list says nothing about what somebody watched.
public struct FreeTitles: Equatable, Sendable {
    public static let movies = 2, episodes = 3
    private var used: [String]

    public init(_ text: String? = nil) { used = (text ?? "").split(separator: ",").map(String.init) }
    public var text: String { used.joined(separator: ",") }

    /// The title itself, not its place in the source: a source that is removed and added again changes nothing.
    static func code(_ e: Entry, _ ep: Episode?) -> String? {
        guard e.kind != .live else { return nil }
        let name = e.title.lowercased().filter { $0.isLetter || $0.isNumber } + "|" + (e.kind == .movie ? e.year ?? "" : ep.map { "\($0.season)x\($0.number)" } ?? "")
        var h: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a: the same on every start, unlike Swift's own
        for b in name.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return (e.kind == .movie ? "m" : "e") + String(h, radix: 36)
    }
    public func left(_ k: Kind) -> Int {
        switch k {
        case .live: return .max
        case .movie: return max(0, Self.movies - used.filter { $0.hasPrefix("m") }.count)
        case .series: return max(0, Self.episodes - used.filter { $0.hasPrefix("e") }.count)
        }
    }
    /// One of the free ones already.
    public func has(_ e: Entry, _ ep: Episode? = nil) -> Bool { Self.code(e, ep).map(used.contains) ?? false }
    public func allows(_ e: Entry, _ ep: Episode? = nil) -> Bool { left(e.kind) > 0 || has(e, ep) }

    /// Three minutes in, or half of something short. A film that was opened by mistake, or didn't play, costs nothing.
    public mutating func watched(_ e: Entry, _ ep: Episode? = nil, at: Double, of length: Double) {
        guard let c = Self.code(e, ep), length > 0, at >= min(180, length / 2), !used.contains(c) else { return }
        used.append(c)
    }
}
