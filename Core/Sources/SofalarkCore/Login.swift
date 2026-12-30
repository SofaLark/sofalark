import Foundation

/// Loads an address. The app does it over the network, the tests hand out made-up answers.
public protocol Fetcher: Sendable {
    func data(_ url: URL) async throws -> Data
}

/// A media service with a username and password (Xtream Codes compatible servers). When `server` doesn't answer, `backup` is asked
/// the same, and `turned` is told if that worked.
public struct Login: Sendable {
    public let server: String
    public let user: String
    public let password: String
    let fetcher: Fetcher
    public let backup: String?
    let turned: @Sendable (String) -> Void

    public struct Account: Equatable, Sendable {
        public var ends: Date?
        public var streams: Int?
        public var trial = false
    }

    public init?(server: String, user: String, password: String, fetcher: Fetcher, backup: String? = nil, turned: @escaping @Sendable (String) -> Void = { _ in }) {
        guard let base = Self.base(server) else { return nil }
        self.server = base
        self.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fetcher = fetcher
        self.backup = backup.flatMap(Self.base)
        self.turned = turned
    }

    /// What people type or paste ("example.com:8080/", "http://example.com/get.php?username=…") as the server's plain address.
    public static func base(_ typed: String) -> String? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host, host.contains(".") || host == "localhost" || host.contains(":") else { return nil }
        c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        var path = c.path
        for end in ["/player_api.php", "/get.php", "/xmltv.php", "/panel_api.php"] where path.hasSuffix(end) { path = String(path.dropLast(end.count)) }
        while path.hasSuffix("/") { path.removeLast() }
        c.path = path
        return c.string
    }

    /// A playlist address of such a service holds the login: ("http://…/get.php?username=a&password=b").
    public static func inPlaylist(_ address: String) -> (server: String, user: String, password: String)? {
        guard let c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), c.path.hasSuffix("/get.php"),
              let u = c.queryItems?.first(where: { $0.name == "username" })?.value, !u.isEmpty,
              let p = c.queryItems?.first(where: { $0.name == "password" })?.value, let s = base(address) else { return nil }
        return (s, u, p)
    }

    // MARK: addresses

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? s }

    func api(_ action: String?, _ extra: [(String, String)] = []) -> URL {
        var q = "username=\(escaped(user))&password=\(escaped(password))"
        if let a = action { q += "&action=\(a)" }
        for (k, v) in extra { q += "&\(k)=\(escaped(v))" }
        return URL(string: "\(server)/player_api.php?\(q)")!
    }

    public var guide: URL { URL(string: "\(server)/xmltv.php?username=\(escaped(user))&password=\(escaped(password))")! }

    /// Where a channel or movie plays from. (iPhones take live channels as HLS only, which these servers offer under .m3u8.)
    public func address(_ e: Entry) -> URL? {
        let id = String(e.id.dropFirst(2))
        switch e.kind {
        case .live: return stream("live", id, "m3u8")
        case .movie: return stream("movie", id, e.ending ?? "mp4")
        case .series: return nil
        }
    }
    public func address(_ e: Episode) -> URL? { stream("series", e.id, e.ending ?? "mp4") }
    private func stream(_ kind: String, _ id: String, _ ending: String) -> URL? {
        URL(string: "\(server)/\(kind)/\(escaped(user))/\(escaped(password))/\(escaped(id)).\(escaped(ending))")
    }

    /// The same at the backup server.
    public func other(_ u: URL?) -> URL? {
        guard let b = backup, let a = u?.absoluteString, a.hasPrefix(server) else { return nil }
        return URL(string: b + a.dropFirst(server.count))
    }

    // MARK: questions

    public func check(now: Date = Date()) async throws -> Account {
        func ask(_ u: URL) async throws -> [String: Any] {
            guard let o = try await json(u) as? [String: Any], let i = o["user_info"] as? [String: Any] else { throw SourceError.notAService }
            return i
        }
        let info: [String: Any]
        do { info = try await ask(api(nil)) } catch SourceError.notAService { // "We'll be back soon"
            guard let u = other(api(nil)), let i = try? await ask(u) else { throw SourceError.notAService }
            info = i; turned(backup!)
        }
        guard Json.int(info["auth"]) != 0 else { throw SourceError.wrongLogin }
        let ends = Json.double(info["exp_date"]).map { Date(timeIntervalSince1970: $0) }
        if let e = ends, e < now { throw SourceError.expired(e) }
        if let s = Json.string(info["status"]), !["active", "trial"].contains(s.lowercased()) { throw SourceError.notActive(s) }
        return Account(ends: ends, streams: Json.int(info["max_connections"]), trial: Json.int(info["is_trial"]) == 1)
    }

    /// One part of the service at a time, so channels can show before thousands of movies have arrived.
    public func load(_ kind: Kind) async throws -> (groups: [Group], entries: [Entry]) {
        let names: (String, String)
        switch kind {
        case .live: names = ("get_live_categories", "get_live_streams")
        case .movie: names = ("get_vod_categories", "get_vod_streams")
        case .series: names = ("get_series_categories", "get_series")
        }
        async let g = json(api(names.0))
        async let e = json(api(names.1))
        let groups = Json.list(try await g).compactMap { o -> Group? in
            guard let id = Json.string(o["category_id"]), let n = Json.string(o["category_name"]) else { return nil }
            return Group(id: "\(kind.rawValue):\(id)", name: Playlist.clean(n), kind: kind)
        }
        let known = Set(groups.map(\.id))
        var seen = Set<String>()
        var stray = false
        var entries = Json.list(try await e).compactMap { o -> Entry? in
            guard let r = entry(o, kind), seen.insert(r.id).inserted else { return nil }
            if known.contains(r.group) { return r }
            stray = true
            var x = r; x.group = "\(kind.rawValue):other"; return x
        }
        if kind == .live { entries.sort { ($0.number ?? .max) < ($1.number ?? .max) } }
        return (stray ? groups + [Group(id: "\(kind.rawValue):other", name: "Other", kind: kind)] : groups, entries)
    }

    /// The channels of one group as they are called now. In sports groups the name is the match that is on.
    public func channels(_ group: String) async throws -> [Entry] {
        var seen = Set<String>()
        return Json.list(try await json(api("get_live_streams", [("category_id", String(group.drop { $0 != ":" }.dropFirst()))]))).compactMap { o -> Entry? in
            guard var e = entry(o, .live), seen.insert(e.id).inserted else { return nil }
            e.group = group; return e
        }.sorted { ($0.number ?? .max) < ($1.number ?? .max) }
    }

    private func entry(_ o: [String: Any], _ kind: Kind) -> Entry? {
        guard let id = Json.string(o[kind == .series ? "series_id" : "stream_id"]), let name = Json.string(o["name"]) ?? Json.string(o["title"]) else { return nil }
        let letter = kind == .live ? "l:" : kind == .movie ? "m:" : "s:"
        let group = Json.string(o["category_id"]) ?? (o["category_ids"] as? [Any])?.first.flatMap { Json.string($0) } ?? ""
        var e = Entry(id: letter + id, kind: kind, title: Playlist.clean(name), group: "\(kind.rawValue):\(group)")
        e.art = Json.web(o[kind == .series ? "cover" : "stream_icon"])
        if kind == .live {
            e.number = Json.int(o["num"])
            e.guideID = Json.string(o["epg_channel_id"])
        } else {
            e.ending = kind == .movie ? Json.string(o["container_extension"])?.lowercased() : nil
            e.rating = Json.double(o["rating"]).flatMap { $0 > 0 ? $0 : nil }
            e.added = Json.double(o[kind == .movie ? "added" : "last_modified"])
            e.tmdb = (Json.int(o["tmdb"]) ?? Json.int(o["tmdb_id"])).flatMap { $0 > 0 ? $0 : nil }
            e.cast = (Json.string(o["cast"]) ?? Json.string(o["actors"])).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)) }.flatMap { $0.isEmpty ? nil : $0 }
            let y = Playlist.year(e.title)
            e.title = y.title
            e.year = Json.string(o["year"]) ?? y.year ?? Json.string(o["releaseDate"]).map { String($0.prefix(4)) }
        }
        return e
    }

    public func details(_ e: Entry) async throws -> Details {
        let id = String(e.id.dropFirst(2))
        let o = try await json(e.kind == .series ? api("get_series_info", [("series_id", id)]) : api("get_vod_info", [("vod_id", id)])) as? [String: Any] ?? [:]
        let info = o["info"] as? [String: Any] ?? [:]
        var d = Details()
        d.plot = Json.string(info["plot"]) ?? Json.string(info["description"])
        d.cast = Json.string(info["cast"]) ?? Json.string(info["actors"])
        d.director = Json.string(info["director"])
        d.genre = Json.string(info["genre"])
        d.year = (Json.string(info["releasedate"]) ?? Json.string(info["releaseDate"]) ?? Json.string(info["release_date"])).map { String($0.prefix(4)) }
        d.seconds = Json.double(info["duration_secs"]).flatMap { $0 > 0 ? $0 : nil }
        d.rating = Json.double(info["rating"]).flatMap { $0 > 0 ? $0 : nil }
        d.backdrop = (info["backdrop_path"] as? [Any])?.compactMap { Json.web($0) }.first ?? Json.web(info["backdrop_path"]) ?? Json.web(info["movie_image"])
        guard e.kind == .series else { return d }
        // {"1": [...], "2": [...]} or [[...], [...]]
        var lists: [(Int?, [Any])] = []
        if let byKey = o["episodes"] as? [String: Any] { for (k, v) in byKey { lists.append((Int(k), v as? [Any] ?? [])) } }
        else if let plain = o["episodes"] as? [Any] { for v in plain { lists.append((nil, v as? [Any] ?? [v])) } }
        for (key, list) in lists {
            for case let x as [String: Any] in list {
                guard let id = Json.string(x["id"]) else { continue }
                let more = x["info"] as? [String: Any] ?? [:]
                let n = Json.int(x["episode_num"]) ?? 0
                let raw = Playlist.clean(Json.string(x["title"]) ?? "")
                let title = Playlist.episode(raw)?.rest ?? (raw.isEmpty ? "Episode \(n)" : raw)
                d.episodes.append(Episode(id: id, season: Json.int(x["season"]) ?? key ?? 1, number: n, title: title,
                                          ending: Json.string(x["container_extension"])?.lowercased(), plot: Json.string(more["plot"]),
                                          art: Json.web(more["movie_image"]), seconds: Json.double(more["duration_secs"]).flatMap { $0 > 0 ? $0 : nil }))
            }
        }
        d.episodes.sort { ($0.season, $0.number) < ($1.season, $1.number) }
        return d
    }

    /// The next few programmes of one channel, when the whole guide is not there (yet).
    public func shortGuide(_ e: Entry, count: Int = 6) async throws -> [Programme] {
        try await programmes(api("get_short_epg", [("stream_id", String(e.id.dropFirst(2))), ("limit", String(count))]))
    }
    /// Everything the service knows of one channel. Some only answer the short question.
    public func wholeGuide(_ e: Entry) async throws -> [Programme] {
        let l = (try? await programmes(api("get_simple_data_table", [("stream_id", String(e.id.dropFirst(2)))]))) ?? []
        return l.isEmpty ? try await shortGuide(e, count: 20) : l
    }
    private func programmes(_ u: URL) async throws -> [Programme] {
        let o = try await json(u) as? [String: Any]
        return Json.list(o?["epg_listings"]).compactMap { x in
            guard let a = Json.double(x["start_timestamp"]), let b = Json.double(x["stop_timestamp"]), b > a, let t = Json.base64(x["title"]) else { return nil }
            return Programme(title: t, text: Json.base64(x["description"]), start: Date(timeIntervalSince1970: a), end: Date(timeIntervalSince1970: b))
        }.sorted { $0.start < $1.start }
    }

    private func json(_ url: URL) async throws -> Any {
        let d: Data
        do { d = try await fetcher.data(url) } catch {
            // Not for a wrong password: the other server has the same accounts.
            switch error as? SourceError { case .offline, .server: break; default: throw error }
            guard let u = other(url), let more = try? await fetcher.data(u) else { throw error }
            d = more; turned(backup!)
        }
        guard let o = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { throw SourceError.notAService }
        return o
    }
}

/// These servers send numbers as text, text as numbers, and "" or null for nothing.
enum Json {
    static func string(_ v: Any?) -> String? {
        if let s = v as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty || t == "null" ? nil : t }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    static func double(_ v: Any?) -> Double? { string(v).flatMap { Double($0) }.flatMap { $0.isFinite ? $0 : nil } }
    static func int(_ v: Any?) -> Int? {
        if let b = v as? Bool, !(v is String) { if let n = v as? NSNumber, n.intValue > 1 { return n.intValue }; return b ? 1 : 0 }
        return double(v).flatMap { abs($0) < 1e15 ? Int($0) : nil }
    }
    static func web(_ v: Any?) -> String? { string(v).flatMap { $0.hasPrefix("http://") || $0.hasPrefix("https://") ? $0 : nil } }
    static func list(_ v: Any?) -> [[String: Any]] {
        if let l = v as? [Any] { return l.compactMap { $0 as? [String: Any] } }
        if let d = v as? [String: Any] { return d.keys.sorted().compactMap { d[$0] as? [String: Any] } }
        return []
    }
    static func base64(_ v: Any?) -> String? {
        guard let s = string(v) else { return nil }
        guard let d = Data(base64Encoded: s), let t = String(data: d, encoding: .utf8) else { return s }
        let c = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }
}
