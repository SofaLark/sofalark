import XCTest
@testable import SofalarkCore

final class SubtitleTests: XCTestCase {
    private func track(_ codec: String = "S_TEXT/UTF8", _ lang: String = "eng", _ name: String = "", setup: String = "") -> SubtitleTrack {
        SubtitleTrack(codec: codec, language: lang, name: name, forced: false, hearing: false, setup: Data(setup.utf8))
    }
    private func plain(_ s: String) -> SubtitleLine? { Subtitles.line(Data(s.utf8), track(), start: 1, seconds: 2) }
    private let styles = "[Script Info]\nPlayResY: 720\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, Alignment, MarginL\nStyle: Default,Arial,20,&H00FFFFFF,2,10\nStyle: Sign,Arial,20,&H00FFFFFF,8,10\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
    private func ass(_ text: String, style: String = "Default") -> SubtitleLine? { Subtitles.line(Data("5,0,\(style),,0,0,0,,\(text)".utf8), track("S_TEXT/ASS", setup: styles), start: 1, seconds: 2) }

    func testPlain() {
        XCTAssertEqual(plain("Hello,\r\n<i>world</i>")?.text, "Hello,\n<i>world</i>")
        XCTAssertEqual(plain("<font color=\"#ffff00\">Tom & Jerry</font> < 3 {really}")?.text, "Tom &amp; Jerry &lt; 3 {really}")
        XCTAssertEqual(plain("<I>open <b>both</I> bold")?.text, "<i>open <b>both</b></i><b> bold</b>")
        XCTAssertEqual(plain("{\\an8}At the top")?.row, 3); XCTAssertEqual(plain("{\\an8}At the top")?.text, "At the top")
        XCTAssertEqual(plain("one\n\n\ntwo --> three &amp; four")?.text, "one\ntwo --&gt; three &amp; four")
        XCTAssertNil(plain(" \n ")); XCTAssertNil(plain("<i></i>".replacingOccurrences(of: "i", with: "font")))
        XCTAssertEqual(Subtitles.line(Data([0x63, 0x61, 0x66, 0xE9]), track(), start: 0, seconds: 1)?.text, "café")
        for s in ["<", "{", "{\\", "\\", "<i", "</", "<>", "{}", "<i>", "}", "{\\an}"] { _ = plain(s); _ = ass(s) } // no crash
        XCTAssertEqual(plain("a <3 b> c")?.text, "a &lt;3 b&gt; c")
    }
    func testAss() {
        XCTAssertEqual(ass("Hi, there\\Nyou\\hthere"), SubtitleLine(start: 1, end: 3, text: "Hi, there\nyou\u{a0}there"))
        XCTAssertEqual(ass("{\\i1}Thinking{\\i0} aloud {\\b700}loud{\\r} quiet{a comment}")?.text, "<i>Thinking</i> aloud <b>loud</b> quiet")
        XCTAssertEqual(ass("TOWN HALL", style: "Sign")?.row, 3); XCTAssertEqual(ass("{\\an5}mid")?.row, 2)
        XCTAssertEqual(ass("{\\pos(640,60)\\fs20}Up")?.row, 3); XCTAssertEqual(ass("{\\pos(640,700)}Down", style: "Sign")?.row, 1)
        XCTAssertNil(ass("{\\p1}m 0 0 l 100 0 100 100{\\p0}")); XCTAssertNil(Subtitles.line(Data("broken".utf8), track("S_TEXT/ASS"), start: 0, seconds: 1))
        XCTAssertEqual(SubtitleTrack.oldPlace(6), 8); XCTAssertEqual(SubtitleTrack.oldPlace(2), 2); XCTAssertEqual(SubtitleTrack.oldPlace(10), 5)
    }
    func testNames() {
        XCTAssertEqual(["eng", "fre", "pt-BR", "und", "", "en", "ger", "x!"].map(SubtitleTrack.tag), ["en", "fr", "pt-BR", "", "", "en", "de", ""])
        XCTAssertTrue(track("S_TEXT/UTF8", "eng", "English (SDH)").hearing); XCTAssertTrue(track("S_TEXT/UTF8", "eng", "Forced").forced); XCTAssertFalse(track("S_TEXT/UTF8", "eng", "Enforced rules").forced)
        let m = Subtitles.master([track(), track("S_TEXT/UTF8", "eng", "Say \"hi\""), track(), track("S_TEXT/UTF8", "und")], film: "index.m3u8", bitrate: 5_000_000, start: 90.055)
        XCTAssertTrue(m.contains("NAME=\"English\",LANGUAGE=\"en\"")); XCTAssertTrue(m.contains("NAME=\"English: Say 'hi'\"")); XCTAssertTrue(m.contains("NAME=\"English 2\"")); XCTAssertTrue(m.contains("NAME=\"Subtitles 4\",DEFAULT"))
        XCTAssertTrue(m.contains("TIME-OFFSET=90.05,")); XCTAssertTrue(m.hasSuffix("CLOSED-CAPTIONS=NONE\nindex.m3u8\n"))
        XCTAssertEqual(Subtitles.playlist(2, film: "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:6.0,\nseg-0.m4s\n#EXT-X-ENDLIST\n"), "#EXTM3U\n#EXTINF:6.0,\nsub-2-0.vtt\n#EXT-X-ENDLIST\n")
    }
    func testDesk() {
        let d = SubtitleDesk([track(), track()]); var got: [String: String] = [:]
        func ask(_ t: Int, _ p: Int) { d.ask(track: t, piece: p) { got["\(t)-\(p)"] = $0.map { String(decoding: $0, as: UTF8.self) } ?? "none" } }
        ask(0, 0); ask(1, 1); XCTAssertTrue(got.isEmpty); XCTAssertEqual(d.waiting, [0, 1])
        d.made(piece: 0, start: 0, lines: [(0, SubtitleLine(start: 1, end: 9, text: "long")), (1, SubtitleLine(start: 2, end: 3, text: "other"))])
        XCTAssertTrue(got["0-0"]!.contains("long")); XCTAssertFalse(got["0-0"]!.contains("other")); XCTAssertNil(got["1-1"])
        d.made(piece: 1, start: 6, lines: []); ask(0, 1)
        XCTAssertTrue(got["0-1"]!.contains("long")); XCTAssertFalse(got["1-1"]!.contains("other")); XCTAssertEqual(d.waiting, [])
        ask(5, 0); XCTAssertEqual(got["5-0"], "none"); ask(0, 7); d.close(); XCTAssertEqual(got["0-7"], "none"); ask(0, 0); XCTAssertEqual(got["0-0"], "none")
    }
    func testPieces() {
        var open = SubtitleLine(start: 1, end: 6, text: "no length"); open.guessed = true
        XCTAssertTrue(String(decoding: Subtitles.piece([open, SubtitleLine(start: 3, end: 4, text: "next")], before: [], from: 0), as: UTF8.self).contains("00:00:01.000 --> 00:00:03.000\nno length"))
        let a = SubtitleLine(start: 4, end: 8, text: "over the edge"), b = SubtitleLine(start: 1, end: 2, text: "gone"), c = SubtitleLine(start: 3661.5, end: 3662, text: "late", row: 3)
        let s = String(decoding: Subtitles.piece([c], before: [b, a], from: 6), as: UTF8.self)
        XCTAssertEqual(s, "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:90000,LOCAL:00:00:00.000\n\n00:00:04.000 --> 00:00:08.000\nover the edge\n\n01:01:01.500 --> 01:01:02.000 line:5%\nlate\n\n")
        let moving = (0..<50).map { SubtitleLine(start: 10 + Double($0) * 0.042, end: 10 + Double($0 + 1) * 0.042, text: "SIGN", row: 3) }
        XCTAssertEqual(String(decoding: Subtitles.piece(moving, before: [], from: 6), as: UTF8.self).components(separatedBy: "SIGN").count, 2)
    }
}

import MkvHLS
/// The whole way with a real film, as MkvStream does it: SUBS_FILM=film.mkv SUBS_OUT=folder. ffmpeg can play what comes out.
final class SubtitleFilmTests: XCTestCase {
    private final class Reader { let d: Data; init(_ d: Data) { self.d = d } }
    func testFilm() throws {
        let env = ProcessInfo.processInfo.environment
        guard let film = env["SUBS_FILM"], let out = env["SUBS_OUT"] else { throw XCTSkip("no film") }
        let r = Reader(try Data(contentsOf: URL(fileURLWithPath: film))), dir = URL(fileURLWithPath: out)
        var err = [CChar](repeating: 0, count: 256)
        let file = mkv_open({ c, off, buf, len in
            let d = Unmanaged<Reader>.fromOpaque(c!).takeUnretainedValue().d
            guard off < d.count else { return 0 }
            let n = min(Int(len), d.count - Int(off))
            d.copyBytes(to: buf!, from: Int(off)..<(Int(off) + n)); return Int64(n)
        }, Unmanaged.passUnretained(r).toOpaque(), "en,eng", &err, 256)
        let f = try XCTUnwrap(file, String(cString: err)); defer { mkv_close(f) }
        let tracks = (0..<mkv_sub_count(f)).map { n -> SubtitleTrack in
            let s = mkv_sub(f, n)
            return SubtitleTrack(codec: String(cString: s.codec), language: String(cString: s.lang), name: String(cString: s.name), forced: s.forced != 0, hearing: s.hearing != 0, setup: s.setup.map { Data(bytes: $0, count: s.setup_len) } ?? Data())
        }
        print("SUBS", tracks.map { "\($0.label(1)) [\($0.language)] \($0.style)" }, "pictures:", mkv_picture_subs(f))
        let desk = SubtitleDesk(tracks), count = Int(mkv_segment_count(f))
        for i in env["SUBS_JUMP"] == nil ? Array(0..<count) : Array((0..<count).reversed()) {
            var p: UnsafeMutablePointer<UInt8>?, n = 0
            XCTAssertEqual(mkv_segment(f, Int32(i), &p, &n), 0); try Data(bytes: p!, count: n).write(to: dir.appendingPathComponent("seg-\(i).m4s")); free(p)
            var l: UnsafePointer<MkvText>?; let c = Int(mkv_texts(f, &l))
            let all = UnsafeBufferPointer(start: l, count: c).compactMap { t in Subtitles.line(Data(bytes: t.text, count: t.len), tracks[Int(t.sub)], start: t.start, seconds: t.seconds).map { (Int(t.sub), $0) } }
            desk.made(piece: i, start: mkv_segment_start(f, Int32(i)), lines: all)
            for t in tracks.indices { desk.ask(track: t, piece: i) { try? $0!.write(to: dir.appendingPathComponent("sub-\(t)-\(i).vtt")) } }
        }
        var p: UnsafeMutablePointer<UInt8>?, n = 0
        XCTAssertEqual(mkv_init_segment(f, &p, &n), 0); try Data(bytes: p!, count: n).write(to: dir.appendingPathComponent("init.mp4")); free(p)
        var q: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(mkv_playlist(f, &q, &n), 0); let index = String(cString: q!); free(q)
        try Data(index.utf8).write(to: dir.appendingPathComponent("index.m3u8"))
        try Data(Subtitles.master(tracks, film: "index.m3u8", bitrate: 5_000_000, start: 0).utf8).write(to: dir.appendingPathComponent("film.m3u8"))
        for t in tracks.indices { try Data(Subtitles.playlist(t, film: index).utf8).write(to: dir.appendingPathComponent("sub-\(t).m3u8")) }
    }
}
