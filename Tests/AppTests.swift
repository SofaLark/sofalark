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
        for name in ["h264_ac3.mkv", "h265_eac3.mkv", "h264_aac.mkv", "plain.mp4"] {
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
