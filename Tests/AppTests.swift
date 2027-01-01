import AVFoundation
import AVKit
import SofalarkCore
import StoreKitTest
import XCTest
@testable import Sofalark

/// Run in the simulator. The made-up films come from Tests/server.py on the same Mac.
@MainActor
final class AppTests: XCTestCase {
    private func wait(_ seconds: Double, _ what: String, until ok: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !ok() { guard Date() < end else { XCTFail("took too long: \(what)"); return }; try await Task.sleep(nanoseconds: 200_000_000) }
    }
    private func film(_ name: String) -> Playable {
        let e = Entry(id: "m:" + name, kind: .movie, title: name, group: "g")
        return Playable(url: URL(string: "http://127.0.0.1:8099/\(name)")!, title: name, source: UUID(), entry: e)
    }

    func testFilmsPlayAndResume() async throws {
        for name in ["h264_ac3.mkv", "h265_eac3.mkv", "h265_10bit.mkv", "h264_aac.mkv", "h264_dts.mkv", "h264_opus.mkv", "plain.mp4"] {
            var last: (Double, Double)?
            Playback.shared.onStopped = { last = ($1, $2) }
            Playback.shared.play(film(name), from: 20)
            let asked = Date()
            try await wait(60, name) { (Playback.shared.position ?? 0) > 24 }
            print("FILM \(name) 4 s in after \(Date().timeIntervalSince(asked)) s")
            Playback.shared.stop()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let l = try XCTUnwrap(last, "\(name) never played")
            print("FILM \(name) at \(l.0) of \(l.1)")
            XCTAssertGreaterThan(l.0, 21, name); XCTAssertLessThan(l.0, 40, name); XCTAssertEqual(l.1, 60, accuracy: 1.5, name)
        }
    }

    /// An .mkv whose index is gone: begins in the middle, plays over the borders of its pieces, and can be moved in.
    func testFilmWithoutIndex() async throws {
        let p = Playback.shared, asked = Date()
        p.play(film("h264_noindex.mkv"), from: 200)
        try await wait(60, "start") { (p.position ?? 0) > 202 }
        print("FILM without index: at \(p.position ?? -1) after \(Date().timeIntervalSince(asked)) s, length \(p.player?.currentItem?.duration.seconds ?? -1)")
        XCTAssertLessThan(p.position ?? 999, 215)
        let from = Date(), at = p.position ?? 0
        try await wait(60, "over two borders") { (p.position ?? 0) > at + 32 }
        print("FILM without index: 32 s took \(Date().timeIntervalSince(from)) s")
        XCTAssertLessThan(Date().timeIntervalSince(from), 45)
        for to in [40.0, 281, 117, 8] {
            let began = Date()
            _ = await p.player?.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            try await wait(60, "jump to \(to)") { (p.position ?? 0) > to + 3 && (p.position ?? 0) < to + 16 }
            print("FILM without index: jumped to \(to), at \(p.position ?? -1) after \(Date().timeIntervalSince(began)) s")
        }
        p.stop(); try await Task.sleep(nanoseconds: 2_000_000_000)
    }

    /// The first server is down, or stops in the middle: the same goes on at the other one.
    func testOtherServer() async throws {
        let p = Playback.shared
        var works: [String] = []
        p.onWorks = { works.append($0.url.path) }
        for (bad, name) in [("gone", "plain.mp4"), ("gone", "h264_ac3.mkv"), ("stall", "plain.mp4")] {
            var f = film(name); f.other = f.url; f.url = URL(string: "http://127.0.0.1:8099/\(bad)/\(name)")!
            let asked = Date()
            p.play(f, from: 20)
            try await wait(75, "\(bad) \(name)") { (p.position ?? 0) > 22 && works.last == "/" + name }
            print("FILM other server: \(bad) \(name) at \(p.position ?? -1) after \(Date().timeIntervalSince(asked)) s")
            XCTAssertLessThan(p.position ?? 999, 55)
            p.stop(); works = []; try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        p.onWorks = nil
    }

    /// A TV without AirPlay (Tests/tv.py): found, begins where the viewer was, moves, pauses, goes on to the next episode.
    func testOtherTV() async throws {
        let t = TVs.shared
        t.search(); try await wait(30, "search") { !t.searching }
        let tv = try XCTUnwrap(t.found.first { $0.name == "Living room TV" }, "\(t.found)")
        t.play(film("h264_aac.mkv"), on: tv, from: 100, length: 300, then: [film("plain.mp4")])
        try await wait(60, "begins at 100") { !t.busy && t.seconds > 100 && t.seconds < 130 }
        print("FILM TV at \(t.seconds) of \(t.length), \(t.note ?? "")"); XCTAssertNil(t.note)
        t.seek(200); try await wait(30, "moves") { t.note == nil && t.seconds >= 200 && t.seconds < 230 }
        t.toggle(); try await wait(10, "pauses") { t.paused }; t.toggle(); try await wait(10, "goes on") { !t.paused }
        t.next(); try await wait(30, "next") { !t.busy && t.item?.title == "plain.mp4" && t.queue.isEmpty }
        t.stop(); XCTAssertNil(t.tv)
        var no = film("x.mp4"); no.url = URL(string: "http://127.0.0.1:8099/gone/x.mp4")!
        t.play(no, on: tv, from: 0); try await wait(30, "says no") { t.tv == nil && t.note != nil }; print("FILM TV: \(t.note ?? "")"); t.note = nil
    }

    /// A server that ends every connection after a third of the film: nobody may notice.
    func testDroppedConnections() async throws {
        let p = Playback.shared
        var f = film("h264_ac3.mkv"); f.url = URL(string: "http://127.0.0.1:8099/drop/h264_ac3.mkv")!
        p.play(f); try await wait(60, "plays") { (p.position ?? 0) > 1 }
        let t = Date(); try await wait(80, "plays to second 50") { (p.position ?? 0) > 50 }
        print("FILM dropped connections: 49 s of film took \(Date().timeIntervalSince(t)) s, stood still \(p.stalls) times")
        XCTAssertEqual(p.stalls, 0); XCTAssertLessThan(Date().timeIntervalSince(t), 55); p.stop(); try await Task.sleep(nanoseconds: 2_000_000_000)
    }
    /// A film that comes in half as fast as it plays: it loads ahead before it runs, the viewer is told, and it stands still seldom.
    func testSlowServer() async throws {
        let p = Playback.shared, asked = Date()
        var f = film("h264_ac3.mkv"); f.url = URL(string: "http://127.0.0.1:8099/slow/h264_ac3.mkv")!
        p.play(f)
        var ran: Double?, words: String?, again = false, hand = 0.0
        for n in 0..<150 {
            let i = p.player?.currentItem, at = i?.currentTime().seconds ?? -1, took = Date().timeIntervalSince(asked)
            if ran == nil, (p.position ?? 0) > 0.5 { ran = took; hand = p.inHand; print("FILM slow server: runs after \(took) s with \(p.inHand) s in hand") }
            if words == nil, let w = p.ahead.words { words = w; print("FILM slow server: after \(took) s the viewer reads: \(w)"); Task { await shoot("slow") } }
            if !again, p.stalls > 0, p.ahead.words != nil { again = true; print("FILM slow server: stands still at \(at), says so after \(took) s"); Task { await shoot("slow-again") } }
            if n % 5 == 0 { print("FILM slow \(Int(took)) s: at \(Int(at)), state \(p.player?.timeControlStatus.rawValue ?? -1), in hand \(Int(p.inHand)), Mbit/s \((p.pace?.has ?? 0) * 8e-6) of \((p.pace?.needs ?? 0) * 8e-6), still \(p.stalls)") }
            if at > 45 { break }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        XCTAssertGreaterThan(hand, 14); XCTAssertNotNil(words); XCTAssertNotNil(p.toldSlow); XCTAssertGreaterThan(p.player?.currentItem?.currentTime().seconds ?? 0, 45); XCTAssertLessThan(p.stalls, 4)
        p.stop(); try await Task.sleep(nanoseconds: 2_000_000_000)
    }
    private func shoot(_ name: String) async { _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8099/shoot/\(name)")!) }

    /// The guide file knows one channel of forty. The others are asked for one after the other while the guide is open.
    func testEmptyChannelsFill() async throws {
        let m = AppModel(); m.sources.forEach(m.remove); defer { m.sources.forEach(m.remove) }
        try await m.add(Source(name: "Service", place: .login(server: "http://127.0.0.1:8099", user: "u")), password: "p")
        try await wait(30, "the list and the guide") { !m.loading && !m.readingGuide && m.shelves.byID.count == 47 && !m.guide.isEmpty }
        let all = m.shelves.byID.values.filter { $0.kind == .live }.sorted { $0.number ?? 0 < $1.number ?? 0 }
        XCTAssertEqual(all.filter { !m.listed($0).isEmpty }.map(\.title), ["Quiet 1"])
        let t = Date(), work = Task { await m.fill(all, everything: false) { 20 } }
        try await wait(40, "the empty ones") { m.asked.count == 19 && all.allSatisfy { !m.mayAsk($0) || $0.title == "Quiet 1" } }
        work.cancel()
        print("FILM guide: \(m.asked.count) of 39 filled in \(Date().timeIntervalSince(t)) s, \(m.filled) times drawn anew")
        XCTAssertEqual(all.filter { !m.listed($0).isEmpty }.count, 20)
        let one = m.listed(all[2]); XCTAssertGreaterThan(one.count, 25); XCTAssertLessThan(one.count, 40) // not the day before yesterday
    }

    /// Who is in a film comes from a small list on the website (here: Tests/server.py), who is in a series from the source as well.
    func testActors() async throws {
        UserDefaults.standard.set("http://127.0.0.1:8099/people/", forKey: "people"); defer { UserDefaults.standard.removeObject(forKey: "people") }
        try? FileManager.default.removeItem(at: Disk.caches.appendingPathComponent("people/to.tsv"))
        let m = AppModel(); m.sources.forEach(m.remove); defer { m.sources.forEach(m.remove) }
        try await m.add(Source(name: "Service", place: .login(server: "http://127.0.0.1:8099", user: "u")), password: "p")
        try await wait(30, "the list") { !m.loading && m.shelves.byID.count == 47 }
        let p = m.shelves.people
        XCTAssertTrue(p.hasNumbers); XCTAssertEqual(p.find("tom").map(\.name), ["Tom Reed"]); XCTAssertEqual(p.find("tom").first?.entries.map(\.title), ["Lighthouse Road"]) // from the source alone
        let before = await (PeopleFile.shared.kept("tom"), PeopleFile.shared.wanted("tom")); XCTAssertNil(before.0); XCTAssertTrue(before.1)
        let got = await PeopleFile.shared.fetch("tom"), list = try XCTUnwrap(got)
        XCTAssertEqual(p.find("tom", list).map(\.name), ["Tom Reed", "Tommy Lane"]); XCTAssertEqual(p.find("tom reed", list).first?.entries.map(\.title), ["Film 3", "Film 1", "Lighthouse Road"])
        let after = await (PeopleFile.shared.kept("tom reed"), PeopleFile.shared.wanted("tom reed")); XCTAssertEqual(after.0, list); XCTAssertFalse(after.1)
        let none = await PeopleFile.shared.fetch("ann"), again = await PeopleFile.shared.wanted("ann"); XCTAssertNil(none); XCTAssertFalse(again) // not there: not asked for with every letter
        XCTAssertEqual(p.find("ann ohara").first?.entries.map(\.title), ["Coastline"])
    }

    /// Like many Samsungs (Tests/tv.py, port 9197): doesn't hear the search, and takes films only from the phone.
    func testShyTV() async throws {
        let t = TVs.shared
        t.search(at: "127.0.0.1"); try await wait(40, "search") { !t.searching }
        print("FILM TV search: \(t.found.map(\.name)), \(t.details), blocked \(t.blocked)")
        let tv = try XCTUnwrap(t.found.first { $0.name == "Bedroom TV" }, "\(t.found)")
        t.play(film("plain.mp4"), on: tv, from: 0)
        try await wait(60, "plays through the phone") { !t.busy && t.seconds > 3 }
        XCTAssertTrue(t.carried); XCTAssertNil(t.note); print("FILM TV through the phone at \(t.seconds)")
        // something else is chosen while that plays
        t.play(film("h264_aac.mkv"), on: tv, from: 0)
        try await wait(60, "the next film") { !t.busy && t.seconds > 3 }
        XCTAssertEqual(t.item?.title, "h264_aac.mkv"); XCTAssertNil(t.note); XCTAssertEqual(t.tv, tv); print("FILM TV swapped to \(t.item?.title ?? "-") at \(t.seconds)")
        t.stop(); XCTAssertFalse(t.carried); XCTAssertNil(t.tv)
    }

    /// An .mp4 goes straight to Apple's player. On 2026-12-27 one took 33 s instead of 5 on a slow Mac: several in a row, and is the app itself stuck meanwhile?
    func testPlainFilmAgainAndAgain() async throws {
        for n in 1...5 {
            var late = 0.0, beat = Date()
            let clock = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in late = max(late, Date().timeIntervalSince(beat)); beat = Date() }
            let asked = Date()
            Playback.shared.play(film("plain.mp4"), from: 20)
            try await wait(60, "plain.mp4 \(n)") { (Playback.shared.position ?? 0) > 24 }
            let took = Date().timeIntervalSince(asked), at = Playback.shared.position ?? 0
            clock.invalidate(); Playback.shared.stop()
            print("FILM again \(n): \(took) s, at \(at), app stuck for at most \(late) s")
            XCTAssertLessThan(took, 15)
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    /// Two movies and three episodes without Pro, also when the next episode starts by itself.
    func testFreeTitles() async throws {
        Keychain.set("titles", nil, in: "sofalark.free")
        let m = AppModel(), player = Playback.shared
        m.sources.forEach(m.remove)
        defer { player.stop(); player.allows = { _ in true }; player.onRefused = nil; m.sources.forEach(m.remove); Keychain.set("titles", nil, in: "sofalark.free") }
        try await m.add(Source(name: "Free", place: .playlist(address: "http://127.0.0.1:8099/free.m3u")))
        try await wait(20, "the list") { m.shelves.byID.count == 4 }
        m.hasPro = false
        func film(_ t: String) throws -> Entry { try XCTUnwrap(m.shelves.byID.values.first { $0.title == t }, t) }
        func jump(_ s: Double) async throws {
            try await wait(40, "playing") { player.position != nil }
            player.player?.currentItem?.seek(to: CMTime(seconds: s, preferredTimescale: 600)) { _ in }
        }
        let a = try film("Night Train"), b = try film("Harbour Lights"), c = try film("Snow Road"), show = try film("The Long Road")
        m.play(a); try await wait(40, "a") { (player.position ?? 0) > 1 }; player.stop(); try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(m.free.left(.movie), 2, "a second of a film counted")
        for (n, f) in [a, b].enumerated() {
            m.play(f); try await jump(40); try await wait(20, f.title) { (player.position ?? 0) > 41 }
            player.stop(); try await Task.sleep(nanoseconds: 1_500_000_000)
            XCTAssertEqual(m.free.left(.movie), 1 - n)
        }
        XCTAssertNil(m.offer); m.play(c); XCTAssertNotNil(m.offer); XCTAssertNil(player.player); print("DEMO third film: \(m.offer?.reason ?? "-")")
        m.offer = nil; m.play(a, fromStart: true); XCTAssertNil(m.offer); try await wait(40, "a again") { (player.position ?? 0) > 0 }
        player.stop(); try await Task.sleep(nanoseconds: 1_500_000_000)
        // a new start of the app remembers
        XCTAssertFalse(AppModel().free.allows(c)); player.onRefused = nil
        let again = AppModel(); XCTAssertEqual(again.free, m.free)
        try await wait(20, "the list again") { again.shelves.byID.count == 4 }
        again.hasPro = false
        let d = await again.details(show); XCTAssertEqual(d.episodes.count, 4)
        again.play(show, d.episodes[0], d)
        for n in 1...3 {
            try await wait(60, "episode \(n)") { (player.position ?? 100) < 20 && again.free.left(.series) == 4 - n }
            try await jump(57)
        }
        try await wait(30, "the offer") { again.offer != nil }
        print("DEMO fourth episode: \(again.offer?.reason ?? "-")"); XCTAssertNil(player.position); XCTAssertEqual(again.free.left(.series), 0)
        again.offer = nil; try await Task.sleep(nanoseconds: 1_500_000_000)
        again.hasPro = true; again.play(show, d.episodes[3], d); XCTAssertNil(again.offer); try await wait(40, "with Pro") { (player.position ?? 0) > 1 }
    }

    /// Collects what the player would write on the screen, and when.
    private final class Reader: NSObject, AVPlayerItemLegibleOutputPushDelegate {
        var seen: [(text: String, at: Double)] = []
        func legibleOutput(_ o: AVPlayerItemLegibleOutput, didOutputAttributedStrings s: [NSAttributedString], nativeSampleBuffers: [Any], forItemTime t: CMTime) {
            s.forEach { seen.append(($0.string, t.seconds)) }
        }
    }
    func testSubtitles() async throws {
        let p = Playback.shared
        try await Task.sleep(nanoseconds: 2_000_000_000) // the player of the test before is gone from the screen
        p.play(film("h264_subs.mkv"), from: 20, then: [film("h264_subs2.mkv")])
        defer { p.stop() }
        try await wait(60, "film with subtitles") { (p.position ?? 0) > 21 }
        print("DEMO the film with subtitles plays")
        let i = try XCTUnwrap(p.player?.currentItem), group = try await i.asset.loadMediaSelectionGroup(for: .legible), g = try XCTUnwrap(group)
        print("DEMO subtitles \(g.options.map { "\($0.displayName) [\($0.extendedLanguageTag ?? "-")]" }), chosen by itself: \(i.currentMediaSelection.selectedMediaOption(in: g)?.displayName ?? "none")")
        XCTAssertEqual(g.options.map { $0.extendedLanguageTag }, ["en", "fr", "ja"])
        XCTAssertNil(i.currentMediaSelection.selectedMediaOption(in: g))
        // Reads `count` lines and compares each with the time it carries.
        func check(_ item: AVPlayerItem, _ word: String, _ count: Int) async throws {
            let r = Reader(), out = AVPlayerItemLegibleOutput(); out.setDelegate(r, queue: .main); out.advanceIntervalForDelegateInvocation = 0
            item.add(out); let asked = Date()
            defer { item.remove(out) }
            try await wait(40, word) { r.seen.filter { $0.text.contains(word) }.count >= count }
            print("DEMO \(word) after \(Date().timeIntervalSince(asked)) s: \(r.seen.map { "\($0.text.replacingOccurrences(of: "\n", with: " / ")) @\(($0.at * 100).rounded() / 100)" })")
            for (n, s) in r.seen.filter({ $0.text.contains(word) }).enumerated() where n > 0 { // the first can be the one on screen already
                let says = s.text.split(whereSeparator: { " \n".contains($0) }).compactMap { Double($0) }.first ?? -1
                XCTAssertEqual(s.at, says, accuracy: 0.1, s.text)
            }
            for e in item.errorLog()?.events ?? [] { print("DEMO player's complaint: \(e.errorStatusCode) \(e.errorComment ?? "") \(e.uri?.split(separator: "/").last ?? "")") }
        }
        // Paused meanwhile: a picture can take half a minute on GitHub's Mac.
        func shoot(_ name: String) async throws { p.player?.pause(); defer { p.player?.play() }; _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8099/shoot/\(name)")!) }
        i.select(g.options[0], in: g); try await check(i, "English", 3); try await shoot("subs-en")
        i.select(g.options[2], in: g); try await check(i, "SIGN", 3); try await shoot("subs-ja")
        i.select(g.options[1], in: g)
        i.seek(to: CMTime(seconds: 30, preferredTimescale: 600)) { print("DEMO moved: \($0)") }; try await check(i, "Français", 3)
        // The next episode starts with the subtitle chosen before.
        i.seek(to: CMTime(seconds: 58, preferredTimescale: 600)) { print("DEMO moved: \($0)") }
        try await wait(60, "next episode") { p.player?.currentItem !== i && (p.position ?? 100) > 2 && (p.position ?? 100) < 30 }
        let j = try XCTUnwrap(p.player?.currentItem), next = try await j.asset.loadMediaSelectionGroup(for: .legible)
        XCTAssertEqual(j.currentMediaSelection.selectedMediaOption(in: try XCTUnwrap(next))?.extendedLanguageTag, "fr")
        try await check(j, "Français", 2)
    }

    /// "Watch" on a page of the guide: the page is still closing when the player wants to come up, longer than usual on a busy phone.
    func testPlayerComesAfterASheet() async throws {
        let p = Playback.shared, root = try XCTUnwrap(Playback.top()), window = try XCTUnwrap(root.view.window)
        func sheet() async throws -> UIViewController {
            let s = UIViewController(); s.view.backgroundColor = .darkGray
            root.present(s, animated: false); try await wait(10, "sheet") { s.viewIfLoaded?.window != nil && !s.isBeingPresented }
            window.layer.speed = 0.15 // closing takes several seconds
            s.dismiss(animated: true)
            try await Task.sleep(nanoseconds: 500_000_000) // as the guide does
            return s
        }
        // As it was: a player put on the closing page.
        let s1 = try await sheet(), old = AVPlayerViewController()
        var c: UIViewController = root; while let n = c.presentedViewController { c = n }
        print("DEMO the page is closing: \(s1.isBeingDismissed), on top is the page: \(c === s1)")
        c.present(old, animated: true)
        try await Task.sleep(nanoseconds: 1_000_000_000); window.layer.speed = 1; try await Task.sleep(nanoseconds: 5_000_000_000)
        print("DEMO the old way: player on screen \(old.viewIfLoaded?.window != nil)")
        root.dismiss(animated: false); try await Task.sleep(nanoseconds: 1_000_000_000)
        // As it is now.
        for name in ["first", "again"] {
            _ = try await sheet()
            p.play(film("plain.mp4"))
            try await Task.sleep(nanoseconds: 1_000_000_000); window.layer.speed = 1
            try await wait(12, "player \(name)") { (Playback.top() as? AVPlayerViewController)?.viewIfLoaded?.window != nil }
            try await wait(40, "plays \(name)") { (p.position ?? 0) > 1 }
            XCTAssertTrue(Playback.top() is AVPlayerViewController, name); print("DEMO the new way, \(name): on screen and playing")
            p.stop(); try await wait(10, "gone \(name)") { !(Playback.top() is AVPlayerViewController) }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// The way a live channel takes to a TV: over the Wi-Fi address of this phone, from a server that only talks to the app.
    func testLiveThroughThePhone() async throws {
        let p = Playable(url: URL(string: "http://127.0.0.1:8099/live/me/secret/7.m3u8")!, title: "7", source: UUID(), entry: Entry(id: "l:7", kind: .live, title: "7", group: "g"))
        // By itself, the way a TV asks: turned away.
        var tv = URLRequest(url: p.url); tv.setValue("AppleCoreMedia/1.0", forHTTPHeaderField: "User-Agent")
        let (_, bare) = try await URLSession.shared.data(for: tv)
        XCTAssertEqual((bare as? HTTPURLResponse)?.statusCode, 407)
        let r = Playback.relay(p)
        FilmServer.shared.live = r
        defer { FilmServer.shared.stop() }
        let base: String? = await withCheckedContinuation { c in FilmServer.shared.start(forTV: true) { c.resume(returning: $0) } }
        let b = try XCTUnwrap(base); print("DEMO live over \(b.contains("127.0.0.1") ? "this device only" : "Wi-Fi")")
        let item = AVPlayerItem(url: URL(string: "\(b)/hls/\(r.id)/\(LiveRelay.first)")!), player = AVPlayer(playerItem: item)
        player.play()
        let asked = Date()
        try await wait(40, "live") { item.status == .failed || (item.status == .readyToPlay && player.currentTime().seconds > 0 && player.timeControlStatus == .playing) }
        let at = player.currentTime().seconds
        try await wait(20, "live goes on") { player.currentTime().seconds > at + 6 }
        print("DEMO live plays after \(Date().timeIntervalSince(asked)) s, \(item.presentationSize), \(Playback.reason(item)), server \(r.trouble)")
        XCTAssertEqual(item.status, .readyToPlay)
        player.pause()
        // and on the phone itself, in the app
        Playback.shared.play(p)
        try await wait(40, "live on the phone") { (Playback.shared.position ?? 0) > 0 }
        Playback.shared.stop()
        try await Task.sleep(nanoseconds: 1_500_000_000)
    }

    func testDemo() async throws {
        let m = AppModel()
        m.sources.forEach(m.remove)
        defer { m.sources.forEach(m.remove) } // the walk through the screens starts from nothing
        try await m.add(Source(name: "Free films", place: .demo))
        try await wait(10, "demo") { !m.shelves.empty }
        XCTAssertEqual(m.shelves.groups[.movie]?.count, 1); XCTAssertEqual(m.shelves.groups[.live]?.count, 1)
        for e in m.shelves.byID.values {
            var r = URLRequest(url: try XCTUnwrap(m.playable(e)?.url)); r.setValue("bytes=0-99", forHTTPHeaderField: "Range")
            r.timeoutInterval = 20
            // Only told, not failed: links.yml checks the addresses, and a slow website says nothing about the app.
            do {
                let (_, a) = try await URLSession.shared.data(for: r)
                print("DEMO \(e.title): \((a as? HTTPURLResponse)?.statusCode ?? 0)")
            } catch { print("DEMO \(e.title): \(error.localizedDescription)") }
        }
        let film = try XCTUnwrap(m.shelves.byID.values.first { $0.kind == .movie })
        m.toggleFavourite(film); XCTAssertEqual(m.favourites([.movie]).count, 1)
        m.toggleLock(m.allGroups[0])
        try await wait(5, "lock") { m.shelves.byID[film.id] == nil }
        m.sources.forEach(m.remove); XCTAssertTrue(m.sources.isEmpty); XCTAssertEqual(m.history, History())
    }

    func testBuyAndDevices() async throws {
        var last = Date()
        func step(_ s: String) { print("DEMO \(s): \(String(format: "%.2f", Date().timeIntervalSince(last))) s"); last = Date() }
        // Does the screen ever stand still meanwhile?
        final class Beat: NSObject { var tick = Date(), worst = 0.0; @objc func hit() { worst = max(worst, Date().timeIntervalSince(tick)); tick = Date() } }
        let beat = Beat(), timer = Timer.scheduledTimer(timeInterval: 0.05, target: beat, selector: #selector(Beat.hit), userInfo: nil, repeats: true)
        defer { timer.invalidate(); print("DEMO longest standstill: \(String(format: "%.2f", beat.worst)) s") }
        let shop = try SKTestSession(configurationFileNamed: "Sofalark")
        shop.resetToDefaultState(); shop.disableDialogs = true; shop.clearTransactions(); step("test shop")
        let pro = Pro(); step("start")
        pro.devices.forEach(pro.remove); UserDefaults.standard.set(false, forKey: "seat.removed")
        await pro.refresh(); step("look for a purchase"); XCTAssertFalse(pro.bought); XCTAssertFalse(pro.owned)
        await pro.load(); step("load the price"); print("DEMO price \(pro.product?.displayPrice ?? "no product")")
        print("DEMO screens \(pro.price(of: 1) ?? "no product"), three \(pro.price(of: 3) ?? "")"); XCTAssertNotNil(pro.price(of: 3))
        if case .success(.verified(let t)) = try await XCTUnwrap(pro.screen).purchase(options: [.quantity(3)]) { XCTAssertEqual(t.purchasedQuantity, 3); XCTAssertEqual(t.productType, .consumable); await t.finish() } else { XCTFail("screens") }
        step("three screens")
        await pro.buy(); step("buy")
        try await wait(15, "buying") { pro.owned }
        print("DEMO devices \(pro.devices.map(\.name))")
        XCTAssertEqual(pro.devices.map(\.id), [pro.me])
        pro.remove(try XCTUnwrap(pro.devices.first)); XCTAssertFalse(pro.owned); XCTAssertTrue(pro.bought)
        step("remove"); await pro.refresh(); step("look again"); XCTAssertFalse(pro.owned, "came back by itself")
        pro.useHere(); XCTAssertTrue(pro.owned)
        shop.clearTransactions(); UserDefaults.standard.set(false, forKey: "pro") // the walks through the screens start without Pro
    }

    func testKeychain() {
        Keychain.set("t", "a"); XCTAssertEqual(Keychain.get("t"), "a"); Keychain.set("t", nil); XCTAssertNil(Keychain.get("t"))
    }
}
