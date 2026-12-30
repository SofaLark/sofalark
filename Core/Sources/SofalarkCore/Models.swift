import Foundation

public enum Kind: String, Codable, CaseIterable, Sendable { case live, movie, series }

/// A place the viewer's own videos and channels come from. The password is not in here: the app keeps it in the Keychain.
public struct Source: Codable, Identifiable, Hashable, Sendable {
    public enum Place: Codable, Hashable, Sendable {
        /// A playlist on the web (M3U).
        case playlist(address: String)
        /// A playlist file the viewer picked; the app keeps its own copy under this name.
        case file(name: String)
        /// A service that is signed in to (Xtream Codes compatible).
        case login(server: String, user: String)
        /// The free films that come with the app.
        case demo
    }
    public var id: UUID
    public var name: String
    public var place: Place
    /// Address of a TV guide (XMLTV) the viewer added by hand.
    public var guide: String?
    /// Services only: a second address with the same account, for when the first one doesn't answer.
    public var backup: String?

    public init(id: UUID = UUID(), name: String, place: Place, guide: String? = nil, backup: String? = nil) {
        self.id = id; self.name = name; self.place = place; self.guide = guide; self.backup = backup
    }
}

public struct Group: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: Kind
    public init(id: String, name: String, kind: Kind) { self.id = id; self.name = name; self.kind = kind }
}

/// A channel, a movie or a series.
public struct Entry: Codable, Identifiable, Hashable, Sendable {
    /// Unique within its source and the same after a refresh.
    public var id: String
    public var kind: Kind
    public var title: String
    public var group: String
    public var art: String?
    public var number: Int?
    public var guideID: String?
    /// File ending of a movie ("mkv").
    public var ending: String?
    public var year: String?
    public var rating: Double?
    /// When it was added, seconds since 1970.
    public var added: Double?
    /// Playlists only: services get their addresses from `Login.address`.
    public var address: String?
    public var agent: String?
    /// The number of the title at themoviedb.org, when the source sends it.
    public var tmdb: Int?
    /// Who plays in it, when the source's list says so ("Jane Doe, John Roe").
    public var cast: String?

    public init(id: String, kind: Kind, title: String, group: String, art: String? = nil, number: Int? = nil, guideID: String? = nil,
                ending: String? = nil, year: String? = nil, rating: Double? = nil, added: Double? = nil, address: String? = nil, agent: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.group = group; self.art = art; self.number = number
        self.guideID = guideID; self.ending = ending; self.year = year; self.rating = rating; self.added = added
        self.address = address; self.agent = agent
    }
}

public struct Episode: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var season: Int
    public var number: Int
    public var title: String
    public var ending: String?
    public var plot: String?
    public var art: String?
    public var seconds: Double?
    public var address: String?

    public init(id: String, season: Int, number: Int, title: String, ending: String? = nil, plot: String? = nil,
                art: String? = nil, seconds: Double? = nil, address: String? = nil) {
        self.id = id; self.season = season; self.number = number; self.title = title; self.ending = ending
        self.plot = plot; self.art = art; self.seconds = seconds; self.address = address
    }
}

/// What a movie's or series' own page shows.
public struct Details: Hashable, Sendable {
    public var plot: String?
    public var cast: String?
    public var director: String?
    public var genre: String?
    public var year: String?
    public var seconds: Double?
    public var backdrop: String?
    public var rating: Double?
    public var episodes: [Episode] = []
    public init() {}

    public var seasons: [Int] { Array(Set(episodes.map(\.season))).sorted() }
    public func episodes(season: Int) -> [Episode] { episodes.filter { $0.season == season }.sorted { $0.number < $1.number } }
    public func after(_ e: Episode) -> [Episode] {
        let all = episodes.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
        guard let i = all.firstIndex(where: { $0.id == e.id }) else { return [] }
        return Array(all[(i + 1)...])
    }
}

/// Everything one source offers.
public struct Catalogue: Codable, Sendable {
    public var groups: [Group] = []
    public var entries: [Entry] = []
    /// Playlists only: the episodes found, by series id. Services are asked when a series is opened.
    public var episodes: [String: [Episode]] = [:]
    /// Address of the TV guide the playlist names.
    public var guide: String?
    public init() {}

    public func groups(_ kind: Kind) -> [Group] { groups.filter { $0.kind == kind } }
    public func entries(_ kind: Kind) -> [Entry] { entries.filter { $0.kind == kind } }
    public var isEmpty: Bool { entries.isEmpty }
}

public struct Programme: Codable, Hashable, Sendable {
    public var title: String
    public var text: String?
    public var start: Date
    public var end: Date
    public init(title: String, text: String? = nil, start: Date, end: Date) { self.title = title; self.text = text; self.start = start; self.end = end }
    public func progress(at now: Date) -> Double {
        let all = end.timeIntervalSince(start)
        return all > 0 ? min(1, max(0, now.timeIntervalSince(start) / all)) : 0
    }
}

/// Something went wrong, in words for the viewer.
public enum SourceError: Error, Equatable {
    case badAddress, wrongLogin, notActive(String), expired(Date), notAPlaylist, notAService, server(Int), empty, offline(String)

    public var message: String {
        switch self {
        case .badAddress: return "This address isn't complete. It should start with http:// or https://."
        case .wrongLogin: return "The server didn't accept this username and password. Check both, including capital letters."
        case .notActive(let s): return "The server says this account is “\(s)”. Ask whoever runs it."
        case .expired(let d):
            let f = DateFormatter(); f.dateStyle = .long
            return "This account ran out on \(f.string(from: d)). Ask whoever runs it to renew it."
        case .notAPlaylist: return "There is no playlist at this address. It should be an M3U file."
        case .notAService: return "This server answered, but not the way a media service does. Check the server address."
        case .server(let c): return "The server answered with error \(c). Try again later or check the address."
        case .empty: return "This playlist has nothing in it."
        case .offline(let why): return "The server couldn't be reached (\(why)). Check the address and your connection."
        }
    }
}
