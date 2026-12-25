import Foundation

/// The subtitles inside an .mkv film, as Apple's player wants them: WebVTT, in pieces as long as the film's.
/// Pure text work. What the file says comes from mkvhls.c; the player asks through MkvStream.
public struct SubtitleTrack: Sendable, Equatable {
    public enum Style: Sendable { case plain, ass, vtt }
    public var name: String, language: String, forced: Bool, hearing: Bool, style: Style
    /// For ASS: the styles that stand at the top or in the middle, and how high the picture is in its own measure.
    var places: [String: Int] = [:], height = 288.0
    /// Where in a line of "Dialogue" the style's name is. SSA and ASS agree on it.
    static let styleField = 2

    public init(codec: String, language: String, name: String, forced: Bool, hearing: Bool, setup: Data) {
        let n = name.lowercased()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.language = Self.tag(language)
        self.forced = forced || n == "forced" || n.contains("(forced)") || n.contains("[forced]") || n.hasSuffix(" forced")
        self.hearing = hearing || n.contains("sdh") || n.contains("hearing impaired") || n == "cc" || n.hasSuffix(" cc") || n.contains("(cc)") || n.contains("[cc]")
        style = codec.hasSuffix("ASS") || codec.hasSuffix("SSA") ? .ass : codec.hasSuffix("WEBVTT") ? .vtt : .plain
        if style == .ass { readStyles(Subtitles.text(setup), old: codec.hasSuffix("SSA")) }
    }

    private mutating func readStyles(_ s: String, old: Bool) {
        var format: [String] = []
        for raw in s.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard let c = l.firstIndex(of: ":") else { continue }
            let key = l[..<c].lowercased(), rest = l[l.index(after: c)...]
            if key == "playresy", let h = Double(rest.trimmingCharacters(in: .whitespaces)), h > 0 { height = h }
            if key == "format", format.isEmpty { format = rest.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
            if key == "style", let a = format.firstIndex(of: "alignment"), let n = format.firstIndex(of: "name") {
                let f = rest.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard f.count > max(a, n), let v = Int(f[a]) else { continue }
                let p = old ? Self.oldPlace(v) : v
                if p > 3 { places[f[n]] = p }
            }
        }
    }
    /// SSA counts 1-3 bottom, 5-7 top, 9-11 middle; ASS counts like a number pad.
    static func oldPlace(_ v: Int) -> Int { v >= 9 ? v - 5 : v >= 5 ? v + 2 : v }

    /// "eng", "fre", "pt-BR" as the player wants them: "en", "fr", "pt-BR". Empty: not known.
    public static func tag(_ s: String) -> String {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let first = parts.first?.lowercased(), !["und", "mul", "zxx", "mis", "qaa"].contains(first), first.allSatisfy({ $0.isASCII && $0.isLetter }), (2...3).contains(first.count) else { return "" }
        return ([short[first] ?? first] + parts.dropFirst()).joined(separator: "-")
    }
    private static let short: [String: String] = {
        var d: [String: String] = [:]
        for p in ("eng en,fre fr,fra fr,ger de,deu de,spa es,ita it,por pt,dut nl,nld nl,swe sv,nor no,nob nb,nno nn,dan da,fin fi,ice is,isl is,pol pl,cze cs,ces cs,slo sk,slk sk,hun hu,rum ro,ron ro,"
                  + "bul bg,gre el,ell el,tur tr,rus ru,ukr uk,srp sr,scr hr,hrv hr,bos bs,slv sl,mac mk,mkd mk,alb sq,sqi sq,est et,lav lv,lit lt,ara ar,heb he,per fa,fas fa,urd ur,hin hi,ben bn,tam ta,"
                  + "tel te,mal ml,kan kn,mar mr,guj gu,pan pa,tha th,vie vi,ind id,may ms,msa ms,jpn ja,kor ko,chi zh,zho zh,cat ca,baq eu,eus eu,glg gl,gle ga,wel cy,cym cy,arm hy,hye hy,geo ka,kat ka,"
                  + "bur my,mya my,khm km,lao lo,sin si,nep ne,mon mn,kaz kk,aze az,uzb uz,swa sw,afr af,lat la,bel be,mlt mt,yid yi,som so,amh am,tgl tl").split(separator: ",") {
            let x = p.split(separator: " "); d[String(x[0])] = String(x[1])
        }
        return d
    }()

    /// What the menu shows when the player doesn't make up a name itself.
    func label(_ number: Int) -> String {
        let known = language.isEmpty ? nil : Locale(identifier: "en").localizedString(forIdentifier: language)
        guard !name.isEmpty else { return (known ?? "Subtitles \(number)") + (forced ? " (forced)" : hearing ? " (SDH)" : "") }
        guard let k = known, !name.lowercased().contains(k.lowercased()) else { return name }
        return "\(k): \(name)"
    }
}

public struct SubtitleLine: Sendable, Equatable {
    public var start: Double, end: Double, text: String
    /// 1 bottom, 2 middle, 3 top.
    public var row = 1
    /// The file doesn't say how long it stays: until the next one at most.
    public var guessed = false
    public init(start: Double, end: Double, text: String, row: Int = 1) { self.start = start; self.end = end; self.text = text; self.row = row }
}

public enum Subtitles {
    /// Old files aren't always UTF-8.
    static func text(_ d: Data) -> String { String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self) }

    /// One subtitle as it lies in the film. nil: nothing to read in it (a drawing, an empty line).
    public static func line(_ data: Data, _ t: SubtitleTrack, start: Double, seconds: Double) -> SubtitleLine? {
        var s = text(data).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\0", with: "")
        var row = 1
        if t.style == .ass { // ReadOrder, Layer, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            let f = s.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
            guard f.count == 9 else { return nil }
            if let p = t.places[f[SubtitleTrack.styleField].trimmingCharacters(in: .whitespaces)] { row = rowOf(p) }
            s = String(f[8])
        }
        let out: String
        if t.style == .vtt { out = tidy(s) } else {
            guard let c = codes(s, height: t.height, ass: t.style == .ass) else { return nil }
            if let r = c.row { row = r }
            out = tidy(c.text)
        }
        guard out.contains(where: { !$0.isWhitespace }) else { return nil }
        // Nothing said about its length: about as long as it takes to read, until the next one at most (see `piece`).
        var l = SubtitleLine(start: start, end: start + (seconds > 0 ? seconds : max(2, min(6, Double(out.count) * 0.07))), text: out, row: row)
        l.guessed = seconds <= 0
        return l
    }
    private static func rowOf(_ pad: Int) -> Int { pad >= 7 ? 3 : pad >= 4 ? 2 : 1 }

    /// Takes "{\\an8\\i1}" and "<font color=...>" out; italics, bold and underline stay. nil: a drawing.
    private static func codes(_ s: String, height: Double, ass: Bool) -> (text: String, row: Int?)? {
        var out = "", open: [Character] = [], row: Int?, drawing = false
        func set(_ c: Character, _ on: Bool) {
            if on, !open.contains(c) { open.append(c); out += "<\(c)>" }
            if !on, let i = open.lastIndex(of: c) { // tags have to be nested
                let inner = open[(i + 1)...]
                out += inner.reversed().map { "</\($0)>" }.joined() + "</\(c)>" + inner.map { "<\($0)>" }.joined()
                open.remove(at: i)
            }
        }
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "{", let e = s[i...].firstIndex(of: "}"), ass || s[s.index(after: i)...].hasPrefix("\\") {
                for tag in s[s.index(after: i)..<e].split(separator: "\\") {
                    let t = tag.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("an"), let p = Int(t.dropFirst(2)) { if row == nil { row = rowOf(p) } }
                    else if t.hasPrefix("a"), let p = Int(t.dropFirst(1)) { if row == nil { row = rowOf(SubtitleTrack.oldPlace(p)) } }
                    else if t.hasPrefix("pos(") || t.hasPrefix("move(") {
                        let n = t.drop { $0 != "(" }.dropFirst().split(whereSeparator: { ",)".contains($0) }).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if n.count >= 2 { row = n[1] < height * 0.4 ? 3 : n[1] < height * 0.65 ? 2 : 1 }
                    }
                    else if t.hasPrefix("p"), let n = Int(t.dropFirst(1)) { drawing = n > 0 }
                    else if t == "r" || t.hasPrefix("r") && !t.contains("(") { for x in open.reversed() { set(x, false) } }
                    else if let f = t.first, "ibu".contains(f), let n = Int(t.dropFirst(1)) { set(f, f == "b" ? n == 1 || n >= 600 : n == 1) }
                }
                i = s.index(after: e); continue
            }
            if c == "<", !ass, let e = s[i...].firstIndex(of: ">") {
                let tag = s[s.index(after: i)..<e].lowercased(), name = tag.drop { $0 == "/" }.prefix { $0.isLetter }
                if name.count == 1, let f = name.first, "ibu".contains(f) { set(f, !tag.hasPrefix("/")); i = s.index(after: e); continue }
                if ["font", "span", "c", "v", "s"].contains(String(name)) { i = s.index(after: e); continue }
            }
            if ass, c == "\\", let n = s.index(i, offsetBy: 1, limitedBy: s.index(before: s.endIndex)) {
                if s[n] == "N" || s[n] == "n" { if !drawing { out += "\n" }; i = s.index(after: n); continue }
                if s[n] == "h" { if !drawing { out += "\u{a0}" }; i = s.index(after: n); continue }
            }
            if !drawing { out += c == "&" ? "&amp;" : c == "<" ? "&lt;" : c == ">" ? "&gt;" : String(c) }
            i = s.index(after: i)
        }
        for x in open.reversed() { set(x, false) }
        // "&amp;" that was written that way in the file already
        for e in ["amp", "lt", "gt", "nbsp", "quot", "#39"] { out = out.replacingOccurrences(of: "&amp;\(e);", with: e == "quot" ? "\"" : e == "#39" ? "'" : "&\(e);") }
        return drawing && !out.contains(where: { !$0.isWhitespace }) ? nil : (out, row)
    }
    /// An empty line would end the cue, and an arrow would start one.
    private static func tidy(_ s: String) -> String {
        s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n").replacingOccurrences(of: "-->", with: "→")
    }

    // MARK: files for the player

    /// The film with its subtitles to choose from. `film`: its own playlist. `start`: where to begin.
    public static func master(_ tracks: [SubtitleTrack], film: String, bitrate: Int, start: Double) -> String {
        var s = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        if start > 1 { s += "#EXT-X-START:TIME-OFFSET=\(two(start)),PRECISE=YES\n" }
        var used: Set<String> = []
        for (i, t) in tracks.enumerated() {
            var name = t.label(i + 1).replacingOccurrences(of: "\"", with: "'").filter { !$0.isNewline }
            if used.contains(name) { var n = 2; while used.contains("\(name) \(n)") { n += 1 }; name += " \(n)" }
            used.insert(name)
            s += "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"subs\",NAME=\"\(name)\"" + (t.language.isEmpty ? "" : ",LANGUAGE=\"\(t.language)\"")
                // AUTOSELECT=YES makes the player turn them on by itself when it doesn't know the language of the sound.
                + ",DEFAULT=NO,AUTOSELECT=\(t.forced ? "YES" : "NO"),FORCED=\(t.forced ? "YES" : "NO")"
                + (t.hearing ? ",CHARACTERISTICS=\"public.accessibility.transcribes-spoken-dialog,public.accessibility.describes-music-and-sound\"" : "")
                + ",URI=\"sub-\(i).m3u8\"\n"
        }
        return s + "#EXT-X-STREAM-INF:BANDWIDTH=\(max(bitrate, 100_000)),SUBTITLES=\"subs\",CLOSED-CAPTIONS=NONE\n\(film)\n"
    }
    /// The pieces of one subtitle, cut like the film's.
    public static func playlist(_ track: Int, film: String) -> String {
        film.split(separator: "\n").filter { !$0.hasPrefix("#EXT-X-MAP") && !$0.hasPrefix("#EXT-X-INDEPENDENT") }
            .map { $0.hasPrefix("seg-") ? "sub-\(track)-" + $0.dropFirst(4).prefix { $0 != "." } + ".vtt" : String($0) }.joined(separator: "\n") + "\n"
    }

    /// One piece: `lines` are those that lie in it, `before` those of the pieces before it, some of which are still on screen.
    /// The pictures' clock runs one second ahead of the film's (TIME_OFFSET_NS in mkvhls.c).
    public static func piece(_ lines: [SubtitleLine], before: [SubtitleLine], from: Double) -> Data {
        var all = (before + lines).sorted { ($0.start, $0.row, $0.text) < ($1.start, $1.row, $1.text) }
        for i in all.indices where all[i].guessed { if let n = all[(i + 1)...].first(where: { $0.start > all[i].start }) { all[i].end = min(all[i].end, n.start) } }
        // Moving signs are written as a new line for every picture: one line that stays is enough.
        var kept: [SubtitleLine] = [], last: [String: Int] = [:]
        for l in all {
            if let k = last["\(l.row)" + l.text], l.start <= kept[k].end + 0.05 { kept[k].end = max(kept[k].end, l.end); continue }
            last["\(l.row)" + l.text] = kept.count; kept.append(l)
        }
        all = kept.filter { $0.end > from + 0.001 || $0.start >= from }
        var s = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:90000,LOCAL:00:00:00.000\n\n"
        for l in all { s += "\(clock(l.start)) --> \(clock(l.end))" + (l.row == 3 ? " line:5%" : l.row == 2 ? " line:45%" : "") + "\n\(l.text)\n\n" }
        return Data(s.utf8)
    }
    private static func two(_ d: Double) -> String { String(Int(d)) + "." + String(100 + Int(d * 100) % 100).dropFirst() }
    static func clock(_ d: Double) -> String {
        let ms = Int((max(0, d) * 1000).rounded()), p = { (n: Int, w: Int) in String(repeating: "0", count: max(0, w - String(n).count)) + String(n) }
        return "\(p(ms / 3_600_000, 2)):\(p(ms / 60_000 % 60, 2)):\(p(ms / 1000 % 60, 2)).\(p(ms % 1000, 3))"
    }
}

/// Hands out the pieces of the subtitles. They come out of the film while its pieces are made, so whoever asks first waits:
/// reading ahead for them would cost a second connection, which many servers refuse.
public final class SubtitleDesk: @unchecked Sendable {
    public typealias Answer = (Data?) -> Void
    public let tracks: [SubtitleTrack]
    private let lock = NSLock()
    private var starts: [Int: Double] = [:]
    private var lines: [Int: [Int: [SubtitleLine]]] = [:] // piece, track
    private var asked: [(track: Int, piece: Int, done: Answer)] = []
    private var closed = false
    public init(_ t: [SubtitleTrack]) { tracks = t }

    /// Pieces somebody waits for.
    public var waiting: Set<Int> { lock.lock(); defer { lock.unlock() }; return Set(asked.map(\.piece)) }

    public func ask(track: Int, piece: Int, done: @escaping Answer) {
        lock.lock()
        guard !closed, tracks.indices.contains(track) else { lock.unlock(); done(nil); return }
        guard let d = make(track, piece) else { asked.append((track, piece, done)); lock.unlock(); return }
        lock.unlock()
        done(d)
    }
    public func made(piece: Int, start: Double, lines new: [(Int, SubtitleLine)]) {
        lock.lock()
        starts[piece] = start
        lines[piece] = Dictionary(grouping: new, by: { $0.0 }).mapValues { $0.map { $0.1 } }
        let ready = asked.filter { $0.piece == piece }
        asked.removeAll { $0.piece == piece }
        let out = ready.map { ($0.done, make($0.track, piece)) }
        lock.unlock()
        out.forEach { $0.0($0.1) }
    }
    /// Nobody will make this piece: don't let the player wait for it.
    public func giveUp(piece: Int) {
        lock.lock()
        let gone = asked.filter { $0.piece == piece }
        asked.removeAll { $0.piece == piece }
        lock.unlock()
        gone.forEach { $0.done(nil) }
    }
    public func close() {
        lock.lock(); closed = true
        let left = asked; asked = []; lines = [:]
        lock.unlock()
        left.forEach { $0.done(nil) }
    }
    private func make(_ track: Int, _ piece: Int) -> Data? { // lock is held
        guard let from = starts[piece] else { return nil }
        // A line can stay on screen past the end of its piece; ten pieces are a minute or more.
        let before = ((piece - 10)..<piece).flatMap { lines[$0]?[track] ?? [] }.filter { $0.end > from }
        return Subtitles.piece(lines[piece]?[track] ?? [], before: before, from: from)
    }
}
