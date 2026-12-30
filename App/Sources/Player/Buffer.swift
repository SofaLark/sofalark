import AVFoundation

/// How much of a video is ready ahead of what is seen. More helps where the connection comes and goes, and takes longer to start.
enum Buffer: String, CaseIterable, Identifiable {
    case normal, large, xlarge
    static let key = "buffer"
    static var chosen: Buffer { Buffer(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .normal }
    var id: String { rawValue }
    var word: String { switch self { case .normal: return "Normal"; case .large: return "Large"; case .xlarge: return "Extra large" } }

    /// Normal leaves channels to Apple's player.
    func apply(to i: AVPlayerItem, live: Bool) {
        guard self != .normal else { if !live { i.preferredForwardBufferDuration = 60 }; return }
        let more = self == .xlarge
        i.preferredForwardBufferDuration = live ? (more ? 45 : 25) : (more ? 240 : 120)
    }
    /// A channel arrives as it is broadcast: only staying further behind it gives a head start. But never close to where the
    /// server's list of pieces begins, which moves on. Once it is ready to play.
    func stayBehind(_ i: AVPlayerItem) {
        guard self != .normal, let r = i.seekableTimeRanges.last?.timeRangeValue, r.duration.seconds.isFinite else { return }
        let behind = min(self == .xlarge ? 45 : 25, r.duration.seconds - 12), usual = i.recommendedTimeOffsetFromLive.seconds
        guard behind > (usual.isFinite ? usual : 0) + 2 else { return }
        i.configuredTimeOffsetFromLive = CMTime(seconds: behind, preferredTimescale: 10)
        i.automaticallyPreservesTimeOffsetFromLive = true
    }
    /// For .mkv films, which the app fetches itself: bytes ahead before it pauses, and where it goes on.
    var bytes: (high: Int64, low: Int64) {
        switch self { case .normal: return (48 << 20, 24 << 20); case .large: return (80 << 20, 48 << 20); case .xlarge: return (120 << 20, 80 << 20) }
    }
}
