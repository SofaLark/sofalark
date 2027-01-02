package com.sofalark.core

/**
 * Some sources file movies and series under a plain genre ("Horror", "Western Movies", "HD Action") with no country,
 * language or platform in front. Those have nowhere to go in the country/language grouping, so they end up in "Other".
 * This reads the genre from such a name, and only when the name is *nothing but* a genre (plus filler like "movies"
 * or "4k"): "Horror" and "Action Movies" are genres; "Prime Time Crime" and "Action & Adventure" are left alone.
 */
object Genres {
    private val words: List<Pair<String, List<List<String>>>> = listOf(
        "Action" to "action",
        "Adventure" to "adventure,adventures",
        "Animation" to "animation,animated,cartoon,cartoons",
        "Anime" to "anime",
        "Comedy" to "comedy,comedies",
        "Crime" to "crime",
        "Documentary" to "documentary,documentaries,docu,docs,doc",
        "Drama" to "drama,dramas",
        "Family" to "family",
        "Fantasy" to "fantasy",
        "History" to "history,historical",
        "Horror" to "horror",
        "Kids" to "kids,kid,children",
        "Music" to "music",
        "Musical" to "musical,musicals",
        "Mystery" to "mystery",
        "Reality" to "reality",
        "Romance" to "romance,romantic",
        "Sci-Fi" to "sci fi,scifi,science fiction",
        "Sport" to "sport,sports",
        "Thriller" to "thriller,thrillers",
        "War" to "war",
        "Western" to "western,westerns",
    ).map { (n, s) -> n to s.split(",").map { it.split(" ") } }

    /** Words that decorate a group name without changing what it is: format, quality, language and the like. */
    private val filler = setOf("movies", "movie", "films", "film", "series", "shows", "show", "tv", "vod",
        "originals", "original", "4k", "uhd", "fhd", "hd", "sd", "hdr", "hevc",
        "en", "uk", "us", "usa", "ca", "fr", "de", "es", "it", "pt", "multi", "and",
        "new", "collection", "all", "vip", "premium", "the", "best", "top", "hot", "latest")

    /** Shown in this order inside the "Genres" section. */
    val order = words.map { it.first }

    /** The genre if the name is only that genre (after filler is removed), otherwise null. */
    fun name(group: String): String? {
        val own = ArrayList<String>(); val b = StringBuilder()
        for (c in "$group ") if (c.isLetterOrDigit() || c == '+') b.append(c) else if (b.isNotEmpty()) { own.add(b.toString()); b.setLength(0) }
        val left = own.map(Search::fold).filter { it !in filler }
        if (left.isEmpty()) return null
        for ((n, spelled) in words) if (spelled.any { it == left }) return n
        return null
    }
}
