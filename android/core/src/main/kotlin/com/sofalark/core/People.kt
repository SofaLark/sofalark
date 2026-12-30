package com.sofalark.core

/** An actor and their titles in the viewer's own source. */
class Person(val name: String, val entries: List<Entry>)

/**
 * Finds the viewer's titles by actor. Two things name the actors: the source itself (many do for series), and a list made from Wikidata
 * (tools/people.py of the website), which gives the TMDB numbers of a person's titles. That list is in pieces by the first two letters
 * of a name; what is typed is compared on the phone.
 */
class People(entries: List<Entry>) {
    private val numbered = HashMap<String, MutableList<Entry>>() // "m603": the same film can be there in several versions
    private class Named(val text: String, val name: String, val entries: MutableList<Entry>)
    private val named = LinkedHashMap<String, Named>()

    init {
        for (e in entries) {
            if (e.kind == Kind.LIVE) continue
            e.tmdb?.let { numbered.getOrPut((if (e.kind == Kind.MOVIE) "m" else "s") + it) { ArrayList(1) }.add(e) }
            for (n in names(e.cast)) { val w = words(n); if (w.isNotEmpty()) { val k = w.joinToString(" "); named.getOrPut(k) { Named(" $k", n, ArrayList(1)) }.entries.add(e) } }
        }
    }
    /** Without numbers from the source there is nothing the list could be compared with. */
    val hasNumbers get() = numbered.isNotEmpty()

    /** People in whose name every typed word begins a word, those with the most titles here first. [list]: the piece for [piece]. */
    fun find(typed: String, list: ByteArray? = null, limit: Int = 20): List<Person> {
        val w = words(typed)
        if (w.sumOf { it.length } < 3) return emptyList()
        val found = LinkedHashMap<String, Pair<String, LinkedHashSet<Entry>>>()
        fun fits(text: String) = w.all { (" $it") in text }
        for ((k, n) in named) if (fits(n.text)) found.getOrPut(k) { n.name to LinkedHashSet() }.second.addAll(n.entries)
        // Tens of thousands of lines: only a name that can fit is taken apart. One with accents or an apostrophe always can.
        val plain = w.filter { x -> x.all { it.code < 128 } }.maxByOrNull { it.length }
        if (list != null && hasNumbers) for (line in String(list).lineSequence()) {
            val tab = line.indexOf('\t')
            if (tab < 1 || plain != null && !might(line, tab, plain)) continue
            val name = line.substring(0, tab); val k = words(name).joinToString(" ")
            if (!fits(" $k")) continue
            for (n in line.substring(tab + 1).split(' ')) numbered[n]?.let { found.getOrPut(k) { name to LinkedHashSet() }.second.addAll(it) }
        }
        val whole = w.joinToString(" ")
        return found.entries.sortedWith(compareBy({ it.key != whole }, { -it.value.second.size })).take(limit)
            .map { (_, v) -> Person(v.first, v.second.sortedByDescending { it.year?.take(4)?.toIntOrNull() ?: 0 }) }
    }

    private fun might(line: String, end: Int, word: String): Boolean {
        for (i in 0 until end) { val c = line[i]; if (c.code >= 128 || c == '\'' || c.lowercaseChar() == word[0] && line.regionMatches(i, word, 0, word.length, ignoreCase = true)) return true }
        return false
    }

    companion object {
        private val apostrophes = Regex("['’]")
        private val other = Regex("[^\\p{L}\\p{N}]+")
        /** "Penélope Cruz" and "PENELOPE CRUZ" are one person. The list's maker does the same. */
        fun words(s: String): List<String> = Search.fold(s).replace(apostrophes, "").split(other).filter { it.isNotEmpty() }
        /** "Jane Doe, John Roe" as sources write it. */
        internal fun names(cast: String?): List<String> = cast?.split(',', '/', '|', ';')?.map { it.trim() }?.filter { it.length in 3..60 }?.distinct() ?: emptyList()
        /** Which piece of the list has everybody that fits: that of any typed word will do. Mostly the first, so that it stays the same while typing goes on. */
        fun piece(typed: String): String? {
            val w = words(typed)
            if (w.sumOf { it.length } < 3) return null
            fun ok(x: String) = x.length >= 2 && x.take(2).all { it in 'a'..'z' || it in '0'..'9' }
            return (w.firstOrNull { it.length >= 3 && ok(it) } ?: w.firstOrNull(::ok))?.take(2)
        }
        /** Something else than a piece of the list (a Wi-Fi's login page, half a file) must not be kept. */
        fun whole(d: ByteArray): Boolean = d.size in 5..20_000_000 && d.last() == 10.toByte() && String(d, 0, minOf(d.size, 400)).substringBefore('\n').let { l -> l.indexOf('\t') > 0 && l.substringAfter('\t').let { it.isNotEmpty() && it[0] in "ms" } }
    }
}
