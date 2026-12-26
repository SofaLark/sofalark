package com.sofalark.core

/**
 * What can be watched without Pro: two movies and three episodes. Live channels are free, and so are the films that come with the app.
 * A title counts once it has really played, and stays free after that: it can be finished, or seen again.
 * Kept as short codes, not names, so the list says nothing about what somebody watched. The codes are the same as on iPhone.
 */
data class FreeTitles(private val used: List<String> = emptyList()) {
    constructor(text: String?) : this((text ?: "").split(",").filter { it.isNotEmpty() })
    val text get() = used.joinToString(",")

    fun left(k: Kind) = when (k) {
        Kind.LIVE -> Int.MAX_VALUE
        Kind.MOVIE -> maxOf(0, MOVIES - used.count { it.startsWith("m") })
        Kind.SERIES -> maxOf(0, EPISODES - used.count { it.startsWith("e") })
    }
    /** One of the free ones already. */
    fun has(e: Entry, ep: Episode? = null) = code(e, ep)?.let { it in used } ?: false
    fun allows(e: Entry, ep: Episode? = null) = left(e.kind) > 0 || has(e, ep)

    /** Three minutes in, or half of something short. A film that was opened by mistake, or didn't play, costs nothing. */
    fun watched(e: Entry, ep: Episode?, at: Double, length: Double): FreeTitles {
        val c = code(e, ep)
        return if (c == null || length <= 0 || at < minOf(180.0, length / 2) || c in used) this else FreeTitles(used + c)
    }

    companion object {
        const val MOVIES = 2
        const val EPISODES = 3
        /** The title itself, not its place in the source: a source that is removed and added again changes nothing. */
        internal fun code(e: Entry, ep: Episode?): String? {
            if (e.kind == Kind.LIVE) return null
            val name = e.title.lowercase().filter { it.isLetterOrDigit() } + "|" + if (e.kind == Kind.MOVIE) e.year ?: "" else ep?.let { "${it.season}x${it.number}" } ?: ""
            var h = 0xcbf29ce484222325uL // FNV-1a
            for (b in name.toByteArray()) h = (h xor (b.toLong() and 255).toULong()) * 0x100000001b3uL
            return (if (e.kind == Kind.MOVIE) "m" else "e") + h.toString(36)
        }
    }
}
