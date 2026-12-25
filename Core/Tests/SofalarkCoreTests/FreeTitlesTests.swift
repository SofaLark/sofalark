import XCTest
@testable import SofalarkCore

final class FreeTitlesTests: XCTestCase {
    private func film(_ t: String, _ y: String? = nil) -> Entry { Entry(id: "m:\(t.count)", kind: .movie, title: t, group: "g", year: y) }
    private func part(_ n: Int, _ s: Int = 1) -> Episode { Episode(id: "\(s)-\(n)", season: s, number: n, title: "x") }

    func testMovies() {
        var f = FreeTitles(); let a = film("Night Train", "1959"), b = film("Road"), c = film("Snow")
        XCTAssertTrue(f.allows(a)); f.watched(a, at: 179, of: 6000); XCTAssertEqual(f.left(.movie), 2) // opened by mistake
        f.watched(a, at: 180, of: 6000); f.watched(a, at: 5900, of: 6000); XCTAssertEqual(f.left(.movie), 1)
        f.watched(b, at: 30, of: 60); f.watched(b, at: 0, of: 0); XCTAssertEqual(f.left(.movie), 0)
        XCTAssertFalse(f.allows(c)); XCTAssertTrue(f.allows(a)); XCTAssertTrue(f.allows(b))
        XCTAssertFalse(f.allows(film("Night Train", "2020"))) // another film with the same name
        XCTAssertEqual(f.left(.series), 3)
        var again = a; again.id = "m:999"; again.group = "other"; XCTAssertTrue(f.allows(again)) // the source was added again
        XCTAssertEqual(FreeTitles(f.text), f); XCTAssertFalse(f.text.lowercased().contains("night"))
        XCTAssertEqual(FreeTitles("").left(.movie), 2)
    }
    func testEpisodes() {
        var f = FreeTitles(); let s = Entry(id: "s:1", kind: .series, title: "The Long Road", group: "g")
        for n in 1...3 { XCTAssertTrue(f.allows(s, part(n))); f.watched(s, part(n), at: 1500, of: 1600) }
        XCTAssertFalse(f.allows(s, part(4))); XCTAssertFalse(f.allows(s, part(1, 2))); XCTAssertTrue(f.allows(s, part(2)))
        XCTAssertEqual(f.left(.movie), 2)
    }
    func testLive() {
        var f = FreeTitles(); let l = Entry(id: "l:1", kind: .live, title: "One", group: "g")
        for _ in 0..<9 { f.watched(l, at: 5000, of: 6000) }
        XCTAssertTrue(f.allows(l)); XCTAssertEqual(f.text, "")
    }
}
