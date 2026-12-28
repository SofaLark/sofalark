import SofalarkCore
import SwiftUI

/// A catalogue sorted for showing. Made away from the main thread: there can be tens of thousands of titles.
struct Shelves: Sendable {
    let groups: [Kind: [SofalarkCore.Group]]
    /// Netflix, Disney+ and so on (see `Platforms`). Their titles are in `byGroup` as well.
    let platforms: [Kind: [SofalarkCore.Group]]
    /// The source's groups within a platform, by the platform's id.
    let inside: [String: [SofalarkCore.Group]]
    let byGroup: [String: [Entry]]
    let byID: [String: Entry]
    let newest: [Kind: [Entry]]
    let search: Search
    let empty: Bool

    static let none = Shelves(Catalogue(), hidden: [])
    init(_ c: Catalogue, hidden: Set<String>) {
        let seen = hidden.isEmpty ? c.entries : c.entries.filter { !hidden.contains($0.group) }
        var by: [String: [Entry]] = [:]
        for e in seen { by[e.group, default: []].append(e) }
        var made: [Kind: [SofalarkCore.Group]] = [:], within: [String: [SofalarkCore.Group]] = [:]
        if !c.isEmpty {
            for k in [Kind.movie, .series] {
                for s in Platforms.shelves(k, seen, c.groups, Self.list) { by[s.group.id] = s.entries; within[s.group.id] = s.inside; made[k, default: []].append(s.group) }
            }
        }
        platforms = made
        inside = within
        byGroup = by
        groups = Dictionary(grouping: c.groups.filter { by[$0.id] != nil }, by: \.kind)
        byID = Dictionary(seen.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var n: [Kind: [Entry]] = [:]
        for k in [Kind.movie, .series] {
            n[k] = Array(seen.lazy.filter { $0.kind == k && $0.added != nil }.sorted { $0.added! > $1.added! }.prefix(20))
        }
        newest = n
        search = Search(seen)
        empty = c.isEmpty
    }

    /// The one in the app, or the one from the website if that is newer. A list fetched now is used from the next start on.
    private static let list: PlatformList = {
        let inside = Bundle.main.url(forResource: "platforms", withExtension: "tsv").flatMap { try? Data(contentsOf: $0) } ?? Data()
        guard let d = try? Data(contentsOf: fetched), PlatformList.day(d) > PlatformList.day(inside) else { return PlatformList(inside) }
        return PlatformList(d)
    }()
    private static let fetched = Disk.support.appendingPathComponent("platforms.tsv")
    /// About once a week. Nothing is sent along; when it doesn't work, the list we have stays.
    static func renewList() async {
        let key = "platforms.asked", last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard abs(last.timeIntervalSinceNow) > 7 * 86_400, let u = URL(string: "https://sofalark.com/platforms.tsv"), let d = try? await WebFetcher().data(u) else { return }
        UserDefaults.standard.set(Date(), forKey: key)
        let ok = await Task.detached(priority: .utility) { PlatformList.whole(d) }.value
        if ok { try? d.write(to: fetched, options: .atomic) }
    }
    /// A chosen group, or one of the source's groups within a platform: "movie:platform:Netflix|movie:12".
    static func parts(_ id: String) -> (group: String, inside: String?) {
        guard id.contains(":platform:"), let i = id.firstIndex(of: "|") else { return (id, nil) }
        return (String(id[..<i]), String(id[id.index(after: i)...]))
    }
    func titles(_ id: String) -> [Entry]? {
        let p = Self.parts(id)
        guard let all = byGroup[p.group] else { return nil }
        return p.inside.map { g in all.filter { $0.group == g } } ?? all
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sources: [Source]
    @Published private(set) var current: Source?
    @Published private(set) var shelves = Shelves.none
    @Published private(set) var guide = Guide() { didSet { guideStamp += 1 } }
    /// The whole guide is on its way: that can take a minute.
    @Published private(set) var readingGuide = false
    /// What channels the guide knows nothing about said when they were asked alone, by their id. For the guide's grid.
    @Published private(set) var asked: [String: [Programme]] = [:] { didSet { guideStamp += 1 } }
    private(set) var guideStamp = 0
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var history: History { didSet { if history != oldValue { Disk.write(history, historyFile) } } }
    /// Locked groups show until the app is closed.
    @Published private(set) var unlocked = false

    /// Kept up to date from Pro by SofalarkApp.
    @Published var hasPro = UserDefaults.standard.bool(forKey: "pro")
    @Published private(set) var free = FreeTitles(Keychain.get("titles", in: AppModel.freeService)) {
        didSet { if free != oldValue { Keychain.set("titles", free.text, in: Self.freeService) } }
    }
    /// Not the one that is cleared on a fresh start: deleting the app doesn't bring the free ones back.
    private static let freeService = "sofalark.free"
    /// Why Pro is being offered, when somebody wanted to watch something it takes Pro for.
    struct Offer: Identifiable { let id = UUID(); let reason: String }
    @Published var offer: Offer?

    private var catalogue = Catalogue()
    private var work: Task<Void, Never>?
    private let sourcesFile = Disk.support.appendingPathComponent("sources.json")
    private let historyFile = Disk.support.appendingPathComponent("history.json")

    init() {
        if !UserDefaults.standard.bool(forKey: "begun") { Keychain.clear(); UserDefaults.standard.set(true, forKey: "begun") }
        #if DEBUG
        if CommandLine.arguments.contains("--fresh") { try? FileManager.default.removeItem(at: sourcesFile); try? FileManager.default.removeItem(at: historyFile); Vault().token = nil; Keychain.set("titles", nil, in: Self.freeService); free = FreeTitles() } // each walk starts from nothing
        if CommandLine.arguments.contains("--free-used") { free = FreeTitles("m1,m2,e1,e2,e3") } // for the pictures of the screens
        #endif
        sources = Disk.read([Source].self, sourcesFile) ?? []
        history = Disk.read(History.self, historyFile) ?? History()
        Playback.shared.onStopped = { [weak self] p, at, length in
            MainActor.assumeIsolated { // at once: the next title is weighed right after this one
                guard let self = self else { return }
                self.history.stopped(p.source, p.entry, p.episode, at: at, of: length)
                if !self.hasPro, !self.isDemo(p.source) { self.free.watched(p.entry, p.episode, at: at, of: length) }
            }
        }
        Playback.shared.allows = { [weak self] p in MainActor.assumeIsolated { self?.mayWatch(p.entry, p.episode, source: p.source) ?? true } }
        Playback.shared.onRefused = { [weak self] p in
            // once the player has gone from the screen
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self?.refuse(p.entry) } }
        }
        let last = UserDefaults.standard.string(forKey: "source")
        if let s = sources.first(where: { $0.id.uuidString == last }) ?? sources.first { select(s) }
    }

    // MARK: sources

    /// Checks a new source by loading it; throws what's wrong with it in words for the viewer.
    func add(_ s: Source, password: String? = nil) async throws {
        if let p = password { Keychain.set(s.id.uuidString, p) }
        do {
            if let l = login(s) { _ = try await l.check() } else { Disk.write(try await playlist(s), catalogueFile(s)) }
        } catch { Keychain.set(s.id.uuidString, nil); removeFile(s); throw error }
        sources.append(s)
        Disk.write(sources, sourcesFile)
        select(s)
    }

    func rename(_ s: Source, _ name: String) { change(s) { $0.name = name } }
    func setGuide(_ s: Source, _ address: String?) {
        change(s) { $0.guide = address }
        if current?.id == s.id { refresh() }
    }
    private func change(_ s: Source, _ f: (inout Source) -> Void) {
        guard let i = sources.firstIndex(where: { $0.id == s.id }) else { return }
        f(&sources[i])
        if current?.id == s.id { current = sources[i] }
        Disk.write(sources, sourcesFile)
    }

    func remove(_ s: Source) {
        sources.removeAll { $0.id == s.id }
        Disk.write(sources, sourcesFile)
        Keychain.set(s.id.uuidString, nil)
        removeFile(s)
        for f in [catalogueFile(s), guideFile(s)] { try? FileManager.default.removeItem(at: f) }
        history.forget(source: s.id)
        if !hasLocks { Keychain.set("lock", nil) } // the way out for a forgotten code
        if current?.id == s.id {
            work?.cancel()
            current = nil; catalogue = Catalogue(); shelves = .none; guide = Guide(); problem = nil; loading = false
            if let next = sources.first { select(next) }
        }
    }
    private func removeFile(_ s: Source) {
        if case .file(let n) = s.place { try? FileManager.default.removeItem(at: Disk.support.appendingPathComponent(n)) }
    }

    func login(_ s: Source) -> Login? {
        guard case .login(let server, let user) = s.place else { return nil }
        return Login(server: server, user: user, password: Keychain.get(s.id.uuidString) ?? "", fetcher: WebFetcher())
    }

    private func playlist(_ s: Source) async throws -> Catalogue {
        let d: Data
        switch s.place {
        case .playlist(let a):
            guard let u = URL(string: a), u.scheme == "http" || u.scheme == "https" else { throw SourceError.badAddress }
            d = try await WebFetcher().data(u)
        case .file(let n): d = (try? Data(contentsOf: Disk.support.appendingPathComponent(n))) ?? Data()
        case .demo: d = Bundle.main.url(forResource: "demo", withExtension: "m3u").flatMap { try? Data(contentsOf: $0) } ?? Data()
        case .login: return Catalogue()
        }
        return try await Task.detached(priority: .userInitiated) { try Playlist.read(d) }.value
    }

    // MARK: loading

    private func catalogueFile(_ s: Source) -> URL { Disk.caches.appendingPathComponent("c-\(s.id.uuidString).json") }
    private func guideFile(_ s: Source) -> URL { Disk.caches.appendingPathComponent("g-\(s.id.uuidString).json") }

    func select(_ s: Source) {
        current = s
        UserDefaults.standard.set(s.id.uuidString, forKey: "source")
        shelves = .none; guide = Guide(); problem = nil; catalogue = Catalogue(); asked = [:]
        run(s, force: false)
    }
    func refresh() { asked = [:]; if let s = current { run(s, force: true) } }

    private func run(_ s: Source, force: Bool) {
        work?.cancel()
        loading = true; readingGuide = false
        problem = nil
        work = Task {
            let file = catalogueFile(s), gfile = guideFile(s)
            if catalogue.isEmpty, let c = await Task.detached(operation: { Disk.read(Catalogue.self, file) }).value {
                guard !Task.isCancelled else { return }
                await show(c)
                let g = await Task.detached(operation: { Disk.read(Guide.self, gfile) }).value
                guard !Task.isCancelled else { return }
                if let g = g { guide = g }
            }
            if force || catalogue.isEmpty || (Disk.age(file) ?? .infinity) > 12 * 3600 {
                do { try await load(s) } catch is CancellationError { return } catch {
                    guard !Task.isCancelled else { return }
                    problem = (error as? SourceError)?.message ?? error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            loading = false
            if force || guide.isEmpty || (Disk.age(gfile) ?? .infinity) > 12 * 3600 {
                readingGuide = true
                await loadGuide(s)
                if !Task.isCancelled { readingGuide = false }
            }
        }
    }

    private func load(_ s: Source) async throws {
        var new = Catalogue()
        if let l = login(s) {
            _ = try await l.check()
            // Channels first, then movies, then series, each shown as soon as it is there.
            var worst: Error?
            let first = catalogue.isEmpty
            for k in [Kind.live, .movie, .series] {
                do {
                    let r = try await l.load(k)
                    try Task.checkCancellation()
                    new.groups += r.groups; new.entries += r.entries
                    if first { await show(new) }
                } catch let e as CancellationError { throw e } catch { worst = error }
            }
            if new.isEmpty { throw worst ?? SourceError.empty }
            new.guide = l.guide.absoluteString
        } else { new = try await playlist(s) }
        try Task.checkCancellation()
        await show(new)
        let file = catalogueFile(s)
        var keep = new
        if case .login = s.place { keep.guide = nil } // holds the password
        let kept = keep
        await Task.detached { Disk.write(kept, file) }.value
    }

    private func show(_ c: Catalogue) async {
        catalogue = c
        await reshelve()
    }
    private func reshelve() async {
        let c = catalogue, id = current?.id
        let hidden = unlocked || id == nil ? [] : Set(c.groups.map(\.id).filter { history.isLocked(id!, group: $0) })
        let s = await Task.detached(priority: .userInitiated) { Shelves(c, hidden: hidden) }.value
        if current?.id == id { shelves = s }
    }

    private func loadGuide(_ s: Source) async {
        guard let a = s.guide ?? login(s)?.guide.absoluteString ?? catalogue.guide, let u = URL(string: a) else { return }
        guard let f = try? await WebFetcher.download(u) else { return }
        let now = Date(), scratch = FileManager.default.temporaryDirectory
        let g = await Task.detached(priority: .utility) { () -> Guide? in
            defer { try? FileManager.default.removeItem(at: f) }
            return try? Guide.read(file: f, from: now.addingTimeInterval(-2 * 3600), to: now.addingTimeInterval(48 * 3600), scratch: scratch)
        }.value
        guard let got = g, !Task.isCancelled, current?.id == s.id else { return }
        guide = got
        let file = guideFile(s)
        await Task.detached { Disk.write(got, file) }.value
    }

    private var toAsk: [Entry] = [], asking = 0
    /// Two at a time, what is in sight now before what was passed.
    func ask(_ e: Entry) {
        guard asked[e.id] == nil, let s = current, login(s) != nil else { return }
        toAsk.removeAll { $0.id == e.id }
        toAsk.append(e)
        askNext()
    }
    private func askNext() {
        guard asking < 2, let e = toAsk.popLast() else { return }
        guard asked[e.id] == nil else { return askNext() }
        asking += 1
        let from = current?.id
        Task {
            let l = await programmes(e)
            asking -= 1
            if current?.id == from { asked[e.id] = l } else { toAsk = [] }
            askNext()
        }
    }

    /// What is on this channel: from the guide, else asked for this channel alone.
    func programmes(_ e: Entry) async -> [Programme] {
        let have = guide.list(e)
        if !have.isEmpty { return have }
        guard let s = current, let l = login(s) else { return [] }
        return (try? await l.shortGuide(e)) ?? []
    }

    func details(_ e: Entry) async -> Details {
        if let s = current, let l = login(s) { return (try? await l.details(e)) ?? Details() }
        var d = Details()
        d.episodes = (catalogue.episodes[e.id] ?? []).sorted { ($0.season, $0.number) < ($1.season, $1.number) }
        return d
    }

    // MARK: playing

    private func isDemo(_ id: UUID) -> Bool { sources.first { $0.id == id }?.place == .demo }
    /// Without Pro: live channels, the films that come with the app, and a few movies and episodes.
    func mayWatch(_ e: Entry, _ ep: Episode? = nil, source: UUID? = nil) -> Bool {
        hasPro || e.kind == .live || (source ?? current?.id).map(isDemo) == true || free.allows(e, ep)
    }
    /// A line under the Play button. nil: nothing to say.
    func freeNote(_ e: Entry, _ ep: Episode? = nil) -> String? {
        guard !hasPro, e.kind != .live, current.map({ isDemo($0.id) }) != true else { return nil }
        if free.has(e, ep) { return "One of your free \(e.kind == .movie ? "movies" : "episodes")." }
        let n = free.left(e.kind), what = e.kind == .movie ? (n == 1 ? "movie" : "movies") : (n == 1 ? "episode" : "episodes")
        return n > 0 ? "\(n) free \(what) left. Pro has no limit." : "You've watched your free \(what). Pro has no limit."
    }
    private func refuse(_ e: Entry) {
        offer = Offer(reason: e.kind == .movie ? "You've watched your \(FreeTitles.movies) free movies. With Pro you can watch them all."
                                               : "You've watched your \(FreeTitles.episodes) free episodes. With Pro you can watch them all.")
    }
    private func start(_ p: Playable, from at: Double, then queue: [Playable] = []) {
        Playback.shared.report() // what still plays on a TV counts first
        guard mayWatch(p.entry, p.episode) else { refuse(p.entry); return }
        Playback.shared.play(p, from: at, then: queue)
    }

    func playable(_ e: Entry, _ ep: Episode? = nil, source: Source? = nil) -> Playable? {
        guard let s = source ?? current else { return nil }
        var url: URL?
        if let l = login(s) { url = ep.map { l.address($0) } ?? l.address(e) }
        else if let a = ep?.address ?? e.address { url = e.kind == .live ? Playlist.liveAddress(a) : URL(string: a) }
        guard let u = url else { return nil }
        return Playable(url: u, title: e.title, subtitle: ep.map { "Season \($0.season), episode \($0.number): \($0.title)" } ?? "", source: s.id, entry: e, episode: ep)
    }

    func play(_ e: Entry, fromStart: Bool = false) {
        guard let s = current, let p = playable(e) else { return }
        if e.kind == .live { history.tunedIn(s.id, e) }
        start(p, from: fromStart ? 0 : history.place(s.id, e.id))
    }
    func play(_ e: Entry, _ ep: Episode, _ d: Details, fromStart: Bool = false) {
        guard let s = current, let p = playable(e, ep) else { return }
        start(p, from: fromStart ? 0 : history.place(s.id, ep.id), then: d.after(ep).compactMap { playable(e, $0) })
    }
    /// From the "Continue watching" row; a finished episode leads to the next one.
    func resume(_ w: History.Watched) async {
        guard let ep = w.episode else { play(w.entry); return }
        let d = await details(w.entry)
        guard let here = d.episodes.first(where: { $0.id == ep.id }) else { play(w.entry, ep, d); return }
        if w.share >= 0.95 { if let next = d.after(here).first { play(w.entry, next, d) } } else { play(w.entry, here, d) }
    }

    // MARK: favourites, lock

    func isFavourite(_ e: Entry) -> Bool { current.map { history.isFavourite($0.id, e) } ?? false }
    func toggleFavourite(_ e: Entry) { if let s = current { history.toggleFavourite(s.id, e) } }
    func favourites(_ kinds: Set<Kind>) -> [Entry] {
        guard let s = current else { return [] }
        let p = s.id.uuidString + "/"
        return history.favourites.compactMap { $0.hasPrefix(p) ? shelves.byID[String($0.dropFirst(p.count))] : nil }.filter { kinds.contains($0.kind) }
    }
    var recentChannels: [Entry] {
        guard let s = current else { return [] }
        let p = s.id.uuidString + "/"
        return history.channels.compactMap { $0.hasPrefix(p) ? shelves.byID[String($0.dropFirst(p.count))] : nil }
    }
    var watching: [History.Watched] { history.watched.filter { $0.source == current?.id && shelves.byID[$0.entry.id] != nil } }
    func forget(_ w: History.Watched) { history.forget(w) }

    func isPinned(_ g: SofalarkCore.Group) -> Bool { current.map { history.isPinned($0.id, g.id) } ?? false }
    func togglePin(_ g: SofalarkCore.Group) { if let s = current { history.togglePin(s.id, g.id) } }
    /// In the order they were pinned. A group that is locked or gone isn't there.
    func pinned(_ kind: Kind) -> [SofalarkCore.Group] {
        guard let s = current, let all = history.pinned else { return [] }
        let p = s.id.uuidString + "/", here = (shelves.platforms[kind] ?? []) + (shelves.groups[kind] ?? [])
        return all.compactMap { k in k.hasPrefix(p) ? here.first { $0.id == k.dropFirst(p.count) } : nil }
    }

    var allGroups: [SofalarkCore.Group] { catalogue.groups }
    func isLocked(_ g: SofalarkCore.Group) -> Bool { current.map { history.isLocked($0.id, group: g.id) } ?? false }
    func toggleLock(_ g: SofalarkCore.Group) { if let s = current { history.toggleLock(s.id, g); Task { await reshelve() } } }
    var hasLocks: Bool { !history.locked.isEmpty }
    func setUnlocked(_ v: Bool) { unlocked = v; Task { await reshelve() } }
}
