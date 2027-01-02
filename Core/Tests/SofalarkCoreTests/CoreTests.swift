import MkvHLS
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SofalarkCore

final class Answers: Fetcher, @unchecked Sendable {
    var made: [String: String]
    var asked: [String] = []
    init(_ m: [String: String]) { made = m }
    private let lock = NSLock() // two parts of a source are asked for at the same time
    private func note(_ s: String) { lock.lock(); asked.append(s); lock.unlock() }
    func data(_ url: URL) async throws -> Data {
        note(url.absoluteString)
        let action = URLComponents(string: url.absoluteString)?.queryItems?.first { $0.name == "action" }?.value ?? ""
        guard let a = made[action] else { throw SourceError.server(404) }
        return Data(a.utf8)
    }
}

final class PlaylistTests: XCTestCase {
    let text = """
    \u{FEFF}#EXTM3U url-tvg="https://guide.example/g.xml.gz,https://other.example/x.xml" x=1\r
    #EXTINF:-1 tvg-id="one.uk" tvg-name="One" tvg-logo="https://a.example/1.png" tvg-chno="12" group-title="News, UK",One, the "first" HD\r
    #EXTVLCOPT:http-user-agent=Test/1\r
    https://a.example/live/one.m3u8?token=a,b\r
    #EXTINF:-1 group-title="News, UK",One, the "first" HD
    https://a.example/live/two.m3u8
    #EXTINF:5400 tvg-logo="none" group-title="Films",Night Train (1959)
    https://a.example/movie/9.mkv
    #EXTINF:-1 group-title="Shows",The Long Road S01E02 - Rain
    https://a.example/series/2.mp4
    #EXTINF:-1 group-title="Shows",The Long Road S01 E01
    https://a.example/series/1.mp4
    #EXTINF:-1,Bare
    #EXTGRP:Extra
    http://b.example:8080/u/p/77
    # a remark
    not an address
    """
    func testEverything() throws {
        let c = try Playlist.read(Data(text.utf8))
        XCTAssertEqual(c.guide, "https://guide.example/g.xml.gz")
        let live = c.entries(.live)
        XCTAssertEqual(live.map(\.title), ["One, the \"first\" HD", "One, the \"first\" HD", "Bare"])
        XCTAssertEqual(Set(live.map(\.id)).count, 3)
        XCTAssertEqual(live[0].guideID, "one.uk"); XCTAssertEqual(live[0].number, 12); XCTAssertEqual(live[0].agent, "Test/1")
        XCTAssertNil(live[1].agent)
        XCTAssertEqual(live[0].address, "https://a.example/live/one.m3u8?token=a,b")
        XCTAssertEqual(c.groups(.live).map(\.name), ["News, UK", "Extra"])
        let film = c.entries(.movie)
        XCTAssertEqual(film.map(\.title), ["Night Train"]); XCTAssertEqual(film[0].year, "1959"); XCTAssertEqual(film[0].ending, "mkv"); XCTAssertNil(film[0].art)
        let show = c.entries(.series)
        XCTAssertEqual(show.map(\.title), ["The Long Road"])
        XCTAssertEqual(c.episodes[show[0].id]?.map(\.title), ["Rain", "Episode 1"])
    }
    func testNotPlaylists() {
        XCTAssertThrowsError(try Playlist.read(Data("<html>no</html>".utf8))) { XCTAssertEqual($0 as? SourceError, .notAPlaylist) }
        XCTAssertThrowsError(try Playlist.read(Data("#EXTM3U\n".utf8))) { XCTAssertEqual($0 as? SourceError, .empty) }
        XCTAssertThrowsError(try Playlist.read(Data("#EXTM3U\n#EXT-X-TARGETDURATION:6\nhttps://a.example/1.ts".utf8))) { XCTAssertEqual($0 as? SourceError, .notAPlaylist) }
        XCTAssertThrowsError(try Playlist.read(Data())) { XCTAssertEqual($0 as? SourceError, .notAPlaylist) }
    }
    func testLiveAddress() {
        let f = { Playlist.liveAddress($0)?.absoluteString }
        XCTAssertEqual(f("http://a.example/live/u/p/7.ts"), "http://a.example/live/u/p/7.m3u8")
        XCTAssertEqual(f("http://a.example:80/u/p/7"), "http://a.example:80/live/u/p/7.m3u8")
        XCTAssertEqual(f("http://a.example/live/u/p/7?x=1"), "http://a.example/live/u/p/7.m3u8?x=1")
        XCTAssertEqual(f("https://a.example/news/index.m3u8?t=1"), "https://a.example/news/index.m3u8?t=1")
    }
    func testBig() throws {
        var bytes = Data("#EXTM3U\n".utf8)
        for i in 0..<60_000 { bytes.append(contentsOf: "#EXTINF:-1 tvg-id=\"c\(i)\" tvg-logo=\"https://a.example/\(i).png\" group-title=\"G\(i % 300)\",Title number \(i)\nhttps://a.example/movie/\(i).mp4\n".utf8) }
        let d = bytes, t = Date()
        XCTAssertEqual(try Playlist.read(d).entries.count, 60_000)
        print("60,000 titles in \(Date().timeIntervalSince(t)) s")
    }
}

final class LoginTests: XCTestCase {
    func testBase() {
        XCTAssertEqual(Login.base(" example.com:8080/ "), "http://example.com:8080")
        XCTAssertEqual(Login.base("https://example.com/tv/get.php?username=a&password=b"), "https://example.com/tv")
        XCTAssertNil(Login.base("")); XCTAssertNil(Login.base("hello")); XCTAssertNil(Login.base("ftp://example.com"))
        let p = Login.inPlaylist("http://example.com:80/get.php?username=a%20b&password=c&type=m3u_plus")
        XCTAssertEqual(p?.server, "http://example.com:80"); XCTAssertEqual(p?.user, "a b"); XCTAssertEqual(p?.password, "c")
        XCTAssertNil(Login.inPlaylist("http://example.com/list.m3u"))
    }
    func make(_ m: [String: String]) -> Login { Login(server: "http://example.com", user: "a/b", password: "c&d?", fetcher: Answers(m))! }
    func fails(_ body: String, _ want: SourceError) async {
        do { _ = try await make(["": body]).check(now: Date(timeIntervalSince1970: 1000)); XCTFail("no error") } catch { XCTAssertEqual(error as? SourceError, want) }
    }
    func testCheck() async throws {
        let ok = try await make(["": #"{"user_info":{"auth":1,"status":"Active","exp_date":"2000","max_connections":"2","is_trial":"0"}}"#]).check(now: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(ok, .init(ends: Date(timeIntervalSince1970: 2000), streams: 2, trial: false))
        let forever = try await make(["": #"{"user_info":{"auth":"1","status":"Active","exp_date":null}}"#]).check()
        XCTAssertNil(forever.ends)
        await fails(#"{"user_info":{"auth":0}}"#, .wrongLogin)
        await fails(#"{"user_info":{"auth":1,"status":"Banned"}}"#, .notActive("Banned"))
        await fails(#"{"user_info":{"auth":1,"status":"Expired","exp_date":"999"}}"#, .expired(Date(timeIntervalSince1970: 999)))
        await fails("<html>", .notAService)
        await fails("[]", .notAService)
    }
    func testLoad() async throws {
        let l = make([
            "get_live_categories": #"[{"category_id":"1","category_name":" News  UK "},{"category_id":2,"category_name":"Sport"}]"#,
            "get_live_streams": #"[{"num":2,"name":"Two","stream_id":22,"stream_icon":"","epg_channel_id":null,"category_id":"1"},{"num":1,"name":"One","stream_id":"21","stream_icon":"https://a.example/1.png","epg_channel_id":"one.uk","category_id":2},{"num":3,"name":"Lost","stream_id":23,"category_id":"99"},{"num":3,"name":"Again","stream_id":23,"category_id":"1"},{"name":"No number"}]"#,
            "get_vod_categories": "[]",
            "get_vod_streams": #"{"0":{"name":"Night Train (1959)","stream_id":5,"container_extension":"MKV","rating":"7.2","added":"1700000000","category_ids":[4]}}"#,
        ])
        let live = try await l.load(.live)
        XCTAssertEqual(live.groups.map(\.name), ["News UK", "Sport", "Other"])
        XCTAssertEqual(live.entries.map(\.title), ["One", "Two", "Lost"])
        XCTAssertEqual(live.entries[0].group, "live:2"); XCTAssertEqual(live.entries[2].group, "live:other")
        XCTAssertEqual(l.address(live.entries[0])?.absoluteString, "http://example.com/live/a%2Fb/c%26d%3F/21.m3u8")
        let film = try await l.load(.movie)
        XCTAssertEqual(film.entries[0].title, "Night Train"); XCTAssertEqual(film.entries[0].year, "1959"); XCTAssertEqual(film.entries[0].rating, 7.2)
        XCTAssertEqual(l.address(film.entries[0])?.absoluteString, "http://example.com/movie/a%2Fb/c%26d%3F/5.mkv")
    }
    func testDetails() async throws {
        let l = make(["get_series_info": #"{"info":{"plot":"A road.","backdrop_path":["https://a.example/b.jpg"]},"episodes":{"2":[{"id":"31","episode_num":1,"title":"Road - S02E01 - Snow","container_extension":"mp4","season":2}],"1":[{"id":12,"episode_num":"2","title":"","container_extension":"mkv","info":[]},{"id":"11","episode_num":1,"title":"Road - S01E01","container_extension":"mkv","info":{"duration_secs":3000}}]}}"#,
                      "get_vod_info": #"{"info":[],"movie_data":[]}"#,
                      "get_short_epg": #"{"epg_listings":[{"title":"TmV3cw==","description":"","start_timestamp":"100","stop_timestamp":"200"}]}"#])
        let d = try await l.details(Entry(id: "s:7", kind: .series, title: "Road", group: ""))
        XCTAssertEqual(d.seasons, [1, 2]); XCTAssertEqual(d.episodes.map(\.id), ["11", "12", "31"])
        XCTAssertEqual(d.episodes.map(\.title), ["Episode 1", "Episode 2", "Snow"]); XCTAssertEqual(d.backdrop, "https://a.example/b.jpg")
        XCTAssertEqual(d.after(d.episodes[1]).map(\.id), ["31"])
        XCTAssertEqual(l.address(d.episodes[0])?.absoluteString, "http://example.com/series/a%2Fb/c%26d%3F/11.mkv")
        let m = try await l.details(Entry(id: "m:7", kind: .movie, title: "x", group: ""))
        XCTAssertNil(m.plot)
        let g = try await l.shortGuide(Entry(id: "l:7", kind: .live, title: "x", group: ""))
        XCTAssertEqual(g.map(\.title), ["News"])
    }
}

final class GuideTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?><tv><channel id="One.uk"><display-name>UK: One HD</display-name></channel>
    <programme start="20261222120000 +0000" stop="20261222130000 +0000" channel="One.uk"><title lang="en">Lunch &amp; news</title><desc>Two
    lines</desc></programme>
    <programme start="20261222080000 -0400" stop="20261222070000 -0400" channel="One.uk"><title>Backwards</title></programme>
    <programme start="20261222090000 -0400" stop="20261222100000 -0400" channel="One.uk"><title>Later</title></programme>
    <programme start="20251222090000" stop="20251222100000" channel="One.uk"><title>Last year</title></programme></tv>
    """
    func read(_ f: URL) throws -> Guide { try Guide.read(file: f, from: Guide.date("20261222000000")!, to: Guide.date("20261224000000")!, scratch: dir) }

    func testReadPlainAndPacked() throws {
        let f = dir.appendingPathComponent("g-\(UUID()).xml")
        try Data(xml.utf8).write(to: f)
        let e = Entry(id: "l:1", kind: .live, title: "One FHD", group: "")
        let now = Guide.date("20261222123000 +0000")!
        let g = try read(f)
        XCTAssertEqual(g.list(e).map(\.title), ["Lunch & news", "Later"]) // found by its name
        XCTAssertEqual(g.now(e, at: now)?.title, "Lunch & news"); XCTAssertEqual(g.now(e, at: now)?.progress(at: now), 0.5)
        XCTAssertEqual(g.next(e, at: now)?.title, "Later")
        var by = e; by.title = "?"; by.guideID = "ONE.UK"
        XCTAssertEqual(g.list(by).count, 2)
        XCTAssertNil(g.now(by, at: Guide.date("20261222150000")!))
        #if os(Linux)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip"); p.arguments = ["-k", f.path]; try p.run(); p.waitUntilExit()
        XCTAssertEqual(try read(URL(fileURLWithPath: f.path + ".gz")).list(e).count, 2)
        #endif
        let bad = dir.appendingPathComponent("b-\(UUID()).xml"); try Data("hello".utf8).write(to: bad)
        XCTAssertThrowsError(try read(bad))
        let cut = dir.appendingPathComponent("c-\(UUID()).xml"); try Data(xml.utf8.prefix(700)).write(to: cut)
        XCTAssertGreaterThan(try read(cut).list(e).count, 0)
    }
    func testWhenTheGuideIsOld() {
        let now = Date(timeIntervalSince1970: 1_000_000), h = 3600.0, long = now + 40 * h, short = now + 2 * h
        func g(_ ends: [Date]) -> Guide { var x = Guide(); for (i, e) in ends.enumerated() { x.programmes["c\(i)"] = [Programme(title: "x", text: nil, start: now, end: e)] }; return x }
        XCTAssertEqual(g([long, long, now + h]).typicalEnd, long); XCTAssertEqual(g([short, short, long]).typicalEnd, short); XCTAssertEqual(Guide().typicalEnd, .distantPast)
        XCTAssertFalse(Guide.isOld(age: h, end: long, now: now, dear: false)); XCTAssertTrue(Guide.isOld(age: 2 * h + 1, end: long, now: now, dear: false))
        XCTAssertFalse(Guide.isOld(age: 11 * h, end: long, now: now, dear: true)); XCTAssertTrue(Guide.isOld(age: 13 * h, end: long, now: now, dear: true))
        XCTAssertFalse(Guide.isOld(age: 1000, end: short, now: now, dear: false)); XCTAssertTrue(Guide.isOld(age: 1801, end: short, now: now, dear: false))
        XCTAssertFalse(Guide.isOld(age: 1801, end: short, now: now, dear: false, stuck: h)); XCTAssertFalse(Guide.isOld(age: 1801, end: short, now: now, dear: true))
    }
    func testDates() {
        XCTAssertEqual(Guide.date("19700101000000")?.timeIntervalSince1970, 0)
        XCTAssertEqual(Guide.date("20240229235959 +0130")?.timeIntervalSince1970, 1709245799)
        XCTAssertEqual(Guide.date("202612221830 -0400"), Guide.date("20261222223000 +0000"))
        XCTAssertNil(Guide.date("yesterday")); XCTAssertNil(Guide.date(""))
    }
}

final class BackupTests: XCTestCase {
    /// Answers for a server by the beginning of the address; nil: it is down.
    private struct Two: Fetcher {
        let a: String?, b: String?
        func data(_ url: URL) async throws -> Data {
            guard let s = url.host == "a.example" ? a : b else { throw SourceError.offline("x") }
            return Data((url.query!.contains("get_") ? "[]" : s).utf8)
        }
    }
    private final class Note: @unchecked Sendable { var said = "" }
    private let fine = #"{"user_info":{"auth":1}}"#
    private func login(_ f: Fetcher, _ n: Note, backup: String? = "http://b.example:80/") -> Login { Login(server: "http://a.example", user: "u", password: "p", fetcher: f, backup: backup) { n.said = $0 }! }

    func testBackup() async throws {
        let n = Note()
        _ = try await login(Two(a: nil, b: fine), n).check(); XCTAssertEqual(n.said, "http://b.example:80")
        n.said = ""; _ = try await login(Two(a: fine, b: fine), n).load(.live); XCTAssertEqual(n.said, "")
        _ = try await login(Two(a: "<html>", b: fine), n).check(); XCTAssertEqual(n.said, "http://b.example:80") // a page that says "back soon"
        n.said = ""
        do { _ = try await login(Two(a: #"{"user_info":{"auth":0}}"#, b: fine), n).check(); XCTFail("a wrong password") } catch { XCTAssertEqual(error as? SourceError, .wrongLogin); XCTAssertEqual(n.said, "") }
        do { _ = try await login(Two(a: nil, b: fine), n, backup: nil).check(); XCTFail("down") } catch { XCTAssertEqual(error as? SourceError, .offline("x")) }
        let l = login(Two(a: nil, b: nil), n)
        XCTAssertEqual(l.other(l.address(Episode(id: "9", season: 1, number: 1, title: "x", ending: "mkv")))?.absoluteString, "http://b.example:80/series/u/p/9.mkv")
    }
    func testOneGroupAndWholeGuide() async throws {
        let l = make(["get_live_streams": #"[{"num":2,"name":"NHL: Halifax - Boston","stream_id":22,"category_id":"1"},{"num":1,"name":"One","stream_id":"21"}]"#,
                      "get_simple_data_table": #"{"epg_listings":[{"title":"TmV3cw==","description":"","start_timestamp":"100","stop_timestamp":"200"},{"title":"TmV3cw==","start_timestamp":"50","stop_timestamp":"100"}]}"#])
        let c = try await l.channels("live:2"), x = Entry(id: "l:7", kind: .live, title: "x", group: "")
        XCTAssertEqual(c.map(\.title), ["One", "NHL: Halifax - Boston"]); XCTAssertTrue(c.allSatisfy { $0.group == "live:2" })
        let g = try await l.wholeGuide(x); XCTAssertEqual(g.map { $0.start.timeIntervalSince1970 }, [50, 100])
        let short = try await make(["get_short_epg": #"{"epg_listings":[{"title":"TmV3cw==","start_timestamp":"100","stop_timestamp":"200"}]}"#]).wholeGuide(x); XCTAssertEqual(short.count, 1)
        XCTAssertEqual(Guide.longer(short, g), short); XCTAssertEqual(Guide.longer([], g), g); XCTAssertEqual(Guide.longer(g, []), g)
    }
    private func make(_ m: [String: String]) -> Login { Login(server: "http://example.com", user: "a", password: "b", fetcher: Answers(m))! }
    func testRegions() {
        for (n, p) in ["USA | News": "USA", "[EN] Kids": "EN", "Canada - Sports": "Canada", "UK Sports": "UK", "★ FR: Cinéma": "FR", "News": "", "Kids Movies": "", "24/7 Shows": "", "": "", "NF ┃ Drama": "NF"] { XCTAssertEqual(Region.prefix(n), p, n) }
        let g = ["USA | News", "Canada - Sports", "Local", "usa | Kids", "CANADA | French", "MX | One"].enumerated().map { Group(id: "live:\($0)", name: $1, kind: .live) }
        XCTAssertEqual(Region.of(g).map(\.name), ["USA", "Canada", "Other"]); XCTAssertEqual(Region.of(g).map(\.groups.count), [2, 2, 2]); XCTAssertTrue(Region.of([g[2]]).isEmpty)
    }
    func testHidden() throws {
        let s = UUID(); var h = History()
        h.hide(s, ["a", "b"], true); XCTAssertTrue(h.isHidden(s, "a")); XCTAssertEqual(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h)), h)
        h.hide(s, ["a"], false); XCTAssertFalse(h.isHidden(s, "a")); h.forget(source: s); XCTAssertEqual(h, History())
        let old = try JSONDecoder().decode(Source.self, from: JSONEncoder().encode(Source(name: "A", place: .demo))); XCTAssertNil(old.backup)
    }
}

final class HistoryTests: XCTestCase {
    let s = UUID(), film = Entry(id: "m:1", kind: .movie, title: "Film", group: "g"), show = Entry(id: "s:1", kind: .series, title: "Show", group: "g")
    func testPlaces() {
        var h = History()
        h.stopped(s, film, nil, at: 30, of: 5000); XCTAssertTrue(h.watched.isEmpty)
        h.stopped(s, film, nil, at: 900, of: 5000); XCTAssertEqual(h.place(s, "m:1"), 900); XCTAssertEqual(h.watched.count, 1)
        h.stopped(s, film, nil, at: 4990, of: 5000); XCTAssertEqual(h.place(s, "m:1"), 0); XCTAssertTrue(h.isDone(s, "m:1")); XCTAssertTrue(h.watched.isEmpty)
        let e1 = Episode(id: "11", season: 1, number: 1, title: "a"), e2 = Episode(id: "12", season: 1, number: 2, title: "b")
        h.stopped(s, show, e1, at: 1500, of: 1500); XCTAssertEqual(h.watched.first?.episode?.id, "11")
        h.stopped(s, show, e2, at: 300, of: 1500); XCTAssertEqual(h.watched.count, 1); XCTAssertEqual(h.watched[0].episode?.id, "12")
        h.stopped(s, show, e2, at: .nan, of: 1500); XCTAssertEqual(h.place(s, "12"), 300)
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h)), h)
        h.toggleFavourite(s, film); XCTAssertTrue(h.isFavourite(s, film))
        h.toggleLock(s, Group(id: "g", name: "", kind: .live)); XCTAssertTrue(h.isLocked(s, group: "g"))
        h.forget(source: s); XCTAssertEqual(h, History())
    }
    func testStamps() {
        var h = History()
        h.toggleFavourite(s, film, at: 100); XCTAssertEqual(h.stamps?[History.key(s, "m:1")], 100)
        h.toggleFavourite(s, film, at: 200); XCTAssertFalse(h.isFavourite(s, film)); XCTAssertEqual(h.stamps?[History.key(s, "m:1")], 200)
        h.tunedIn(s, Entry(id: "l:9", kind: .live, title: "Ch", group: "g"), at: 300); XCTAssertEqual(h.stamps?[History.key(s, "l:9")], 300)
        h.stopped(s, film, nil, at: 900, of: 5000, when: Date(timeIntervalSince1970: 5)); XCTAssertEqual(h.stamps?[History.key(s, "m:1")], 5000)
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h)), h) // stamps survive a round-trip
        h.forget(source: s); XCTAssertNil(h.stamps)
    }
    func testSearch() {
        let t = ["The Night Train", "Night Moves", "Knight Rider", "Amélie", "Train to Nowhere"].enumerated().map { Entry(id: "m:\($0)", kind: .movie, title: $1, group: "") }
        let f = Search(t)
        XCTAssertEqual(f.find("night").map(\.title), ["Night Moves", "The Night Train"])
        XCTAssertEqual(f.find("tra nig").map(\.title), ["The Night Train"])
        XCTAssertEqual(f.find("amelie").map(\.title), ["Amélie"]); XCTAssertTrue(f.find("  ").isEmpty)
    }
}

final class MkvTests: XCTestCase {
    /// Rubbish must be refused, not crash. (Real films are compared in full by Tests/mkv/run.sh.)
    func testRubbish() {
        for size in [0, 3, 40, 5000] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 37) }) as NSData
            var err = [CChar](repeating: 0, count: 256)
            let f = mkv_open({ ctx, off, buf, len in
                let d = Unmanaged<NSData>.fromOpaque(ctx!).takeUnretainedValue()
                let n = max(0, min(Int(len), d.length - Int(off)))
                if n > 0 { d.getBytes(buf!, range: NSRange(location: Int(off), length: n)) }
                return Int64(n)
            }, Unmanaged.passUnretained(data).toOpaque(), "en,eng", &err, err.count)
            XCTAssertNil(f); XCTAssertFalse(String(cString: err).isEmpty)
        }
    }
}

final class SeatsTests: XCTestCase {
    final class Cloud: SeatStore {
        var d: [String: Data] = ["other": Data()]
        func all() -> [String: Data] { d }
        func set(_ k: String, _ v: Data?) { d[k] = v }
    }
    final class Phone { var removed = false; var s: Seats!; init(_ c: Cloud, _ id: String) { s = Seats(store: c, me: id, name: "iPhone", wasRemoved: { [unowned self] in removed }, setRemoved: { [unowned self] in removed = $0 }) } }
    let t = Date(timeIntervalSince1970: 1_000_000)

    func testFiveAndNoMore() {
        let c = Cloud(), p = (0..<6).map { Phone(c, "p\($0)") }
        for (i, x) in p.enumerated() { x.s.checkIn(now: t + Double(i)) }
        XCTAssertEqual(p.map(\.s.state), [.active, .active, .active, .active, .active, .full]); XCTAssertEqual(c.d.count, 6)
        XCTAssertFalse(p[5].s.takeSeat())
        // an old phone goes, the new one gets its place
        p[5].s.remove("p2"); p[2].s.changed(keys: ["device.p2"], account: false)
        XCTAssertEqual(p[2].s.state, .removed)
        p[2].s.checkIn(now: t + 10); XCTAssertEqual(p[2].s.state, .removed) // does not sneak back in
        XCTAssertEqual(p[5].s.state, .active); XCTAssertEqual(p[0].s.devices.map(\.id).sorted(), ["p0", "p1", "p3", "p4", "p5"])
        XCTAssertFalse(p[2].s.takeSeat())
        p[0].s.remove("p5"); p[5].s.changed(keys: ["device.p5"], account: false)
        XCTAssertEqual(p[2].s.state, .removed)
        XCTAssertTrue(p[2].s.takeSeat(now: t + 20)); XCTAssertEqual(p[2].s.state, .active); XCTAssertEqual(p[0].s.free, 0)
    }
    func testSignedUpBeforeICloudAnswered() {
        let c = Cloud(), old = (0..<5).map { Phone(c, "p\($0)") }
        for (i, x) in old.enumerated() { x.s.checkIn(now: t + Double(i)) }
        let mine = Cloud(), new = Phone(mine, "new")
        new.s.checkIn(now: t + 100); XCTAssertEqual(new.s.state, .active) // iCloud is still empty here
        for (k, v) in c.d { mine.d[k] = v } // now it arrives
        new.s.changed(keys: Array(c.d.keys), account: false)
        XCTAssertEqual(new.s.state, .full); XCTAssertEqual(new.s.devices.count, 5)
    }
    func testNamesAndAListThatCantBeKept() {
        let c = Cloud(), p = (0..<3).map { Phone(c, "p\($0)") }
        for (i, x) in p.enumerated() { x.s.checkIn(now: t + Double(i)) }
        XCTAssertEqual(p[0].s.devices.map(\.name), ["iPhone", "iPhone (2)", "iPhone (3)"])
        final class Broken: SeatStore { func all() -> [String: Data] { [:] }; func set(_ k: String, _ v: Data?) {} }
        let s = Seats(store: Broken(), me: "a", name: "iPhone", wasRemoved: { false }, setRemoved: { _ in })
        s.checkIn(now: t); XCTAssertEqual(s.state, .active)
    }
    func testOwnRemovalRenameAccount() {
        let c = Cloud(), a = Phone(c, "a")
        a.s.checkIn(now: t); a.s.rename("a", "Kitchen"); XCTAssertEqual(a.s.devices.map(\.name), ["Kitchen"])
        a.s.checkIn(now: t + 90_000); XCTAssertEqual(a.s.devices[0].seen, t + 90_000); XCTAssertEqual(a.s.devices[0].added, t)
        a.s.remove("a"); XCTAssertEqual(a.s.state, .removed); XCTAssertTrue(a.s.devices.isEmpty)
        c.d = [:]; a.s.changed(keys: [], account: true, now: t + 5); XCTAssertEqual(a.s.state, .active)
    }
}

final class LiveRelayTests: XCTestCase {
    /// A server that sends the channel on to another address, wants the app's own name, and turns away the first `busy` requests.
    final class Server {
        var busy = 0, asked: [String] = []
        let lock = NSLock()
        func fetch(_ r: URLRequest, _ done: @escaping (Data?, HTTPURLResponse?) -> Void) {
            lock.lock(); defer { lock.unlock() }
            let u = r.url!.absoluteString; asked.append(u)
            func say(_ s: Int, _ b: Data, _ at: String? = nil, _ h: [String: String] = [:]) { done(b, HTTPURLResponse(url: URL(string: at ?? u)!, statusCode: s, httpVersion: nil, headerFields: h)) }
            guard r.value(forHTTPHeaderField: "User-Agent") == "App/1" else { say(403, Data()); return }
            if busy > 0 { busy -= 1; say(407, Data()); return }
            switch u {
            case "http://front.test/live/me/secret/7.m3u8", "http://edge.test/hls/7.m3u8?token=abc":
                say(200, Data("#EXTM3U\r\n#EXT-X-VERSION:3\r\n#EXT-X-TARGETDURATION:10\r\n#EXT-X-MEDIA-SEQUENCE:41\r\n#EXT-X-KEY:METHOD=AES-128,URI=\"/k?id=1\",IV=0x01\r\n#EXTINF:10.0,\r\n/hls/abc/7_41.ts\r\n#EXTINF:10.0,\r\nhttp://cdn.test/7_42.ts?x=1\r\n".utf8), "http://edge.test/hls/7.m3u8?token=abc")
            case "http://edge.test/hls/abc/7_41.ts":
                if let g = r.value(forHTTPHeaderField: "Range") { say(206, Data([0x47, 1]), nil, ["Content-Range": "bytes 0-1/189"]); XCTAssertEqual(g, "bytes=0-1") }
                else { say(200, Data([0x47]) + Data(count: 188)) }
            case "http://edge.test/k?id=1": say(200, Data(count: 16))
            default: say(404, Data())
            }
        }
    }
    func get(_ r: LiveRelay, _ n: String, range: String? = nil) -> LiveRelay.Answer {
        let e = expectation(description: n); var a: LiveRelay.Answer!
        r.handle(n, range: range) { a = $0; e.fulfill() }
        wait(for: [e], timeout: 5); return a
    }

    func testThroughThePhone() {
        let s = Server(), r = LiveRelay(url: URL(string: "http://front.test/live/me/secret/7.m3u8")!, agent: "App/1", pause: 0.01, fetch: s.fetch)
        s.busy = 2 // the phone's own connection still counts
        let list = get(r, LiveRelay.first)
        XCTAssertEqual(list.status, 200); XCTAssertEqual(list.type, "application/vnd.apple.mpegurl"); XCTAssertEqual(r.trouble, 407)
        let t = String(decoding: list.body, as: UTF8.self)
        XCTAssertEqual(t, "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:10\n#EXT-X-MEDIA-SEQUENCE:41\n#EXT-X-KEY:METHOD=AES-128,URI=\"s1.ts\",IV=0x01\n#EXTINF:10.0,\ns2.ts\n#EXTINF:10.0,\ns3.ts\n")
        for secret in ["secret", "token", "test"] { XCTAssertFalse(t.contains(secret)) }
        let seg = get(r, "s2.ts"); XCTAssertEqual(seg.type, "video/mp2t"); XCTAssertEqual(seg.body.count, 189)
        let n = s.asked.count; XCTAssertEqual(get(r, "s2.ts"), seg); XCTAssertEqual(s.asked.count, n) // not fetched twice
        let part = get(r, "s2.ts", range: "bytes=0-1"); XCTAssertEqual(part.status, 206); XCTAssertEqual(part.contentRange, "bytes 0-1/189")
        XCTAssertEqual(get(r, "s1.ts").type, "application/octet-stream")
        XCTAssertEqual(String(decoding: get(r, LiveRelay.first).body, as: UTF8.self), t) // same names after a refresh
        XCTAssertEqual(s.asked.last, "http://edge.test/hls/7.m3u8?token=abc")
        XCTAssertEqual(get(r, "s9.ts").status, 404); XCTAssertEqual(get(r, "../x").status, 404)
        r.close(); XCTAssertEqual(get(r, "s2.ts").status, 404)
    }
    func testGivesUp() {
        let s = Server(), r = LiveRelay(url: URL(string: "http://front.test/live/me/secret/7.m3u8")!, agent: "App/1", pause: 0.01, fetch: s.fetch)
        s.busy = 99; XCTAssertEqual(get(r, LiveRelay.first).status, 407); XCTAssertEqual(s.asked.count, 4)
        let dead = LiveRelay(url: URL(string: "http://x.test/a.m3u8")!, agent: "a", pause: 0.01) { _, d in d(nil, nil) }
        XCTAssertEqual(get(dead, LiveRelay.first).status, 502); XCTAssertEqual(dead.trouble, -1)
    }
    func testTheOtherAddressRunsOut() {
        var edge = true, asked: [String] = []
        let r = LiveRelay(url: URL(string: "http://f.test/a.m3u8")!, agent: "a", pause: 0.01) { q, d in
            let u = q.url!.absoluteString; asked.append(u)
            if u.contains("edge1"), !edge { d(Data(), HTTPURLResponse(url: q.url!, statusCode: 404, httpVersion: nil, headerFields: nil)); return }
            d(Data("#EXTM3U\n#EXTINF:1,\nx.ts\n".utf8), HTTPURLResponse(url: URL(string: edge ? "http://edge1.test/a.m3u8" : "http://edge2.test/a.m3u8")!, statusCode: 200, httpVersion: nil, headerFields: nil))
        }
        XCTAssertEqual(get(r, LiveRelay.first).status, 200); edge = false
        XCTAssertEqual(get(r, LiveRelay.first).status, 200); XCTAssertEqual(asked, ["http://f.test/a.m3u8", "http://edge1.test/a.m3u8", "http://f.test/a.m3u8"])
    }
    func testVariants() {
        let t = "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",URI=\"a/en.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhd/index\n#EXT-X-SERVER-CONTROL:CAN-BLOCK-RELOAD=YES\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://k\"\n"
        var seen: [String] = []
        let o = LiveRelay.rewrite(t, base: URL(string: "https://h.test/c/m.m3u8")!) { seen.append("\($0.absoluteString) \($1)"); return "n\(seen.count)" }
        XCTAssertEqual(seen, ["https://h.test/c/a/en.m3u8 true", "https://h.test/c/hd/index true"])
        XCTAssertEqual(o, "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",URI=\"n1\"\n#EXT-X-STREAM-INF:BANDWIDTH=1\nn2\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://k\"\n")
    }
}

final class StreamsTests: XCTestCase {
    func testTableOfContents() {
        func packet(_ pid: Int, _ s: [UInt8]) -> Data { var d = Data([0x47, 0x40 | UInt8(pid >> 8), UInt8(pid & 255), 0x10, 0] + s); d.append(Data(repeating: 0xFF, count: 188 - d.count)); return d }
        let pat = packet(0, [0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xF0, 0x00, 1, 2, 3, 4])
        let pmt = packet(0x1000, [2, 0xB0, 23, 0, 1, 0xC1, 0, 0, 0xE1, 0, 0xF0, 0, 0x1B, 0xE1, 0, 0xF0, 0, 0x81, 0xE1, 1, 0xF0, 0, 1, 2, 3, 4])
        XCTAssertEqual(LiveRelay.streams(pat + pmt), "h264+ac3")
        XCTAssertEqual(LiveRelay.streams(Data(count: 500)), ""); XCTAssertEqual(LiveRelay.streams(Data([0x47])), ""); XCTAssertEqual(LiveRelay.streams(pat), "")
        XCTAssertEqual(LiveRelay.streams(Data(repeating: 0x47, count: 4000)).count < 4000, true)
        if let p = ProcessInfo.processInfo.environment["TS_FILE"], let d = FileManager.default.contents(atPath: p) { print("TS", LiveRelay.streams(d)) }
    }
}

final class GenresTests: XCTestCase {
    func testNames() {
        for (g, n) in ["Horror": "Horror", "Western Movies": "Western", "HD Action": "Action", "Action 4K": "Action", "Comedies": "Comedy",
                       "EN - Horror": "Horror", "Documentaries": "Documentary", "Sci-Fi": "Sci-Fi", "Science Fiction": "Sci-Fi", "Sport": "Sport",
                       "Kids Movies": "Kids", "Animation": "Animation"] { XCTAssertEqual(Genres.name(g), n, g) }
        for g in ["Prime Time Crime", "Action & Adventure", "Mad Max Collection", "Turkish Drama", "New", "Movies", "", "Disney Classics", "IMAX"] { XCTAssertNil(Genres.name(g), g) }
    }
}

final class SyncTests: XCTestCase {
    /// Pinned to the shared reference vectors (computed once, checked against the TypeScript build that runs under Node crypto).
    func testFingerprint() {
        XCTAssertEqual(Sync.fingerprint(server: "http://Example.com:8080/", user: "Bob"), "1a00f0f9f9d800016fe6f140b802a7ac")
        XCTAssertEqual(Sync.fingerprint(server: "example.com:8080", user: "alice"), "02dc83635a51600c253835397b65fc17")
        XCTAssertEqual(Sync.fingerprint(server: "HTTP://Host.TV:80", user: "User Name"), "02e07bf7262226b06ff054e0f520861e")
        XCTAssertEqual(Sync.fingerprint(server: "", user: ""), "01ba4719c80b6fe911b091a7c05124b6")
        // trailing whitespace and slashes don't change the fingerprint
        XCTAssertEqual(Sync.fingerprint(server: "  example.com:8080///  ", user: " alice "), Sync.fingerprint(server: "example.com:8080", user: "alice"))
    }
    func testExportAndMerge() {
        let s = UUID(), film = Entry(id: "m:1", kind: .movie, title: "Film", group: "g")
        var a = History()
        a.toggleFavourite(s, film, at: 100)
        a.stopped(s, film, nil, at: 900, of: 5000, when: Date(timeIntervalSince1970: 2)) // resume at 900; stamp = 2000ms
        a.tunedIn(s, Entry(id: "l:9", kind: .live, title: "Ch", group: "g"), at: 300)
        let items = a.items(for: s)
        let mi = items.first { $0.item == "m:1" }!
        XCTAssertTrue(mi.fav); XCTAssertEqual(mi.place, 900); XCTAssertFalse(mi.done); XCTAssertEqual(mi.at, 2000)
        let ch = items.first { $0.item == "l:9" }!
        XCTAssertEqual(ch.kind, "live"); XCTAssertEqual(ch.at, 300)

        var b = History()
        XCTAssertTrue(b.merge(items, source: s))
        XCTAssertTrue(b.isFavourite(s, film)); XCTAssertEqual(b.place(s, "m:1"), 900); XCTAssertTrue(b.channels.contains(History.key(s, "l:9")))
        XCTAssertFalse(b.merge(items, source: s)) // same stamps → no change
        XCTAssertFalse(b.merge([SyncItem(item: "m:1", fav: false, at: 50)], source: s)); XCTAssertTrue(b.isFavourite(s, film)) // older loses
        XCTAssertTrue(b.merge([SyncItem(item: "m:1", fav: false, at: 9999)], source: s)); XCTAssertFalse(b.isFavourite(s, film)) // newer wins
    }
    func testSourceFingerprint() {
        XCTAssertEqual(Source(name: "S", place: .login(server: "example.com:8080", user: "alice")).fingerprint, Sync.fingerprint(server: "example.com:8080", user: "alice"))
        XCTAssertEqual(Source(name: "P", place: .playlist(address: "http://host/get.php")).fingerprint, Sync.fingerprint(server: "http://host/get.php", user: ""))
        XCTAssertNil(Source(name: "D", place: .demo).fingerprint)
        XCTAssertNil(Source(name: "F", place: .file(name: "x.m3u")).fingerprint)
    }
}

final class PlatformsTests: XCTestCase {
    func testNames() {
        for (g, n) in ["EN | NETFLIX KIDS 4K": "Netflix", "NF - Drama": "Netflix", "Disney Plus": "Disney+", "|EN| DISNEY+ MOVIES": "Disney+", "D+ Kids 4K": "Disney+", "EN - Amazon Prime": "Prime Video",
                       "Prime Video": "Prime Video", "PRIME SERIES": "Prime Video", "Apple TV+": "Apple TV", "APPLE TV PLUS": "Apple TV", "EN | HBO MAX": "HBO Max", "MAX ORIGINALS": "HBO Max",
                       "Paramount +": "Paramount+", "FR ┃ PARAMOUNT+": "Paramount+", "HULU": "Hulu", "Peacock TV": "Peacock", "Crave": "Crave"] { XCTAssertEqual(Platforms.name(g), n, g) }
        for g in ["EN | Action", "Disney Classics", "Prime Time Crime", "Mad Max Collection", "IMAX", "Discovery", "Paramount Pictures", "Info nf", "Apple Orchard", "", "Cinemax"] { XCTAssertNil(Platforms.name(g), g) }
    }
    func testKeys() {
        for (a, b) in [("EN - Marvel's Loki (2021) [4K]", "marvels loki"), ("4K | Soul", "Soul"), ("|FR| Lupin", "Lupin"), ("EN | 4K | Dune", "dune"), ("Mr. & Mrs. Smith", "Mr and Mrs Smith"), ("Señorita 89", "senorita 89"),
                       ("WALL-E", "walle"), ("X-Men '97", "XMen 97"), ("1883", "1883"), ("BEEF - Season", "season")] { XCTAssertEqual(PlatformList.key(a), PlatformList.key(b), a) }
        XCTAssertEqual(PlatformList.key("9-1-1"), "911"); XCTAssertEqual(PlatformList.key("Ted Lasso - S1"), "tedlassos1"); XCTAssertFalse(PlatformList.key("Кухня").isEmpty)
    }
    let list = PlatformList(Data("Netflix\ts\t66732\t2016\tStranger Things\nNetflix\tm\t398978\t2019\tThe Irishman\nDisney+\tm\t\t2020\tSoul\nPrime Video\ts\t1\t2024\tThe Office\nHBO Max\ts\t2\t\tFriends of X\nHulu\ts\t66732\t2016\tStranger Things\nbroken\nNope\tm\t1\t2\t3\n".utf8))
    func e(_ t: String, _ k: Kind, _ year: String? = nil, _ tmdb: Int? = nil, g: String = "g") -> Entry { var e = Entry(id: "\(k):\(t)\(year ?? "")\(g)", kind: k, title: t, group: g, year: year); e.tmdb = tmdb; return e }
    func testList() {
        XCTAssertEqual(list.platforms(e("whatever it is called here", .series, nil, 66732)), ["Netflix", "Hulu"])
        XCTAssertEqual(list.platforms(e("EN - Stranger Things", .series)), ["Netflix", "Hulu"])
        XCTAssertEqual(list.platforms(e("Stranger Things", .movie, "2016")), [])
        XCTAssertEqual(list.platforms(e("Stranger Things", .series, "2016", 5)), []) // the source says it is another one
        XCTAssertEqual(list.platforms(e("The Irishman", .movie, "2020-01-01")), ["Netflix"]); XCTAssertEqual(list.platforms(e("The Irishman", .movie, "1978")), []); XCTAssertEqual(list.platforms(e("The Irishman", .movie)), [])
        XCTAssertEqual(list.platforms(e("Soul", .movie, "2020", 508442)), ["Disney+"]) // the list has no number for it
        XCTAssertEqual(list.platforms(e("The Office", .series)), []); XCTAssertEqual(list.platforms(e("The Office", .series, "2005")), [])
        XCTAssertEqual(list.platforms(e("Soul", .live)), [])
    }
    func testShelves() {
        func g(_ i: String, _ n: String, _ k: Kind = .movie) -> Group { Group(id: i, name: n, kind: k) }
        let groups = [g("a", "EN | Action"), g("n", "EN | Netflix"), g("d", "DE | Netflix 4K"), g("k", "Kids")]
        let all = [e("X", .movie, g: "n"), e("Y", .movie, g: "a"), e("The Irishman", .movie, "2019", g: "a"), e("Z", .movie, g: "d"), e("The Irishman", .movie, "2019", g: "n"), e("Soul", .movie, "2020", g: "k"), e("Stranger Things", .series)]
        let s = Platforms.shelves(.movie, all, groups, list)
        XCTAssertEqual(s.map(\.group.name), ["Netflix"]) // one Disney film is not a shelf
        XCTAssertEqual(s[0].entries.map(\.title), ["X", "The Irishman", "Z", "The Irishman"]); XCTAssertEqual(s[0].inside.map(\.id), ["n", "a", "d"]); XCTAssertEqual(s[0].group.id, "movie:platform:Netflix")
        XCTAssertTrue(Platforms.shelves(.series, all, groups, list).isEmpty)
    }
    func testTheRealList() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../App/Resources/platforms.tsv").standardized
        let since = Date(), l = PlatformList(try Data(contentsOf: file)); print("PLATFORMS read \(l.count) names in \(Date().timeIntervalSince(since)) s")
        XCTAssertGreaterThan(l.count, 7000)
        let d = Data("# 2027-01-04\n".utf8) + (try Data(contentsOf: file))
        XCTAssertEqual(PlatformList.day(d), "2027-01-04"); XCTAssertEqual(PlatformList(d).count, l.count); XCTAssertTrue(PlatformList.whole(d))
        XCTAssertFalse(PlatformList.whole(d.dropLast(50))); XCTAssertFalse(PlatformList.whole(d.prefix(9000))); XCTAssertFalse(PlatformList.whole(Data("<html>Sign in</html>\n".utf8))); XCTAssertEqual(PlatformList.day(Data()), "")
        for (t, k, y, p) in [("Stranger Things", Kind.series, "2016", "Netflix"), ("Squid Game", .series, "2021", "Netflix"), ("EN - The Mandalorian (4K)", .series, "2019", "Disney+"), ("Soul", .movie, "2020", "Disney+"), ("The Boys", .series, "2019", "Prime Video"),
                             ("Ted Lasso", .series, "2020", "Apple TV"), ("CODA", .movie, "2021", "Apple TV"), ("Game of Thrones", .series, "2011", "HBO Max"), ("Prey", .movie, "2022", "Hulu"), ("Tulsa King", .series, "2022", "Paramount+"), ("Poker Face", .series, "2023", "Peacock")] {
            XCTAssertTrue(l.platforms(e(t, k, y)).contains(p), "\(t): \(l.platforms(e(t, k, y)))")
        }
        for (t, y) in [("Titanic", "1997"), ("The Matrix", "1999"), ("Frozen", "2013"), ("Inception", "2010"), ("Shrek", "2001"), ("Barbie", "2023")] { XCTAssertEqual(l.platforms(e(t, .movie, y)), [], t) }
        for t in ["Friends", "Breaking Bad", "Seinfeld", "Suits", "Grey's Anatomy"] { XCTAssertEqual(l.platforms(e(t, .series)), [], t) }
        let many = (0..<60_000).map { e("EN - Some Title Number \($0)", $0 % 3 == 0 ? .series : .movie, "20\(10 + $0 % 15)", g: "g\($0 % 80)") }, t0 = Date()
        _ = Platforms.shelves(.movie, many, [], l); print("PLATFORMS 60,000 titles by name in \(Date().timeIntervalSince(t0)) s")
    }
    func testPins() throws {
        let s = UUID(); var h = History()
        let old = try JSONEncoder().encode(h); XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("pinned")); XCTAssertEqual(try JSONDecoder().decode(History.self, from: old), h)
        h.togglePin(s, "movie:2"); h.togglePin(s, "movie:1"); XCTAssertTrue(h.isPinned(s, "movie:2")); XCTAssertFalse(h.isPinned(UUID(), "movie:2"))
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h)), h)
        h.togglePin(s, "movie:2"); XCTAssertEqual(h.pinned, [s.uuidString + "/movie:1"]); h.forget(source: s); XCTAssertEqual(h, History())
    }
}

extension PlatformsTests {
    /// The same playlist the walk through the screens uses.
    func testTheTestPlaylist() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
        let c = try Playlist.read(Data(contentsOf: root.appendingPathComponent("Tests/shelves.m3u"))), l = PlatformList(try Data(contentsOf: root.appendingPathComponent("App/Resources/platforms.tsv")))
        let m = Platforms.shelves(.movie, c.entries, c.groups, l), s = Platforms.shelves(.series, c.entries, c.groups, l)
        XCTAssertEqual(m.map(\.group.name), ["Netflix", "Disney+"]); XCTAssertEqual(m[0].entries.count, 5); XCTAssertEqual(m[1].entries.count, 3)
        XCTAssertEqual(s.map { "\($0.group.name) \($0.entries.count)" }, ["Netflix 3", "Disney+ 3", "Apple TV 3", "HBO Max 3"])
    }
}

final class PeopleTests: XCTestCase {
    let list = Data("Penélope Cruz\tm5 m9 m9000 s7\nTom Cruise\tm1\nCruz Beckham\tm12\nPeter Cruzado\tm77777\n".utf8)
    func e(_ t: String, _ k: Kind, _ year: String? = nil, _ tmdb: Int? = nil, cast: String? = nil) -> Entry {
        var e = Entry(id: "\(k):\(t)", kind: k, title: t, group: "g", year: year); e.tmdb = tmdb; e.cast = cast; return e
    }
    func testFind() {
        let other = e("Home", .series, "2001", cast: "Jane O’Doe")
        let p = People([e("Old", .movie, "1999", 5), e("Old 4K", .movie, "1999", 5), e("New", .movie, "2019", 9), e("Nine", .series, "2000", 9), e("Boy", .movie, "2024", 12), e("Cruz TV", .live),
                        e("Voyages", .series, "2020", 7, cast: "Penelope Cruz, Jane O'Doe"), other])
        let a = p.find("penelope cruz", list)
        XCTAssertEqual(a.map(\.name), ["Penelope Cruz"]); XCTAssertEqual(a.first?.entries.map(\.title), ["Voyages", "New", "Old", "Old 4K"]) // the source's name and the list's are one person
        XCTAssertEqual(p.find("cruz", list).map(\.name), ["Penelope Cruz", "Cruz Beckham"]) // nobody without a title here
        XCTAssertEqual(p.find("CRUZ pen", list).map(\.name), ["Penelope Cruz"]); XCTAssertEqual(p.find("Penélope").first?.entries.count, 1) // without the list: what the source says
        XCTAssertEqual(p.find("o'doe").first?.entries.map(\.title), ["Voyages", "Home"]); XCTAssertEqual(p.find("jane odoe").count, 1)
        for t in ["", "cr", "a b", "ruz", "—"] { XCTAssertTrue(p.find(t, list).isEmpty, t) }
        XCTAssertFalse(People([other]).hasNumbers); XCTAssertTrue(p.hasNumbers)
    }
    func testPieces() {
        for (t, x) in [("keanu reeves", "ke"), ("Tom Ha", "to"), ("O'Brien", "ob"), ("Penélope", "pe"), ("Łukasz Nowak", "no"), ("Li Na", "li"), ("50 Cent", "ce")] { XCTAssertEqual(People.piece(t), x, t) }
        for t in ["", "ke", "Кухня"] { XCTAssertNil(People.piece(t), t) }
        XCTAssertTrue(People.whole(list)); XCTAssertFalse(People.whole(list.dropLast(3))); XCTAssertFalse(People.whole(Data("<html>\nSign in</html>\n".utf8))); XCTAssertFalse(People.whole(Data()))
    }
    func testBigPiece() {
        var d = Data(); for i in 0..<40_000 { d += Data("Maria Person\(i)\tm\(i + 1) m\(i + 2) s\(i + 3)\n".utf8) }
        let p = People((0..<44_000).map { e("\($0)", .movie, nil, $0 + 1) }), since = Date(), r = p.find("person39999", d), some = p.find("maria", d)
        print("PEOPLE two searches in 40,000 names: \(Date().timeIntervalSince(since)) s"); XCTAssertEqual(r.first?.entries.count, 2); XCTAssertEqual(some.count, 20)
    }
}
