package com.sofalark.core

/**
 * Many sources sort movies and series by the platform they were made for, each in its own spelling: "EN | NETFLIX KIDS 4K",
 * "NF - Drama", "Disney Plus". This reads the platform from such a group's name.
 */
object Platforms {
    private val words: List<Pair<String, List<List<String>>>> = listOf(
        "Netflix" to "netflix", "Disney+" to "disney+,disney +,disney plus,disneyplus", "Prime Video" to "prime video,amazon,primevideo",
        "Apple TV" to "apple tv+,apple tv,appletv+,appletv,apple+,apple plus", "HBO Max" to "hbo,hbomax", "Paramount+" to "paramount+,paramount +,paramount plus",
        "Hulu" to "hulu", "Peacock" to "peacock", "Crave" to "crave", "Discovery+" to "discovery+,discovery +,discovery plus", "Crunchyroll" to "crunchyroll",
        "Starz" to "starz", "Showtime" to "showtime", "AMC+" to "amc+,amc +,amc plus", "Shudder" to "shudder", "BritBox" to "britbox",
    ).map { (n, s) -> n to s.split(",").map { it.split(" ") } }
    /** Short forms, only as a word of its own in capitals. */
    private val codes = mapOf("NF" to "Netflix", "NFLX" to "Netflix", "D+" to "Disney+", "DSNP" to "Disney+", "AMZN" to "Prime Video", "ATV+" to "Apple TV", "ATVP" to "Apple TV",
        "HMAX" to "HBO Max", "P+" to "Paramount+", "PMTP" to "Paramount+", "PCOK" to "Peacock", "DSCP" to "Discovery+")
    /** Names that are ordinary words too: only when nothing else is left of the group's name. */
    private val alone = mapOf("max" to "HBO Max", "prime" to "Prime Video")
    private val filler = setOf("movies", "movie", "films", "film", "series", "shows", "show", "tv", "vod", "originals", "original", "4k", "uhd", "fhd", "hd", "sd", "hdr", "hevc",
        "en", "uk", "us", "usa", "ca", "multi", "and", "new")
    val order = words.map { it.first }

    internal fun name(group: String): String? {
        val own = ArrayList<String>(); val b = StringBuilder()
        for (c in "$group ") if (c.isLetterOrDigit() || c == '+') b.append(c) else if (b.isNotEmpty()) { own.add(b.toString()); b.setLength(0) }
        val w = own.map(Search::fold)
        for ((n, spelled) in words) if (spelled.any { s -> (0..w.size - s.size).any { i -> w.subList(i, i + s.size) == s } }) return n
        own.firstNotNullOfOrNull { codes[it] }?.let { return it }
        return w.filter { it !in filler }.singleOrNull()?.let { alone[it] }
    }

    class Shelf(val group: Group, val entries: List<Entry>,
        /** The source's own groups these titles are in, those with the most first. */
        val inside: List<Group>)

    /**
     * One shelf for each platform: what the source files under it, and what the list knows was made for it. A platform the
     * source doesn't name needs three titles, or it isn't worth a shelf.
     */
    fun shelves(kind: Kind, entries: List<Entry>, groups: List<Group>, list: PlatformList): List<Shelf> {
        val of = HashMap<String, String>()
        for (g in groups) if (g.kind == kind) name(g.name)?.let { of[g.id] = it }
        val named = of.values.toSet(); val found = HashMap<String, ArrayList<Entry>>()
        for (e in entries) {
            if (e.kind != kind) continue
            val own = of[e.group]
            if (own != null) found.getOrPut(own) { ArrayList() }.add(e)
            for (p in list.platforms(e)) if (p != own) found.getOrPut(p) { ArrayList() }.add(e)
        }
        val byId = groups.associateBy { it.id }
        return order.mapNotNull { p ->
            val e = found[p] ?: return@mapNotNull null
            if (p !in named && e.size < 3) return@mapNotNull null
            val n = LinkedHashMap<String, Int>()
            for (x in e) n[x.group] = (n[x.group] ?: 0) + 1
            Shelf(Group("${kind.word}:platform:$p", p, kind), e, n.entries.sortedByDescending { it.value }.take(40).mapNotNull { byId[it.key] })
        }
    }
}

/**
 * Which platform a title was made for, for sources that don't sort by platform. A list comes with the app and a newer one from
 * the website, made from Wikidata: the phone looks titles up in it by itself.
 */
class PlatformList(data: ByteArray) {
    private val ids = HashMap<String, Int>() // "m603" or "s1399"
    private class Named(val kind: Char, val year: Int, var platforms: Int, val known: Boolean)
    private val names = HashMap<String, ArrayList<Named>>()
    val count get() = names.size

    init {
        for (line in String(data, Charsets.UTF_8).lineSequence()) {
            val f = line.split('\t')
            if (f.size != 5 || f[1].isEmpty()) continue
            val p = Platforms.order.indexOf(f[0])
            if (p < 0) continue
            val bit = 1 shl p; val k = f[1][0]
            if (f[2].isNotEmpty()) ids[f[1] + f[2]] = (ids[f[1] + f[2]] ?: 0) or bit
            val n = key(f[4]); val y = f[3].toIntOrNull() ?: 0
            if (n.length < 2) continue
            val all = names.getOrPut(n) { ArrayList(1) }
            val same = all.firstOrNull { it.kind == k && it.year == y }
            if (same != null) same.platforms = same.platforms or bit else all.add(Named(k, y, bit, f[2].isNotEmpty()))
        }
    }

    fun platforms(e: Entry): List<String> { val b = find(e); return if (b == 0) emptyList() else Platforms.order.filterIndexed { i, _ -> b and (1 shl i) != 0 } }
    private fun find(e: Entry): Int {
        if (e.kind == Kind.LIVE) return 0
        val k = if (e.kind == Kind.MOVIE) 'm' else 's'
        e.tmdb?.let { t -> ids["$k$t"]?.let { return it } }
        val title = key(e.title)
        val all = names[title] ?: return 0
        val year = e.year?.take(4)?.toIntOrNull() ?: 0
        var bits = 0; var near = 0
        for (n in all) {
            if (n.kind != k && n.kind != '?') continue
            // The source knows the number and it is not this one: another title of the same name.
            if (e.tmdb != null && n.known) continue
            if (n.year != 0 && year != 0) { if (n.year == year) bits = bits or n.platforms else if (Math.abs(n.year - year) == 1) near = near or n.platforms }
            // Without a year a film's name says too little. A series' does, but for the one name everybody knows from elsewhere.
            else if (e.kind == Kind.SERIES && title != "theoffice") bits = bits or n.platforms
        }
        return if (bits == 0) near else bits // two films called Prey: 2021 on one platform, 2022 on another
    }

    companion object {
        val none = PlatformList(ByteArray(0))
        /** The day a list was made: its first line, "# 2026-12-25". Lists are compared by it. */
        fun day(data: ByteArray): String = String(data, 0, minOf(40, data.size), Charsets.UTF_8).lineSequence().first().let { if (it.startsWith("#")) it.drop(1).trim() else "" }
        /** Something else than a whole list (a Wi-Fi's login page, half a file) must not replace the one we have. */
        fun whole(data: ByteArray) = data.size in 1..5_000_000 && data.last() == 10.toByte() && day(data).length == 10 && PlatformList(data).count > 6000

        /** "EN - Marvel's Loki (2021) [4K]" and "marvels loki" are the same name. */
        internal fun key(title: String): String {
            var s = title
            // What sources put in front: "EN - ", "4K | ", "|FR| "
            for (x in 0..1) {
                s = s.trimStart('|', ' ', '┃', '│')
                val i = s.indexOfAny(charArrayOf('|', '┃', '│', '-', '–'))
                if (i < 0) break
                val head = s.substring(0, i); val word = head.trim(); val dash = s[i] == '-' || s[i] == '–'
                if (word.length !in 2..5 || !word.all { it.isUpperCase() || it.isDigit() || it == '+' } || word.all { it.isDigit() } || dash && head.last() != ' ') break
                s = s.substring(i + 1)
            }
            val out = StringBuilder(s.length); var depth = 0
            for (c in Search.fold(s)) when {
                c == '(' || c == '[' -> depth++
                c == ')' || c == ']' -> depth = maxOf(0, depth - 1)
                depth > 0 -> {}
                c == '&' -> out.append("and")
                c in 'a'..'z' || c in '0'..'9' || c.code >= 128 -> out.append(c)
            }
            return out.toString()
        }
    }
}
