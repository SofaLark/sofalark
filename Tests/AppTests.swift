import AVFoundation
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
        for name in ["h264_ac3.mkv", "h265_eac3.mkv", "h264_aac.mkv", "h264_dts.mkv", "h264_opus.mkv", "plain.mp4"] {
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

    /// Collects what the player would write on the screen, and when.
    private final class Reader: NSObject, AVPlayerItemLegibleOutputPushDelegate {
        var seen: [(text: String, at: Double)] = []
        func legibleOutput(_ o: AVPlayerItemLegibleOutput, didOutputAttributedStrings s: [NSAttributedString], nativeSampleBuffers: [Any], forItemTime t: CMTime) {
            s.forEach { seen.append(($0.string, t.seconds)) }
        }
    }
    func testSubtitles() async throws {
        let p = Playback.shared
        p.play(film("h264_subs.mkv"), from: 20, then: [film("h264_subs2.mkv")])
        defer { p.stop() }
        try await wait(60, "film with subtitles") { (p.position ?? 0) > 21 }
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
        func shoot(_ name: String) async throws { _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8099/shoot/\(name)")!) }
        i.select(g.options[0], in: g); try await check(i, "English", 3); try await shoot("subs-en")
        i.select(g.options[2], in: g); try await check(i, "SIGN", 3); try await shoot("subs-ja")
        i.select(g.options[1], in: g)
        await i.seek(to: CMTime(seconds: 45, preferredTimescale: 600)); try await check(i, "Français", 3)
        // The next episode starts with the subtitle chosen before.
        await i.seek(to: CMTime(seconds: 58, preferredTimescale: 600))
        try await wait(60, "next episode") { p.player?.currentItem !== i && (p.position ?? 100) > 2 && (p.position ?? 100) < 30 }
        let j = try XCTUnwrap(p.player?.currentItem), next = try await j.asset.loadMediaSelectionGroup(for: .legible)
        XCTAssertEqual(j.currentMediaSelection.selectedMediaOption(in: try XCTUnwrap(next))?.extendedLanguageTag, "fr")
        try await check(j, "Français", 2)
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
        await pro.buy(); step("buy")
        try await wait(15, "buying") { pro.owned }
        print("DEMO devices \(pro.devices.map(\.name))")
        XCTAssertEqual(pro.devices.map(\.id), [pro.me])
        pro.remove(try XCTUnwrap(pro.devices.first)); XCTAssertFalse(pro.owned); XCTAssertTrue(pro.bought)
        step("remove"); await pro.refresh(); step("look again"); XCTAssertFalse(pro.owned, "came back by itself")
        pro.useHere(); XCTAssertTrue(pro.owned)
        shop.clearTransactions()
    }

    func testKeychain() {
        Keychain.set("t", "a"); XCTAssertEqual(Keychain.get("t"), "a"); Keychain.set("t", nil); XCTAssertNil(Keychain.get("t"))
    }
}
