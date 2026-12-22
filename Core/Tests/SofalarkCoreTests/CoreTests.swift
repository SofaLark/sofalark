import MkvHLS
import XCTest
@testable import SofalarkCore

final class Answers: Fetcher, @unchecked Sendable {
    var made: [String: String]
    var asked: [String] = []
    init(_ m: [String: String]) { made = m }
    func data(_ url: URL) async throws -> Data {
        asked.append(url.absoluteString)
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
    func testDates() {
        XCTAssertEqual(Guide.date("19700101000000")?.timeIntervalSince1970, 0)
        XCTAssertEqual(Guide.date("20240229235959 +0130")?.timeIntervalSince1970, 1709245799)
        XCTAssertEqual(Guide.date("202612221830 -0400"), Guide.date("20261222223000 +0000"))
        XCTAssertNil(Guide.date("yesterday")); XCTAssertNil(Guide.date(""))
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
            }, Unmanaged.passUnretained(data).toOpaque(), &err, err.count)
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
