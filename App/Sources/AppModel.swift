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
    let people: People
    let empty: Bool

    static let none = Shelves(Catalogue(), locked: [], hidden: [])
    init(_ c: Catalogue, locked: Set<String>, hidden: Set<String>) {
        let open = locked.isEmpty ? c.entries : c.entries.filter { !locked.contains($0.group) }
        let seen = hidden.isEmpty ? open : open.filter { !hidden.contains($0.group) }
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
        // Also what is in hidden groups: a favourite is a choice of its own. Not what is locked.
        byID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var n: [Kind: [Entry]] = [:]
        for k in [Kind.movie, .series] {
            n[k] = Array(seen.lazy.filter { $0.kind == k && $0.added != nil }.sorted { $0.added! > $1.added! }.prefix(20))
        }
        newest = n
        search = Search(seen)
        people = People(seen)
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

/// Who is in which film: pieces of a list on the website, by the first two letters of a name (see `People`). Only those two letters are asked for.
actor PeopleFile {
    static let shared = PeopleFile()
    #if DEBUG
    static let at = UserDefaults.standard.string(forKey: "people") ?? "https://sofalark.com/people/" // a test's own server
    #else
    static let at = "https://sofalark.com/people/"
    #endif
    private let folder: URL = {
        let u = Disk.caches.appendingPathComponent("people", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private var missed: [String: Date] = [:]

    private func file(_ typed: String) -> URL? { People.piece(typed).map { folder.appendingPathComponent($0 + ".tsv") } }
    func kept(_ typed: String) -> Data? { file(typed).flatMap { try? Data(contentsOf: $0) } }
    /// Not there yet, or a week old. After a failure not again for some minutes.
    func wanted(_ typed: String) -> Bool {
        guard let f = file(typed) else { return false }
        return (Disk.age(f) ?? .infinity) > 7 * 86_400 && -(missed[f.lastPathComponent]?.timeIntervalSinceNow ?? -.infinity) > 300
    }
    func fetch(_ typed: String) async -> Data? {
        guard let f = file(typed), let u = URL(string: Self.at + f.lastPathComponent) else { return nil }
        if let d = try? await WebFetcher().data(u), People.whole(d) { try? d.write(to: f, options: .atomic); return d }
        if !Task.isCancelled { missed[f.lastPathComponent] = Date() }
        return nil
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
    private(set) var guideStamp = 0 { didSet { typicalEnd = nil } }
    /// When, also the ones that said nothing: after half an hour they may be asked again.
    private var askedAt: [String: Date] = [:]
    /// Goes up as the search for empty channels finds something.
    @Published private(set) var filled = 0
    private var typicalEnd: Date?
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var history: History { didSet { if history != oldValue { Disk.write(history, historyFile) } } }
    /// Locked groups show until the app is closed.
    @Published private(set) var unlocked = false

    /// Kept up to date from Pro by SofalarkApp.
    @Published var hasPro = UserDefaults.standard.bool(forKey: "pro")

    /// A lightweight view of the account just for watch profiles and history sync. It shares the Keychain token the main
    /// Pro sign-in manages (same Vault), so it needs no sign-in of its own and only ever makes signed calls.
    private let account: Account? = SignIn.url.map { Account(base: $0, device: "sync", name: "sync", vault: Vault()) { r in
        let (d, a) = try await WebFetcher.session.data(for: r)
        return (d, (a as? HTTPURLResponse)?.statusCode ?? 0)
    } }
    /// The household's watch profiles, and the one chosen on this device (persisted). nil profile → the picker asks.
    @Published private(set) var profiles: [Account.Profile] = []
    @Published var profile: String? = UserDefaults.standard.string(forKey: "sync.profile") { didSet { UserDefaults.standard.set(profile, forKey: "sync.profile") } }
    /// The chosen profile's name, once the list is loaded. Used for the "Welcome, …" line on Home.
    var activeProfileName: String? { profile.flatMap { id in profiles.first { $0.id == id }?.name } }
    private var syncTask: Task<Void, Never>?
    @Published private(set) var free = FreeTitles(Keychain.get("titles", in: AppModel.freeService)) {
        didSet { if free != oldValue { Keychain.set("titles", free.text, in: Self.freeService) } }
    }
    /// Not the one that is cleared on a fresh start: deleting the app doesn't bring the free ones back.
    private static let freeService = "sofalark.free"
    /// Why Pro is being offered, when somebody wanted to watch something it takes Pro for.
    struct Offer: Identifiable { let id = UUID(); let reason: String }
    @Published var offer: Offer?

    private var catalogue = Catalogue()
    /// episode id → its series id, for the current catalogue. Lets continue-watching place a synced resume on the right series.
    private var episodeOwner: [String: String] = [:]
    private var work: Task<Void, Never>?
    /// The server that answered last, by source, for those that have two. Until the app is closed: then the first one gets another chance.
    private var turned: [UUID: String] = [:]
    /// When a group's channels were asked for alone.
    private var renewed: [String: Date] = [:]
    /// By source: when the guide and the list were last tried, and when a fresh guide didn't reach further than the old one.
    private var triedGuide: [UUID: Date] = [:], triedList: [UUID: Date] = [:], stuck: [UUID: Date] = [:]
    private let sourcesFile = Disk.support.appendingPathComponent("sources.json")
    private let historyFile = Disk.support.appendingPathComponent("history.json")

    init() {
        if !UserDefaults.standard.bool(forKey: "begun") { Keychain.clear(); UserDefaults.standard.set(true, forKey: "begun") }
        #if DEBUG
        if CommandLine.arguments.contains("--fresh") { try? FileManager.default.removeItem(at: sourcesFile); try? FileManager.default.removeItem(at: historyFile); Vault().token = nil; Keychain.set("titles", nil, in: Self.freeService); free = FreeTitles() } // each walk starts from nothing
        if CommandLine.arguments.contains("--free-used") { free = FreeTitles("m1,m2,e1,e2,e3") } // for the pictures of the screens
        #endif
        WayOut.begin()
        sources = Disk.read([Source].self, sourcesFile) ?? []
        history = Disk.read(History.self, historyFile) ?? History()
        Playback.shared.onStopped = { [weak self] p, at, length in
            MainActor.assumeIsolated { // at once: the next title is weighed right after this one
                guard let self = self else { return }
                self.history.stopped(p.source, p.entry, p.episode, at: at, of: length)
                if !self.hasPro, !self.isDemo(p.source) { self.free.watched(p.entry, p.episode, at: at, of: length) }
                self.syncSoon()
            }
        }
        Playback.shared.onWorks = { [weak self] p in
            MainActor.assumeIsolated {
                guard let self = self, let s = self.sources.first(where: { $0.id == p.source }), let b = s.backup, case .login(let server, _) = s.place else { return }
                self.turned[s.id] = p.url.absoluteString.hasPrefix(b + "/") && !p.url.absoluteString.hasPrefix(server + "/") ? b : server
            }
        }
        Playback.shared.allows = { [weak self] p in MainActor.assumeIsolated { self?.mayWatch(p.entry, p.episode, source: p.source) ?? true } }
        Playback.shared.tune = { [weak self] e in MainActor.assumeIsolated { self?.tuned(e) } }
        Playback.shared.before = { [weak self] e in MainActor.assumeIsolated { self?.before(e) } }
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
        let second = s.backup != nil && turned[s.id] == s.backup, id = s.id
        return Login(server: second ? s.backup! : server, user: user, password: Keychain.get(s.id.uuidString) ?? "", fetcher: WebFetcher(), backup: second ? server : s.backup) { on in
            Task { @MainActor [weak self] in self?.turned[id] = on }
        }
    }
    /// A second address for the same account.
    func setBackup(_ s: Source, _ address: String?) { turned[s.id] = nil; change(s) { $0.backup = address } }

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
        shelves = .none; guide = Guide(); problem = nil; catalogue = Catalogue(); asked = [:]; askedAt = [:]; toAsk = []
        run(s, force: false)
    }
    func refresh() { asked = [:]; askedAt = [:]; if let s = current { run(s, force: true) } }
    /// iOS keeps an app for days: what is on now has to come from today's guide.
    func lookAgain() {
        guard let s = current, !loading, !working else { return }
        if (Disk.age(catalogueFile(s)) ?? .infinity) > 12 * 3600, since(triedList[s.id]) > 1800 { run(s, force: false) } else { freshen() }
    }
    private func since(_ d: Date?) -> TimeInterval { d.map { Date().timeIntervalSince($0) } ?? .infinity }
    /// The guide is being fetched, with or without the one that is there showing meanwhile.
    private var working = false
    /// Gets the guide again when it is old or soon over; the one that is there stays until then.
    private func freshen() {
        guard let s = current, !loading, !working, since(triedGuide[s.id]) > 1800, isOld(s) else { return }
        work = Task { await loadGuide(s) }
    }
    private func isOld(_ s: Source) -> Bool {
        guard !guide.isEmpty else { return true }
        let end = typicalEnd ?? guide.typicalEnd
        typicalEnd = end
        return Guide.isOld(age: Disk.age(guideFile(s)) ?? .infinity, end: end, now: Date(), dear: WayOut.dear, stuck: since(stuck[s.id]))
    }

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
                triedList[s.id] = Date()
                do { try await load(s) } catch is CancellationError { return } catch {
                    guard !Task.isCancelled else { return }
                    problem = (error as? SourceError)?.message ?? error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            loading = false
            if force || isOld(s) {
                readingGuide = force || guide.isEmpty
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
        let gone = id == nil ? [] : Set(c.groups.map(\.id).filter { history.isHidden(id!, $0) })
        let built = await Task.detached(priority: .userInitiated) { () -> (Shelves, [String: String]) in
            let shelves = Shelves(c, locked: hidden, hidden: gone)
            var owner: [String: String] = [:]
            for (series, eps) in c.episodes { for e in eps where owner[e.id] == nil { owner[e.id] = series } }
            return (shelves, owner)
        }.value
        if current?.id == id { shelves = built.0; episodeOwner = built.1 }
    }

    private func loadGuide(_ s: Source) async {
        guard let a = s.guide ?? login(s)?.guide.absoluteString ?? catalogue.guide, let u = URL(string: a) else { return }
        triedGuide[s.id] = Date(); working = true
        defer { working = false }
        var got = try? await WebFetcher.download(u)
        if got == nil, s.guide == nil, !Task.isCancelled, let more = login(s)?.other(u) { got = try? await WebFetcher.download(more) }
        guard let f = got else { return }
        let now = Date(), scratch = FileManager.default.temporaryDirectory
        let read = await Task.detached(priority: .utility) { () -> Guide? in
            defer { try? FileManager.default.removeItem(at: f) }
            return try? Guide.read(file: f, from: now.addingTimeInterval(-2 * 3600), to: now.addingTimeInterval(48 * 3600), scratch: scratch)
        }.value
        guard let new = read, !Task.isCancelled, current?.id == s.id else { return }
        if !guide.isEmpty, new.typicalEnd <= guide.typicalEnd.addingTimeInterval(1800) { stuck[s.id] = Date() } else { stuck[s.id] = nil }
        guide = new
        let file = guideFile(s)
        await Task.detached { Disk.write(new, file) }.value
    }

    private var toAsk: [Entry] = [], asking = 0
    /// Two at a time, what is in sight now before what was passed.
    func ask(_ e: Entry) {
        guard mayAsk(e), let s = current, login(s) != nil, !reaches(listed(e)) else { return }
        toAsk.removeAll { $0.id == e.id }
        toAsk.append(e)
        askNext()
    }
    private func askNext() {
        guard asking < 2, let e = toAsk.popLast() else { return }
        guard mayAsk(e) else { return askNext() }
        let from = current?.id
        Task {
            let l = await askNow(e)
            if current?.id != from { toAsk = [] } else if let l = l, !l.isEmpty { asked[e.id] = l }
            askNext()
        }
    }
    func mayAsk(_ e: Entry) -> Bool { since(askedAt[e.id]) > 1800 }
    /// nil when the service didn't answer: then it may be tried again in five minutes.
    private func askNow(_ e: Entry) async -> [Programme]? {
        askedAt[e.id] = Date(); asking += 1
        let l = await alone(e)
        asking -= 1
        if l == nil { askedAt[e.id] = Task.isCancelled ? nil : Date().addingTimeInterval(300 - 1800) }
        return l
    }
    /// What the service says about one channel, of the time the guide shows. nil: nothing at all.
    private func alone(_ e: Entry) async -> [Programme]? {
        guard let s = current, let l = login(s) else { return [] }
        let now = Date()
        return try? await l.wholeGuide(e).filter { $0.end > now.addingTimeInterval(-2 * 3600) && $0.start < now.addingTimeInterval(48 * 3600) }
    }

    /// While somebody looks at the guide: goes through the channels nothing is known about and asks for them one at a time, the nearest to
    /// `near` first, and looks now and then whether the whole guide is old. In a list of everything only around what is in sight.
    func fill(_ all: [Entry], everything: Bool, near: @MainActor () -> Int) async {
        while !Task.isCancelled {
            if Playback.shared.player == nil {
                freshen()
                if !loading, !readingGuide, let s = current, login(s) != nil { await fillOnce(s, all, everything, near) }
            }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }
    private func fillOnce(_ s: Source, _ all: [Entry], _ everything: Bool, _ near: @MainActor () -> Int) async {
        let g = guide, known = Set(asked.keys), from = near()
        var left = await Task.detached { all.enumerated().filter { i, e in (!everything || abs(i - from) <= 150) && !known.contains(e.id) && g.list(e).isEmpty } }.value.filter { mayAsk($0.element) }
        // Together, every few seconds: each time the grid is drawn anew.
        var got: [String: [Programme]] = [:], told = Date(), silent = 0, n = 0
        func tell() { guard current?.id == s.id, !got.isEmpty else { return }; asked.merge(got) { $1 }; got = [:]; told = Date(); filled += 1 }
        while !left.isEmpty, n < 2000, silent < 5, !Task.isCancelled, current?.id == s.id, !loading, Playback.shared.player == nil {
            if asking > 1 { try? await Task.sleep(nanoseconds: 200_000_000); continue } // what is in sight goes first
            let at = near()
            guard let i = left.indices.min(by: { abs(left[$0].offset - at) < abs(left[$1].offset - at) }) else { break }
            let e = left.remove(at: i).element
            guard mayAsk(e) else { continue }
            n += 1
            if let l = await askNow(e) { silent = 0; if !l.isEmpty { got[e.id] = l } } else { silent += 1 }
            askNext()
            if Date().timeIntervalSince(told) > 3 { tell() }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        tell()
    }

    /// What is on this channel: from the guide, else asked for this channel alone.
    func programmes(_ e: Entry) async -> [Programme] {
        let have = listed(e)
        return reaches(have) ? have : Guide.longer(have, await alone(e) ?? [])
    }
    /// As much of it as is here.
    func listed(_ e: Entry) -> [Programme] { Guide.longer(guide.list(e), asked[e.id] ?? []) }
    /// Some services' guide file ends after a few hours, while they know more when asked for one channel.
    private func reaches(_ l: [Programme]) -> Bool { (l.last?.end ?? .distantPast) > Date().addingTimeInterval(10 * 3600) }

    /// In groups without a guide, sports mostly, a channel's name is the match that is on. While such a group is on the screen its names
    /// are asked for again every ten minutes. What plays goes on.
    func renew(_ group: String) async {
        guard !loading, group.hasPrefix("live:"), group != "live:other", !(guide.isEmpty && readingGuide), let s = current, let l = login(s), let list = shelves.byGroup[group] else { return }
        let key = s.id.uuidString + group, file = catalogueFile(s), age = Disk.age(file) ?? .infinity
        guard Date().timeIntervalSince(renewed[key] ?? .distantPast) > 600, age > 600 else { return }
        let g = guide
        guard await Task.detached(operation: { list.filter { !g.list($0).isEmpty }.count * 2 < list.count }).value else { return }
        renewed[key] = Date()
        guard let fresh = try? await l.channels(group), !fresh.isEmpty, current?.id == s.id, !loading,
              let i = catalogue.entries.firstIndex(where: { $0.group == group }), catalogue.entries.filter({ $0.group == group }) != fresh else { return }
        var new = catalogue
        new.entries = Array(new.entries[..<i]) + fresh + new.entries[i...].filter { $0.group != group }
        await show(new)
        var keep = new
        if case .login = s.place { keep.guide = nil } // holds the password
        let kept = keep, then = Date().addingTimeInterval(-age)
        await Task.detached { Disk.write(kept, file); try? FileManager.default.setAttributes([.modificationDate: then], ofItemAtPath: file.path) }.value // the rest is as old as it was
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
        var url: URL?, other: URL?
        if let l = login(s) { url = ep.map { l.address($0) } ?? l.address(e); other = l.other(url) }
        else if let a = ep?.address ?? e.address { url = e.kind == .live ? Playlist.liveAddress(a) : URL(string: a) }
        guard let u = url else { return nil }
        return Playable(url: u, title: e.title, subtitle: ep.map { "Season \($0.season), episode \($0.number): \($0.title)" } ?? "", source: s.id, entry: e, episode: ep, other: other)
    }

    /// `among`: the list a channel was chosen from, to go on to the next one in the player.
    func play(_ e: Entry, fromStart: Bool = false, among: [Entry] = []) {
        guard let s = current, let p = playable(e) else { return }
        if e.kind == .live { history.tunedIn(s.id, e); Playback.shared.channels = among }
        start(p, from: fromStart ? 0 : history.place(s.id, e.id))
    }
    /// For the player's own next, previous and last channel.
    func tuned(_ e: Entry) -> Playable? { if let s = current { history.tunedIn(s.id, e) }; return playable(e) }
    /// The channel before this one, to go back to.
    func before(_ e: Entry) -> Entry? { recentChannels.first { $0.id != e.id } }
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

    // MARK: profiles & sync

    /// Whether a profile can be picked/synced at all: Pro is on and this device is signed in to the account.
    var canSync: Bool { hasPro && account?.signedIn == true }

    /// Load the household's profiles. Drops a chosen profile that no longer exists (so the picker asks again).
    func loadProfiles() async {
        guard canSync, let a = account else { profiles = []; return }
        guard let list = try? await a.profiles() else { return }
        profiles = list
        if let p = profile, !list.contains(where: { $0.id == p }) { profile = nil }
    }
    func createProfile(_ name: String) async {
        guard let a = account, let list = try? await a.addProfile(name: name) else { return }
        profiles = list
        if profile == nil { profile = list.last?.id; await sync() }
    }
    func renameProfile(_ id: String, _ name: String) async { if let a = account, let list = try? await a.renameProfile(id, to: name) { profiles = list } }
    func removeProfile(_ id: String) async {
        guard let a = account, let list = try? await a.removeProfile(id) else { return }
        profiles = list
        if profile == id { profile = nil }
    }
    func choose(profile id: String) { profile = id; Task { await sync() } }

    /// Load profiles then sync: called on launch and when the app comes back to the front.
    func startSync() { Task { await loadProfiles(); await sync() } }
    /// A little after a change, sync in the background (debounced so a burst of changes is one round-trip).
    func syncSoon() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }
    /// Push this device's changes for every signed-in source and merge back what the profile holds. Watch data only.
    func sync() async {
        guard canSync, let a = account, let p = profile else { return }
        for s in sources {
            guard let fp = s.fingerprint else { continue }
            guard let reply = try? await a.sync(profile: p, source: fp, items: history.items(for: s.id)) else { continue }
            history.merge(reply.items, source: s.id) // the history setter saves and refreshes the UI
        }
    }

    // MARK: favourites, lock

    func isFavourite(_ e: Entry) -> Bool { current.map { history.isFavourite($0.id, e) } ?? false }
    func toggleFavourite(_ e: Entry) { if let s = current { history.toggleFavourite(s.id, e); syncSoon() } }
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
    /// Continue watching: what this device recorded locally, plus resume positions synced from another device that
    /// aren't represented yet (a movie, or an episode mapped back to its series), newest first.
    var watching: [History.Watched] {
        guard let s = current else { return [] }
        var out = history.watched.filter { $0.source == s.id && shelves.byID[$0.entry.id] != nil }
        var have = Set(out.map(\.entry.id))
        let p = s.id.uuidString + "/"
        for (key, secs) in history.places where key.hasPrefix(p) {
            let id = String(key.dropFirst(p.count))
            let when = Date(timeIntervalSince1970: (history.stamps?[key] ?? 0) / 1000)
            if let m = shelves.byID[id], m.kind == .movie, !have.contains(id) {
                out.append(.init(source: s.id, entry: m, seconds: secs, length: 0, when: when)); have.insert(id)
            } else if let sid = episodeOwner[id], !have.contains(sid), let series = shelves.byID[sid],
                      let ep = catalogue.episodes[sid]?.first(where: { $0.id == id }) {
                out.append(.init(source: s.id, entry: series, episode: ep, seconds: secs, length: ep.seconds ?? 0, when: when)); have.insert(sid)
            }
        }
        return out.sorted { $0.when > $1.when }
    }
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
    /// Without the locked ones, unless the code was typed in.
    var openGroups: [SofalarkCore.Group] { guard let s = current else { return [] }; return catalogue.groups.filter { unlocked || !history.isLocked(s.id, group: $0.id) } }
    func isHidden(_ g: SofalarkCore.Group) -> Bool { current.map { history.isHidden($0.id, g.id) } ?? false }
    /// Shows after `sortAgain`.
    func hide(_ l: [SofalarkCore.Group], _ on: Bool) { if let s = current { history.hide(s.id, l.map(\.id), on) } }
    func sortAgain() { Task { await reshelve() } }
    func isLocked(_ g: SofalarkCore.Group) -> Bool { current.map { history.isLocked($0.id, group: g.id) } ?? false }
    func toggleLock(_ g: SofalarkCore.Group) { if let s = current { history.toggleLock(s.id, g); Task { await reshelve() } } }
    var hasLocks: Bool { !history.locked.isEmpty }
    func setUnlocked(_ v: Bool) { unlocked = v; Task { await reshelve() } }
}
