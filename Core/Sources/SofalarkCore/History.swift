import Foundation

/// The viewer's favourites, places in films, and locked groups. One small file on the phone.
public struct History: Codable, Sendable, Equatable {
    public struct Watched: Codable, Hashable, Identifiable, Sendable {
        public var source: UUID
        public var entry: Entry
        public var episode: Episode?
        public var seconds: Double
        public var length: Double
        public var when: Date
        public var id: String { History.key(source, entry.id) }
        public var share: Double { length > 0 ? min(1, seconds / length) : 0 }
        public init(source: UUID, entry: Entry, episode: Episode? = nil, seconds: Double, length: Double, when: Date) {
            self.source = source; self.entry = entry; self.episode = episode; self.seconds = seconds; self.length = length; self.when = when
        }
    }
    public private(set) var favourites: [String] = []
    /// Newest first. One per film or series: a series stands at its last episode.
    public private(set) var watched: [Watched] = []
    /// Places in single films and episodes.
    public private(set) var places: [String: Double] = [:]
    /// Seen to the end.
    public private(set) var done: Set<String> = []
    public private(set) var channels: [String] = []
    public private(set) var locked: Set<String> = []
    /// Groups the viewer keeps at the top, first pinned first. Optional: files written before there were any must still be read.
    public private(set) var pinned: [String]?
    /// Groups the viewer doesn't want to see. No code needed, unlike `locked`. Optional like `pinned`.
    public private(set) var hidden: Set<String>?
    /// When each watch key (favourite, place/done, channel) last changed, in ms. The last-writer-wins key for syncing
    /// across a profile's devices. Optional so files written before sync still read.
    public private(set) var stamps: [String: Double]?
    public init() {}

    public static func key(_ source: UUID, _ id: String) -> String { source.uuidString + "/" + id }
    /// Milliseconds since 1970 — the unit the sync stamps use on every platform.
    public static func now() -> Double { Date().timeIntervalSince1970 * 1000 }
    private mutating func stamp(_ k: String, _ at: Double) { var s = stamps ?? [:]; s[k] = at; stamps = s }

    public func isFavourite(_ s: UUID, _ e: Entry) -> Bool { favourites.contains(Self.key(s, e.id)) }
    public mutating func toggleFavourite(_ s: UUID, _ e: Entry, at: Double = History.now()) {
        let k = Self.key(s, e.id)
        if let i = favourites.firstIndex(of: k) { favourites.remove(at: i) } else { favourites.append(k) }
        stamp(k, at)
    }

    public mutating func toggleLock(_ s: UUID, _ g: Group) {
        let k = Self.key(s, g.id)
        if locked.remove(k) == nil { locked.insert(k) }
    }
    public func isLocked(_ s: UUID, group: String) -> Bool { locked.contains(Self.key(s, group)) }

    public mutating func hide(_ s: UUID, _ groups: [String], _ on: Bool) {
        let k = Set(groups.map { Self.key(s, $0) }), h = on ? (hidden ?? []).union(k) : (hidden ?? []).subtracting(k)
        hidden = h.isEmpty ? nil : h
    }
    public func isHidden(_ s: UUID, _ group: String) -> Bool { hidden?.contains(Self.key(s, group)) ?? false }

    public mutating func togglePin(_ s: UUID, _ group: String) {
        let k = Self.key(s, group)
        var p = pinned ?? []
        if let i = p.firstIndex(of: k) { p.remove(at: i) } else { p.append(k) }
        pinned = p.isEmpty ? nil : p
    }
    public func isPinned(_ s: UUID, _ group: String) -> Bool { pinned?.contains(Self.key(s, group)) ?? false }

    public mutating func tunedIn(_ s: UUID, _ e: Entry, at: Double = History.now()) {
        let k = Self.key(s, e.id)
        channels.removeAll { $0 == k }
        channels.insert(k, at: 0)
        if channels.count > 20 { channels.removeLast(channels.count - 20) }
        stamp(k, at)
    }

    /// Where playback stood when it stopped. The first minute does not count as begun, the last five per cent count as finished.
    public mutating func stopped(_ s: UUID, _ e: Entry, _ ep: Episode?, at seconds: Double, of length: Double, when: Date = Date()) {
        guard length > 0, seconds.isFinite, length.isFinite else { return }
        let k = Self.key(s, ep?.id ?? e.id)
        let finished = seconds >= length * 0.95 || length - seconds < 60
        if finished { places[k] = nil; done.insert(k) }
        else if seconds >= 60 { places[k] = seconds; done.remove(k) }
        else if places[k] == nil { return }
        else { places[k] = nil } // went back to the start
        stamp(k, when.timeIntervalSince1970 * 1000)
        watched.removeAll { $0.source == s && $0.entry.id == e.id }
        if places[k] != nil || (finished && ep != nil) {
            // A finished episode keeps the series in the list: the next one is offered from there.
            watched.insert(Watched(source: s, entry: e, episode: ep, seconds: finished ? length : seconds, length: length, when: when), at: 0)
        }
        if watched.count > 60 { watched.removeLast(watched.count - 60) }
    }
    public func place(_ s: UUID, _ id: String) -> Double { places[Self.key(s, id)] ?? 0 }
    public func isDone(_ s: UUID, _ id: String) -> Bool { done.contains(Self.key(s, id)) }
    public mutating func forget(_ w: Watched) {
        watched.removeAll { $0.id == w.id }
        let k = Self.key(w.source, w.episode?.id ?? w.entry.id)
        places[k] = nil
        stamp(k, History.now())
    }

    /// A source was removed: nothing of it stays behind.
    public mutating func forget(source: UUID) {
        let p = source.uuidString + "/"
        favourites.removeAll { $0.hasPrefix(p) }
        channels.removeAll { $0.hasPrefix(p) }
        watched.removeAll { $0.source == source }
        places = places.filter { !$0.key.hasPrefix(p) }
        done = done.filter { !$0.hasPrefix(p) }
        locked = locked.filter { !$0.hasPrefix(p) }
        pinned = pinned?.filter { !$0.hasPrefix(p) }
        if pinned?.isEmpty == true { pinned = nil }
        hidden = hidden?.filter { !$0.hasPrefix(p) }
        if hidden?.isEmpty == true { hidden = nil }
        stamps = stamps?.filter { !$0.key.hasPrefix(p) }
        if stamps?.isEmpty == true { stamps = nil }
    }
}

/// One title or channel's watch state on the wire. Keyed by the entry id (the source is given separately, as a
/// fingerprint). `at` is the last-change time in ms — the key the server and every device merge on.
public struct SyncItem: Codable, Sendable, Equatable {
    public var item: String
    public var fav: Bool
    public var place: Double
    public var done: Bool
    public var kind: String   // "live" marks a recent channel; titles are ""
    public var seen: Double    // when last played, ms (0 if never)
    public var at: Double      // last change, ms — last-writer-wins key
    public init(item: String, fav: Bool = false, place: Double = 0, done: Bool = false, kind: String = "", seen: Double = 0, at: Double) {
        self.item = item; self.fav = fav; self.place = place; self.done = done; self.kind = kind; self.seen = seen; self.at = at
    }
}

extension History {
    /// Everything worth syncing for one source, keyed by entry id (the source prefix stripped). Only items that carry
    /// a change stamp are sent. The continue-watching list itself is rebuilt from places by the app, not synced here.
    public func items(for source: UUID) -> [SyncItem] {
        let prefix = source.uuidString + "/"
        let favSet = Set(favourites), chanSet = Set(channels)
        var seenOf: [String: Double] = [:]
        for w in watched where w.source == source {
            let ms = w.when.timeIntervalSince1970 * 1000
            seenOf[Self.key(source, w.entry.id)] = ms
            if let e = w.episode { seenOf[Self.key(source, e.id)] = ms }
        }
        var keys = Set<String>()
        for k in favourites where k.hasPrefix(prefix) { keys.insert(k) }
        for k in places.keys where k.hasPrefix(prefix) { keys.insert(k) }
        for k in done where k.hasPrefix(prefix) { keys.insert(k) }
        for k in chanSet where k.hasPrefix(prefix) { keys.insert(k) }
        return keys.compactMap { k in
            guard let at = stamps?[k], at > 0 else { return nil }
            let live = chanSet.contains(k)
            return SyncItem(item: String(k.dropFirst(prefix.count)), fav: favSet.contains(k), place: places[k] ?? 0,
                            done: done.contains(k), kind: live ? "live" : "", seen: seenOf[k] ?? (live ? at : 0), at: at)
        }
    }

    /// Fold the server's items (each already the newest for its id there) into this history, last-writer-wins by `at`.
    /// Returns true if anything changed, so the app knows to rebuild continue-watching and save.
    @discardableResult public mutating func merge(_ items: [SyncItem], source: UUID) -> Bool {
        var changed = false
        for it in items {
            let k = Self.key(source, it.item)
            guard it.at > (stamps?[k] ?? 0) else { continue }   // ours is newer or the same — keep it
            if it.fav { if !favourites.contains(k) { favourites.append(k) } } else { favourites.removeAll { $0 == k } }
            if it.done { done.insert(k); places[k] = nil }
            else { done.remove(k); places[k] = it.place > 0 ? it.place : nil }
            if it.kind == "live", !channels.contains(k) { channels.insert(k, at: 0); if channels.count > 20 { channels.removeLast(channels.count - 20) } }
            stamp(k, it.at)
            changed = true
        }
        return changed
    }
}

/// Finds titles by any of their words, whatever the accents.
public struct Search: Sendable {
    private let rows: [(text: String, entry: Entry)]
    public init(_ entries: [Entry]) { rows = entries.map { (" " + Self.fold($0.title), $0) } }

    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")) }

    /// Titles in which every typed word begins a word; those that begin with what was typed come first.
    public func find(_ typed: String, limit: Int = 60) -> [Entry] {
        let whole = Self.fold(typed).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let first = whole.first else { return [] }
        let start = " " + whole.joined(separator: " ")
        var best: [Entry] = [], rest: [Entry] = []
        for r in rows {
            guard r.text.contains(first) else { continue }
            if r.text.hasPrefix(start) { best.append(r.entry); if best.count >= limit { break }; continue }
            if rest.count < limit, whole.allSatisfy({ Self.begins($0, in: r.text) }) { rest.append(r.entry) }
        }
        return Array((best + rest).prefix(limit))
    }
    private static func begins(_ word: String, in text: String) -> Bool {
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = text[text.index(before: r.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            from = r.upperBound
        }
        return false
    }
}
