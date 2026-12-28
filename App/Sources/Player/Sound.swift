import AVFoundation

/// Which sound plays first in a video that has several. Another one can be chosen in the player.
enum Sound: String, CaseIterable, Identifiable {
    case english, phone, file
    static let key = "sound"
    static var chosen: Sound { Sound(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .english }
    var id: String { rawValue }
    var word: String { switch self { case .english: return "English"; case .phone: return "The phone's language"; case .file: return "As the video says" } }

    /// "fr". nil: the video's own choice.
    var language: String? {
        switch self { case .english: return "en"; case .phone: return Locale.current.language.languageCode?.identifier(.alpha2); case .file: return nil }
    }
    /// All codes a film may use for it ("fr,fra,fre"), for the reader of .mkv films.
    var codes: String {
        guard let l = language else { return "" }
        let old = ["fr": "fre", "de": "ger", "nl": "dut", "cs": "cze", "el": "gre", "fa": "per", "ro": "rum", "sk": "slo", "zh": "chi", "is": "ice", "sq": "alb", "hy": "arm", "eu": "baq", "my": "bur", "ka": "geo", "mk": "mac", "ms": "may", "cy": "wel"]
        return ([l] + [Locale.LanguageCode(l).identifier(.alpha3), old[l]].compactMap { $0 }).joined(separator: ",")
    }
    /// For everything Apple's player opens by itself, once it is ready.
    @MainActor func choose(in i: AVPlayerItem) async {
        guard let l = language, let g = try? await i.asset.loadMediaSelectionGroup(for: .audible), g.options.count > 1 else { return }
        let fit = AVMediaSelectionGroup.mediaSelectionOptions(from: g.options, filteredAndSortedAccordingToPreferredLanguages: [l])
        if let o = fit.first(where: { !$0.hasMediaCharacteristic(.describesVideoForAccessibility) }) ?? fit.first { i.select(o, in: g) }
    }
}
