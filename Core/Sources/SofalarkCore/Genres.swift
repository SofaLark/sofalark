import Foundation

/// Some sources file movies and series under a plain genre ("Horror", "Western Movies", "HD Action") with no country,
/// language or platform in front. Those have nowhere to go in the country/language grouping, so they end up in "Other".
/// This reads the genre from such a name, and only when the name is *nothing but* a genre (plus filler like "movies" or
/// "4k"): "Horror" and "Action Movies" are genres; "Prime Time Crime" and "Action & Adventure" are left alone.
public enum Genres {
    private static let words: [(name: String, spelled: [[String]])] = [
        ("Action", [["action"]]),
        ("Adventure", [["adventure"], ["adventures"]]),
        ("Animation", [["animation"], ["animated"], ["cartoon"], ["cartoons"]]),
        ("Anime", [["anime"]]),
        ("Comedy", [["comedy"], ["comedies"]]),
        ("Crime", [["crime"]]),
        ("Documentary", [["documentary"], ["documentaries"], ["docu"], ["docs"], ["doc"]]),
        ("Drama", [["drama"], ["dramas"]]),
        ("Family", [["family"]]),
        ("Fantasy", [["fantasy"]]),
        ("History", [["history"], ["historical"]]),
        ("Horror", [["horror"]]),
        ("Kids", [["kids"], ["kid"], ["children"]]),
        ("Music", [["music"]]),
        ("Musical", [["musical"], ["musicals"]]),
        ("Mystery", [["mystery"]]),
        ("Reality", [["reality"]]),
        ("Romance", [["romance"], ["romantic"]]),
        ("Sci-Fi", [["sci", "fi"], ["scifi"], ["science", "fiction"]]),
        ("Sport", [["sport"], ["sports"]]),
        ("Thriller", [["thriller"], ["thrillers"]]),
        ("War", [["war"]]),
        ("Western", [["western"], ["westerns"]]),
    ]
    /// Words that decorate a group name without changing what it is: format, quality, language and the like.
    private static let filler: Set<String> = ["movies", "movie", "films", "film", "series", "shows", "show", "tv", "vod",
                                              "originals", "original", "4k", "uhd", "fhd", "hd", "sd", "hdr", "hevc",
                                              "en", "uk", "us", "usa", "ca", "fr", "de", "es", "it", "pt", "multi", "and",
                                              "new", "collection", "all", "vip", "premium", "the", "best", "top", "hot", "latest"]

    /// The genre if the name is only that genre (after filler is removed), otherwise nil.
    public static func name(_ group: String) -> String? {
        let own = group.split { !($0.isLetter || $0.isNumber || $0 == "+") }.map(String.init)
        let w = own.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")) }
        let left = w.filter { !filler.contains($0) }
        guard !left.isEmpty else { return nil }
        for p in words where p.spelled.contains(where: { $0 == left }) { return p.name }
        return nil
    }

    /// Shown in this order inside the "Genres" section.
    public static let order = words.map(\.name)
}
