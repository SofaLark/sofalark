import AVKit
import MkvHLS
import SofalarkCore
import SwiftUI

/// One thing to play, with what follows it.
struct Playable: Equatable, Sendable {
    var url: URL
    var title: String
    var subtitle = ""
    var source: UUID
    var entry: Entry
    var episode: Episode?
    /// The same at the source's other server, when it has one.
    var other: URL?
    var live: Bool { entry.kind == .live }
    var ending: String { live ? "" : url.pathExtension.lowercased() }
}

/// Full-screen playback with Apple's player: starts where the viewer left off, goes on to the next episode, keeps playing on a TV
/// (AirPlay) or in a small window while the app is used for something else. Used on the main thread only.
final class Playback: NSObject, ObservableObject {
    static let shared = Playback()
    /// Playing with the full-screen player closed: the bar at the bottom shows this.
    @Published private(set) var inBar: Playable?
    @Published private(set) var paused = false
    @Published private(set) var device = ""

    /// Set by the app: where playback stopped (seconds, length).
    var onStopped: ((Playable, Double, Double) -> Void)?
    /// Whether the next episode may start by itself, and what to do when it may not.
    var allows: (Playable) -> Bool = { _ in true }
    var onRefused: ((Playable) -> Void)?
    /// It plays, from this address: the server there is the one that works.
    var onWorks: ((Playable) -> Void)?
    /// The list a live channel was chosen from, for the next one. `tune` makes one ready, `before` is the channel that was on before.
    var channels: [Entry] = []
    var tune: ((Entry) -> Playable?)?
    var before: ((Entry) -> Entry?)?
    var smallWindow = false // picture in picture, Pro

    private(set) var player: AVPlayer?
    private var controller: PlayerController?
    private var item: Playable?
    private var loaded: Playable?
    private var queue: [Playable] = []
    private var mkv: MkvStream?
    private var mkvForTV = false
    /// How a live channel gets to where it is watched, in the order they are tried when a TV is chosen.
    enum Way: Int { case here, relay, direct, refused }
    private var way = Way.here
    private var liveToTV = false
    private var refusals: [String] = []
    private var liveTries = 0
    private var from = 0.0
    /// The other server was tried for this one already. It gets another chance after a minute of playing.
    private var moved = false
    private var standstill: DispatchWorkItem?
    private var inWindow = false
    private var watch: NSKeyValueObservation?
    private var watches: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []

    static let agent = "Sofalark/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1")"

    func play(_ p: Playable, from seconds: Double = 0, then queue: [Playable] = []) {
        // A player that never came up, or went without a word, must not keep everything else from playing.
        if controller != nil, !inWindow, coming == nil, controller?.viewIfLoaded?.window == nil { NSLog("Sofalark: a player without a screen, let go of"); controller = nil }
        guard controller == nil || inWindow else { return }
        if MainActor.assumeIsolated({ // the TV goes on with what is chosen next
            guard let t = TVs.shared.tv else { return false }
            TVs.shared.play(p, on: t, from: seconds, then: queue); return true
        }) { return }
        report()
        if inWindow { inWindow = false; controller?.player = nil; controller = nil }
        self.queue = queue
        chosen = nil; choices = nil // another film: Apple's player decides by the phone's settings
        setUp()
        showFullScreen()
        open(p, from: seconds)
    }

    private func setUp() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard player == nil else { return }
        let p = AVPlayer()
        player = p
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.report()
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.routeChanged() }
            },
        ]
        watches = [
            p.observe(\.isExternalPlaybackActive) { [weak self] _, _ in DispatchQueue.main.async { self?.tvChanged() } },
            p.observe(\.timeControlStatus) { [weak self] _, _ in DispatchQueue.main.async { self?.refreshBar(); self?.lookAtServer(); self?.lookAtPace() } },
        ]
    }

    // MARK: full screen, small window, bar

    func showFullScreen() {
        guard controller == nil, let player = player else { return }
        inBar = nil
        let c = PlayerController()
        c.player = player
        c.modalPresentationStyle = .fullScreen
        c.allowsPictureInPicturePlayback = smallWindow
        c.canStartPictureInPictureAutomaticallyFromInline = smallWindow
        c.delegate = self
        c.onClose = { [weak self] in self?.closed() }
        c.onLeave = { [weak self] in self?.dismissForGood() }
        controller = c
        UIApplication.shared.isIdleTimerDisabled = true
        bring(c)
    }

    /// The player's screen on its way. It can't come up while a sheet is still closing: iOS then drops it without an error, and the
    /// channel would be heard behind the guide (clients, 2026-12-31). So it is tried until it is there.
    private var coming: Task<Void, Never>?
    private func bring(_ c: PlayerController) {
        coming?.cancel()
        coming = Task { @MainActor [weak self] in
            for n in 0..<80 { // eight seconds
                guard !Task.isCancelled, let self = self, self.controller === c else { return }
                if c.viewIfLoaded?.window != nil { self.coming = nil; if n > 1 { NSLog("Sofalark: the player's screen came after %d tries", n) }; return }
                if c.presentingViewController == nil, let t = Self.top(), Self.steady(t) { t.present(c, animated: true) }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled, let self = self, self.controller === c else { return }
            self.coming = nil
            guard UIApplication.shared.applicationState == .active, c.viewIfLoaded?.window == nil else { return }
            NSLog("Sofalark: the player's screen didn't come")
            self.stop() // rather nothing than only sound
        }
    }
    /// Whether something can come up on this screen right now.
    private static func steady(_ t: UIViewController) -> Bool {
        t.viewIfLoaded?.window != nil && !t.isBeingDismissed && !t.isBeingPresented && t.presentedViewController == nil && t.transitionCoordinator == nil
    }

    private func closed() {
        guard !inWindow else { return }
        guard let p = player else { controller = nil; return } // stopped meanwhile
        let keep = p.isExternalPlaybackActive && p.currentItem != nil && p.currentItem?.status != .failed
        let wasPlaying = p.timeControlStatus != .paused
        report()
        controller?.player = nil // the closing player screen must not pause what the TV shows
        controller = nil
        UIApplication.shared.isIdleTimerDisabled = false
        guard keep else { stop(); return }
        inBar = item
        if wasPlaying { p.play() }
        refreshBar()
    }

    /// Seconds into what is playing; nil until it plays.
    var position: Double? {
        guard let p = player, loaded != nil, p.currentItem?.status == .readyToPlay, p.timeControlStatus == .playing else { return nil }
        return p.currentTime().seconds
    }

    func toggle() {
        guard let p = player else { return }
        if p.timeControlStatus == .paused { p.play() } else { p.pause() }
    }

    func stop() {
        report()
        coming?.cancel(); coming = nil
        inBar = nil; inWindow = false
        standstill?.cancel(); standstill = nil
        holding?.cancel(); holding = nil; ahead.off()
        watch = nil; watches = []
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = nil
        if let o = jumps { NotificationCenter.default.removeObserver(o) }
        jumps = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        if let c = controller { // still on screen: it must not keep the next film from opening
            controller = nil
            c.onClose = nil
            c.presentingViewController?.dismiss(animated: true)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        player = nil; loaded = nil; item = nil; queue = []
        if let m = mkv { MkvHub.shared.remove(m); mkv = nil }
        FilmServer.shared.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func dismissForGood() {
        report()
        loaded = nil
        player?.replaceCurrentItem(with: nil)
        controller?.presentingViewController?.dismiss(animated: true)
    }

    private func refreshBar() {
        paused = player?.timeControlStatus == .paused
        if player?.timeControlStatus == .playing { controller?.hideLoading(); controller?.hideAhead() }
        device = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName ?? "your TV"
    }

    /// The TV was switched off while the app showed something else: don't go on, heard only, on the phone. (It also drops out
    /// for a moment between two films.)
    private func tvChanged() {
        refreshBar()
        guard inBar != nil, player?.isExternalPlaybackActive == false else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if let me = self, me.inBar != nil, me.player?.isExternalPlaybackActive == false { me.stop() }
        }
    }

    // MARK: opening

    private func open(_ p: Playable, from seconds: Double, moved: Bool = false) {
        item = p; from = seconds; self.moved = moved
        controller?.tools(live: p.live, channels: p.live && channels.count > 1 && channels.contains { $0.id == p.entry.id }, last: p.live && before?(p.entry) != nil, next: !queue.isEmpty)
        controller?.showLoading(p.title)
        if let m = mkv { MkvHub.shared.remove(m); mkv = nil }
        FilmServer.shared.live = nil
        let agent = p.entry.agent ?? Self.agent
        if p.ending == "mkv" {
            let m = MkvStream(url: p.url, agent: agent)
            mkv = m
            m.open { [weak self] problem in
                guard let self = self, self.mkv === m else { return }
                if let why = problem { if !self.move() { self.fail(why.message) }; return }
                MkvHub.shared.add(m)
                self.startMkv(m, p, from: seconds)
            }
            return
        }
        if ["avi", "wmv", "flv"].contains(p.ending) {
            fail("iPhones can't show .\(p.ending) videos. If your source has the same title as .mp4 or .mkv, that will play.")
            return
        }
        player?.allowsExternalPlayback = true
        if p.live { startLive(p); return }
        // Apple's player asks for a film in many small requests and would go through a slow redirect each time: follow it once.
        Redirect.follow(p.url, agent: agent) { [weak self] direct in
            guard let self = self, self.item == p, self.player != nil else { return }
            self.start(Self.make(direct ?? p.url, agent), p, from: seconds, fallback: direct == nil ? nil : p.url)
        }
    }

    private static func make(_ url: URL, _ agent: String) -> AVPlayerItem {
        AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: agent]))
    }

    private static var toTV: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay } }

    private func startMkv(_ m: MkvStream, _ p: Playable, from seconds: Double) {
        let tv = Self.toTV
        mkvForTV = tv
        FilmServer.shared.start(forTV: tv) { [weak self] base in
            guard let self = self, self.mkv === m else { return }
            guard let base = base else { self.fail("The film couldn't be prepared on this iPhone. Close the app and try again."); return }
            self.player?.allowsExternalPlayback = tv
            self.start(AVPlayerItem(url: m.playlistUrl(base: base, startAt: seconds)), p, from: seconds)
            if !m.silentCodec.isEmpty { self.controller?.note("This film's sound is \(m.silentCodec), which iPhones can't play. It runs without sound.") }
        }
    }

    // MARK: live channels

    static let liveSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 60
        return URLSession(configuration: c)
    }()
    static func relay(_ p: Playable) -> LiveRelay {
        LiveRelay(url: p.url, agent: p.entry.agent ?? agent) { r, done in
            liveSession.dataTask(with: r) { d, a, _ in done(d, a as? HTTPURLResponse) }.resume()
        }
    }

    /// From the beginning: on the phone, or on the TV that is chosen.
    private func startLive(_ p: Playable) {
        liveToTV = Self.toTV
        refusals = []; liveTries = 0
        // Only HLS can be handed on in pieces. Anything else the TV has to fetch by itself.
        let hls = p.url.path.lowercased().hasSuffix(".m3u8")
        go(!liveToTV ? .here : hls ? .relay : .direct, p)
    }

    private func go(_ w: Way, _ p: Playable) {
        way = w
        FilmServer.shared.live = nil
        let agent = p.entry.agent ?? Self.agent
        guard w == .relay else {
            // Not before the phone is ready to hand it on: a TV that is chosen meanwhile would fetch the channel by itself.
            player?.allowsExternalPlayback = w == .direct
            start(Self.make(p.url, agent), p, from: 0)
            if w == .direct { giveTime(p) }
            return
        }
        FilmServer.shared.start(forTV: true) { [weak self] base in
            guard let self = self, self.item == p, self.player != nil, self.way == .relay else { return }
            let r = Self.relay(p)
            guard let base = base, !base.contains("127.0.0.1"), let url = URL(string: "\(base)/hls/\(r.id)/\(LiveRelay.first)") else { self.go(.direct, p); return }
            FilmServer.shared.live = r
            self.player?.allowsExternalPlayback = true
            self.start(AVPlayerItem(url: url), p, from: 0)
            self.giveTime(p)
        }
    }

    /// Some TVs say nothing at all when they can't play something.
    private func giveTime(_ p: Playable) {
        let i = player?.currentItem, w = way
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, let i = i, self.player?.currentItem === i, self.item == p, self.way == w, i.status == .unknown else { return }
            self.liveFailed(p, "no answer")
        }
    }

    /// The next way, if there is one. False: nothing left to try.
    @discardableResult
    private func liveFailed(_ p: Playable, _ why: String) -> Bool {
        switch way {
        case .relay:
            refusals.append("1: \(why), \(FilmServer.shared.live?.story ?? "not started")")
            go(.direct, p)
        case .direct:
            refusals.append("2: \(why)")
            go(.refused, p)
            controller?.note("Your TV didn't take this channel, so it plays here. To see it on the TV, open Control Centre and use Screen Mirroring.\n\n(\(refusals.joined(separator: "; ")))", for: 15)
        case .here, .refused: // the server may still count the connection to the TV
            guard liveTries < 2 else { return false }
            liveTries += 1
            let w = way
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self, self.item == p, self.loaded == p, self.player != nil, self.way == w else { return }
                self.go(w, p)
            }
        }
        return true
    }

    private func routeChanged() {
        refreshBar()
        if let p = loaded, p.live {
            if Self.toTV != liveToTV { startLive(p) }
            return
        }
        guard let m = mkv, let p = loaded, let i = player?.currentItem, i.status == .readyToPlay, Self.toTV != mkvForTV else { return }
        let at = i.currentTime().seconds
        startMkv(m, p, from: at.isFinite ? at : 0)
    }

    // MARK: subtitles

    /// The subtitle somebody chose, for the next episode and for when the film moves to the TV: both start a new item.
    private struct Chosen { var name: String, language: String? }
    private var chosen: Chosen?
    private var choices: (item: AVPlayerItem, group: AVMediaSelectionGroup)?

    private func rememberSubtitle() {
        guard let c = choices, c.item === player?.currentItem else { return }
        let o = c.item.currentMediaSelection.selectedMediaOption(in: c.group)
        chosen = o.flatMap { $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) ? nil : Chosen(name: $0.displayName, language: $0.extendedLanguageTag) }
        choices = nil
    }
    private func offerSubtitles(_ i: AVPlayerItem) {
        Task { @MainActor [weak self] in
            guard let g = try? await i.asset.loadMediaSelectionGroup(for: .legible), let self = self, self.player?.currentItem === i else { return }
            self.choices = (i, g)
            guard let c = self.chosen else {
                // Somebody who has captions turned on in the phone's Accessibility settings gets them without asking.
                if UIAccessibility.isClosedCaptioningEnabled, i.currentMediaSelection.selectedMediaOption(in: g) == nil,
                   let o = AVMediaSelectionGroup.mediaSelectionOptions(from: g.options, filteredAndSortedAccordingToPreferredLanguages: Locale.preferredLanguages).first { i.select(o, in: g) }
                return
            }
            let full = g.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
            if let o = full.first(where: { $0.displayName == c.name && $0.extendedLanguageTag == c.language })
                ?? full.first(where: { c.language != nil && $0.extendedLanguageTag == c.language }) { i.select(o, in: g) }
        }
    }

    private func start(_ i: AVPlayerItem, _ p: Playable, from seconds: Double, fallback: URL? = nil) {
        guard let player = player, item == p else { return }
        rememberSubtitle()
        i.externalMetadata = [Self.meta(.commonIdentifierTitle, p.title), Self.meta(.iTunesMetadataTrackSubTitle, p.subtitle)]
        var ready = false
        watch = i.observe(\.status) { [weak self] i, _ in
            DispatchQueue.main.async {
                guard let self = self, self.player?.currentItem === i else { return }
                if i.status == .failed {
                    if let url = fallback { // the address behind the redirect ran out (a long pause): once more from the front
                        let at = ready ? i.currentTime().seconds : seconds
                        self.start(Self.make(url, p.entry.agent ?? Self.agent), p, from: at.isFinite ? at : seconds)
                        return
                    }
                    if !p.live || self.way == .here, self.move(at: ready ? i.currentTime().seconds : nil) { return }
                    if p.live, self.liveFailed(p, Self.reason(i)) { return }
                    self.fail((p.live ? "This channel isn't playing right now." : "This video couldn't be played.") + "\n\n" + Self.reason(i))
                } else if i.status == .readyToPlay, !ready {
                    ready = true
                    self.offerSubtitles(i)
                    Task { await Sound.chosen.choose(in: i) }
                    if p.live { Buffer.chosen.stayBehind(i) }
                    if seconds > 1, abs(i.currentTime().seconds - seconds) > 12 {
                        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { [weak self] _ in DispatchQueue.main.async { if self?.player?.currentItem === i { self?.begin(i, p) } } }
                    } else { self.begin(i, p) }
                }
            }
        }
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: i, queue: .main) { [weak self] _ in
            self?.finished()
        }
        holding?.cancel(); holding = nil; ahead.off()
        stalls = 0; toldSlow = nil; lastState = nil; lastJump = Date()
        if let o = jumps { NotificationCenter.default.removeObserver(o) }
        jumps = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: i, queue: .main) { [weak self] _ in self?.lastJump = Date() }
        loaded = p
        Buffer.chosen.apply(to: i, live: p.live)
        player.replaceCurrentItem(with: i)
    }

    private static func meta(_ id: AVMetadataIdentifier, _ s: String) -> AVMetadataItem {
        let m = AVMutableMetadataItem()
        m.identifier = id; m.value = s as NSString; m.extendedLanguageTag = "und"
        return m
    }

    // MARK: the source's other server

    /// Goes on from the same place at the other server. False: there is none, or it was tried.
    private func move(at seconds: Double? = nil) -> Bool {
        guard !moved, var p = item, let o = p.other, player != nil else { return false }
        NSLog("Sofalark: to the other server")
        p.other = p.url; p.url = o
        if inBar != nil { inBar = p }
        let at = seconds.flatMap { $0.isFinite ? $0 : nil } ?? from
        open(p, from: p.live ? 0 : at, moved: true)
        return true
    }
    /// Plays: that server works. Stands still for long: the other one may do better.
    private func lookAtServer() {
        standstill?.cancel(); standstill = nil
        guard let p = item, p.other != nil, let i = player?.currentItem, loaded == p else { return }
        let ready = i.status == .readyToPlay
        let w: DispatchWorkItem
        switch player?.timeControlStatus {
        case .playing:
            onWorks?(p)
            w = DispatchWorkItem { [weak self] in if self?.player?.currentItem === i, self?.player?.timeControlStatus == .playing { self?.moved = false } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
        case .waitingToPlayAtSpecifiedRate where !p.live || way == .here:
            w = DispatchWorkItem { [weak self] in
                guard let self = self, self.player?.currentItem === i, self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                _ = self.move(at: ready ? i.currentTime().seconds : nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (ready ? 15 : 25), execute: w)
        default: return
        }
        standstill = w
    }

    // MARK: a film that comes in too slowly

    /// How often the film stood still by itself, and what the viewer was told about it.
    private(set) var stalls = 0
    private(set) var toldSlow: String?
    private var lastJump = Date.distantPast
    private var jumps: NSObjectProtocol?
    /// What the player did until now: only from playing into waiting is standing still.
    private var lastState: AVPlayer.TimeControlStatus?
    /// Stands still by itself: go on only with a bit in hand, or it would stop again and again.
    private func lookAtPace() {
        let now = player?.timeControlStatus, went = lastState
        lastState = now
        if now != .paused, holding != nil { holding?.cancel(); holding = nil; ahead.off() } // somebody pressed play
        guard went == .playing, let p = loaded, !p.live, let i = player?.currentItem, i.status == .readyToPlay, now == .waitingToPlayAtSpecifiedRate, player?.reasonForWaitingToPlay != .noItemToPlay, // at first it only says that it is looking into it
              Date().timeIntervalSince(lastJump) > 8 else { return }
        stalls += 1
        NSLog("Sofalark: stands still, time %d", stalls)
        guard !Self.toTV else { return }
        player?.pause()
        begin(i, p, again: true)
    }
    /// One server of a service may be far slower than the next: say so, or the app looks broken.
    private func slowWords() -> String {
        func word(_ b: Double) -> String { let v = b * 8 / 1e6; return v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v) }
        if let x = mkv?.pace, x.has < x.needs * 1.15 { return "This video comes in too slowly: about \(word(x.has)) of the \(word(x.needs)) Mbit/s it needs. The server it comes from or your connection is slow right now." }
        return "This video comes in slowly. The server it comes from or your connection is slow right now."
    }

    // MARK: a head start

    /// What the viewer sees meanwhile.
    let ahead = HeadStart()
    private var holding: Task<Void, Never>?
    var pace: (has: Double, needs: Double)? { mkv?.pace }
    /// Seconds of the film that are here, after the place that is seen.
    var inHand: Double {
        guard let i = player?.currentItem else { return 0 }
        let t = i.currentTime().seconds
        let own = i.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= t + 1 && $0.end.seconds > t }.map { $0.end.seconds - t } ?? 0
        return own + (mkv?.ahead ?? 0)
    }
    /// Lets a film run. When it comes in fast, at once. When not, it first loads ahead for a while: up to 40 seconds of the film, or 45 seconds long.
    private func begin(_ i: AVPlayerItem, _ p: Playable, again: Bool = false) {
        holding?.cancel(); holding = nil; ahead.off()
        guard !p.live, !Self.toTV else { player?.play(); return }
        let since = ProcessInfo.processInfo.systemUptime, had = inHand
        holding = Task { @MainActor [weak self] in
            var best = had, grew = since
            while !Task.isCancelled {
                guard let self = self, let player = self.player, player.currentItem === i else { return }
                let now = ProcessInfo.processInfo.systemUptime, took = now - since, a = self.inHand, speed = (a - had) / max(took, 0.1)
                if a > best + 0.5 { best = a; grew = now }
                let rest = i.duration.seconds - i.currentTime().seconds
                if a >= 40 || (rest.isFinite && a >= rest - 2) || took >= 45 { break }
                if a >= 20, !again || took < 3 { break }
                if took > 0.7, speed >= 2, a >= 5 { break }
                if took >= 3, speed >= 1.25, a >= 6 { break }
                if a >= 6, now - grew > (self.mkv == nil ? 6 : 20) { break } // Apple's player doesn't want more. (The pieces of an .mkv come in steps.)
                if a < 2, took > 15, self.move(at: i.currentTime().seconds) { return }
                if took >= 5 {
                    if self.toldSlow == nil { self.toldSlow = self.slowWords(); NSLog("Sofalark: slow, %.1f s in hand after %.0f s", a, took) }
                    self.ahead.on(self.toldSlow ?? "", min(1, max(a / 40, took / 45))) { [weak self] in self?.player?.playImmediately(atRate: 1) }
                    if again { self.controller?.showAhead() }
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled, let self = self, self.player?.currentItem === i else { return }
            self.holding = nil; self.ahead.off()
            NSLog("Sofalark: runs with %.0f s in hand after %.1f s", self.inHand, ProcessInfo.processInfo.systemUptime - since)
            // Apple's player would go on waiting by itself, without a word: enough has been waited.
            if ProcessInfo.processInfo.systemUptime - since >= 5, self.inHand >= 3 { self.player?.playImmediately(atRate: 1) } else { self.player?.play() }
        }
    }

    // MARK: what else there is to play

    private func change(to e: Entry?) {
        guard let e = e, let p = tune?(e), controller != nil, player != nil else { return }
        loaded = nil
        open(p, from: 0)
    }
    /// The channel before or after this one, in the list it was chosen from.
    func zap(_ step: Int) {
        guard let i = channels.firstIndex(where: { $0.id == item?.entry.id }), channels.count > 1 else { return }
        change(to: channels[(i + step + channels.count) % channels.count])
    }
    func last() { if let e = item?.entry { change(to: before?(e)) } }
    func nextEpisode() { if !queue.isEmpty, loaded != nil { finished() } }
    /// Hands what plays to a TV without AirPlay. The phone lets go of it first: many accounts allow one viewer at a time.
    func hand(to t: TV) {
        guard let p = item else { return }
        let i = player?.currentItem, at = i?.currentTime().seconds ?? 0, long = i?.duration.seconds ?? 0, next = queue
        stop()
        MainActor.assumeIsolated { TVs.shared.play(p, on: t, from: p.live || !at.isFinite ? 0 : at, length: long.isFinite ? long : 0, then: next) }
    }

    private func finished() {
        report()
        loaded = nil
        if !queue.isEmpty {
            let next = queue.removeFirst()
            guard allows(next) else {
                queue = []
                if controller == nil || inWindow { stop() } else { dismissForGood() }
                onRefused?(next)
                return
            }
            if inBar != nil { inBar = next }
            open(next, from: 0)
        } else if controller == nil || inWindow { stop() } else { dismissForGood() }
    }

    func report() {
        guard let p = loaded, !p.live, let i = player?.currentItem, i.status == .readyToPlay else { return }
        let t = i.currentTime().seconds, d = i.duration.seconds
        if t.isFinite, d.isFinite, d > 0 { onStopped?(p, t, d) }
    }

    private func fail(_ text: String) {
        if coming != nil { // the words need the player's screen under them
            let i = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in if let s = self, s.item == i, s.player != nil { s.fail(text) } }
            return
        }
        controller?.hideLoading()
        let alert = UIAlertController(title: item?.title, message: text, preferredStyle: .alert)
        guard let c = controller, !inWindow else {
            stop()
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            Self.top()?.present(alert, animated: true)
            return
        }
        alert.addAction(UIAlertAction(title: "Close", style: .default) { [weak self] _ in self?.dismissForGood() })
        // The player may still be sliding in.
        DispatchQueue.main.asyncAfter(deadline: .now() + (c.isBeingPresented ? 0.7 : 0)) { c.present(alert, animated: true) }
    }

    /// Codes only, never an address: it may hold a login.
    static func reason(_ i: AVPlayerItem) -> String {
        var parts: [String] = []
        if let e = i.error as NSError? {
            parts.append("\(e.domain) \(e.code)")
            if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError { parts.append("\(u.domain) \(u.code)") }
        }
        if let last = i.errorLog()?.events.last { parts.append("\(last.errorDomain) \(last.errorStatusCode)") }
        return parts.isEmpty ? "" : "(" + parts.joined(separator: ", ") + ")"
    }

    static func top() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState != .unattached }
        var c = (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
        while let next = c?.presentedViewController, !next.isBeingDismissed { c = next }
        return c
    }
}

extension Playback: AVPlayerViewControllerDelegate {
    func playerViewControllerWillStartPictureInPicture(_ c: AVPlayerViewController) {
        self.inWindow = true
    }
    func playerViewController(_ c: AVPlayerViewController, failedToStartPictureInPictureWithError error: Error) {
        self.inWindow = false
    }
    func playerViewController(_ c: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        inWindow = false
        guard c.presentingViewController == nil, let top = Playback.top() else { done(true); return }
        (c as? PlayerController)?.rearm()
        top.present(c, animated: true) { done(true) }
    }
    func playerViewControllerDidStopPictureInPicture(_ c: AVPlayerViewController) {
        guard inWindow else { return } // closed with the small window's own button
        inWindow = false
        controller = nil
        stop()
    }
}

/// Finds out where a server sends a film from, without loading it.
final class Redirect: NSObject, URLSessionTaskDelegate {
    private var target: URL?
    static func follow(_ url: URL, agent: String, done: @escaping (URL?) -> Void) {
        let me = Redirect()
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: c, delegate: me, delegateQueue: nil)
        var r = URLRequest(url: url)
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        r.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        session.dataTask(with: r) { _, _, _ in DispatchQueue.main.async { done(me.target) } }.resume()
        session.finishTasksAndInvalidate()
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        target = request.url
        completionHandler(nil)
    }
}

final class PlayerController: AVPlayerViewController {
    var onClose: (() -> Void)?
    var onLeave: (() -> Void)?
    private var cover: UIView?, card: UIView?
    private var timer: Timer?
    private var told = false

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil, !told { told = true; timer?.invalidate(); hiding?.invalidate(); onClose?() }
    }
    func rearm() { told = false }

    // MARK: our own cast button

    /// Apple's player only offers its AirPlay button while the player may hand its video to a TV by itself. For .mkv films and live
    /// channels that is off until a TV is chosen (the phone passes them on), so some iPhones show no button at all. This one is
    /// always there with the controls, and gone when Apple's is.
    private let cast = AVRoutePickerView()
    private var allowed: NSKeyValueObservation?
    private var hiding: Timer?

    // MARK: our own buttons, beside it

    private let row = UIStackView()
    private lazy var others = button("tv", "TVs without AirPlay") { [weak self] in self?.pickTV() }
    private lazy var previous = button("backward.end.fill", "Previous channel") { Playback.shared.zap(-1) }
    private lazy var following = button("forward.end.fill", "Next channel") { Playback.shared.zap(1) }
    private lazy var lastOne = button("arrow.uturn.backward", "Last channel") { Playback.shared.last() }
    private lazy var episode = button("forward.end.fill", "Next episode") { Playback.shared.nextEpisode() }
    private func button(_ icon: String, _ name: String, _ tap: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.showCast(); tap() })
        b.setImage(UIImage(systemName: icon), for: .normal)
        b.tintColor = .white; b.backgroundColor = UIColor(white: 0.12, alpha: 0.72); b.layer.cornerRadius = 22
        b.accessibilityLabel = name; b.accessibilityIdentifier = name
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true; b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }
    func tools(live: Bool, channels: Bool, last: Bool, next: Bool) {
        previous.isHidden = !channels; following.isHidden = !channels; lastOne.isHidden = !last; episode.isHidden = live || !next
    }
    private func pickTV() {
        var c: UIViewController?
        c = UIHostingController(rootView: PickTV(choose: { t in c?.dismiss(animated: true) { Playback.shared.hand(to: t) } }, close: { c?.dismiss(animated: true) }))
        c?.sheetPresentationController?.detents = [.medium(), .large()]
        c.map { present($0, animated: true) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        cast.prioritizesVideoDevices = true
        cast.tintColor = .white; cast.activeTintColor = .systemOrange
        cast.backgroundColor = UIColor(white: 0.12, alpha: 0.72); cast.layer.cornerRadius = 22
        cast.accessibilityLabel = "Play on a TV"; cast.accessibilityIdentifier = "cast"
        cast.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal; row.spacing = 10; row.translatesAutoresizingMaskIntoConstraints = false
        [cast, others, previous, following, lastOne, episode].forEach(row.addArrangedSubview)
        view.addSubview(row)
        NSLayoutConstraint.activate([
            cast.widthAnchor.constraint(equalToConstant: 44), cast.heightAnchor.constraint(equalToConstant: 44),
            row.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            row.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 64), // below Apple's own buttons
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(touched))
        tap.cancelsTouchesInView = false; tap.delegate = self
        view.addGestureRecognizer(tap)
        watchPlayer(); showCast()
    }
    override var player: AVPlayer? { didSet { if isViewLoaded { watchPlayer() } } }
    private func watchPlayer() {
        allowed = player?.observe(\.allowsExternalPlayback, options: [.initial]) { [weak self] p, _ in
            let apple = p.allowsExternalPlayback
            DispatchQueue.main.async { self?.cast.isHidden = apple }
        }
    }
    /// Apple doesn't say when its controls come and go: they come with a touch and go after a few seconds, and so does this.
    /// When a film or channel begins, these come by themselves, without Apple's: then the first touch brings Apple's, and these stay.
    @objc private func touched() { if row.alpha > 0, byTouch, player?.timeControlStatus == .playing { hideCast() } else { showCast(byTouch: true) } }
    private var byTouch = false
    private func showCast(byTouch touch: Bool = false) {
        byTouch = touch
        view.bringSubviewToFront(row)
        if let c = cover { view.bringSubviewToFront(c) }
        UIView.animate(withDuration: 0.2) { self.row.alpha = 1 }
        hiding?.invalidate()
        hiding = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            if self.player?.timeControlStatus == .playing { self.hideCast() } // stays while the film is paused or loading
        }
    }
    private func hideCast() { hiding?.invalidate(); hiding = nil; UIView.animate(withDuration: 0.2) { self.row.alpha = 0 } }

    /// Servers can take several seconds to start a film: say so instead of a black screen, with a way out.
    func showLoading(_ title: String) {
        guard cover == nil else { return }
        let v = UIHostingController(rootView: LoadingCover(title: title, ahead: Playback.shared.ahead) { [weak self] in self?.onLeave?() })
        guard let c = v.view else { return }
        c.frame = view.bounds
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(c)
        cover = c
    }
    /// The same words over the picture that stands still.
    func showAhead() {
        guard card == nil else { return }
        let v = UIHostingController(rootView: AheadCard(ahead: Playback.shared.ahead))
        guard let c = v.view else { return }
        c.backgroundColor = .clear; c.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(c)
        NSLayoutConstraint.activate([c.centerXAnchor.constraint(equalTo: view.centerXAnchor), c.centerYAnchor.constraint(equalTo: view.centerYAnchor), c.widthAnchor.constraint(equalToConstant: 330), c.heightAnchor.constraint(equalToConstant: 240)])
        card = c
    }
    func hideAhead() { card?.removeFromSuperview(); card = nil }
    func hideLoading() { guard cover != nil else { return }; cover?.removeFromSuperview(); cover = nil; showCast() }

    func note(_ text: String, for seconds: Double = 7) {
        let l = UILabel()
        l.text = text; l.numberOfLines = 0; l.textAlignment = .center; l.textColor = .white
        l.font = .preferredFont(forTextStyle: .footnote)
        l.backgroundColor = UIColor(white: 0, alpha: 0.75); l.layer.cornerRadius = 10; l.clipsToBounds = true
        l.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.widthAnchor.constraint(equalToConstant: 300),
            l.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            l.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 116), // below the cast button
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { l.removeFromSuperview() }
    }
}

extension PlayerController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { !(touch.view?.isDescendant(of: row) ?? false) }
}

/// A slow film loads ahead before it runs.
final class HeadStart: ObservableObject {
    @Published private(set) var words: String?
    @Published private(set) var part = 0.0
    private(set) var play: () -> Void = {}
    func on(_ w: String, _ p: Double, _ go: @escaping () -> Void) { play = go; if words != w { words = w }; part = p }
    func off() { if words != nil { words = nil; part = 0 }; play = {} }
}
struct AheadCard: View {
    @ObservedObject var ahead: HeadStart
    var body: some View {
        if let w = ahead.words {
            VStack(spacing: 14) {
                Text(w).font(.footnote).multilineTextAlignment(.center)
                Text("Loading ahead so it stops less often…").font(.footnote.weight(.semibold))
                ProgressView(value: ahead.part).tint(.lark)
                Button("Play now") { ahead.play() }.buttonStyle(.bordered).tint(.white)
            }
            .foregroundStyle(.white).padding(18).background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14)).frame(maxWidth: 330)
        }
    }
}

struct LoadingCover: View {
    let title: String
    @ObservedObject var ahead: HeadStart
    let leave: () -> Void
    @State private var slow = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView().controlSize(.large).tint(.white)
                Text(title).font(.headline).multilineTextAlignment(.center)
                if ahead.words != nil { AheadCard(ahead: ahead) } else if slow { Text("Still waiting for the server…").font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button(action: leave) { Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 48, height: 48) }
                .accessibilityLabel("Close")
                .padding(8)
        }
        .foregroundStyle(.white)
        .task { try? await Task.sleep(nanoseconds: 12_000_000_000); slow = true }
    }
}
