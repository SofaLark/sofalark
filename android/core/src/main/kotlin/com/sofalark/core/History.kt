package com.sofalark.core

/** The viewer's favourites, places in films, and locked groups. One small file on the phone. Changes give a new one. */
data class History(
    val favourites: List<String> = emptyList(),
    /** Newest first. One per film or series: a series stands at its last episode. */
    val watched: List<Watched> = emptyList(),
    /** Places in single films and episodes, in seconds. */
    val places: Map<String, Double> = emptyMap(),
    /** Seen to the end. */
    val done: Set<String> = emptySet(),
    val channels: List<String> = emptyList(),
    val locked: Set<String> = emptySet(),
    /** Groups the viewer keeps at the top, first pinned first. */
    val pinned: List<String> = emptyList(),
    /** Groups the viewer doesn't want to see. No code needed, unlike [locked]. */
    val hidden: Set<String> = emptySet(),
    /** When each watch key (favourite, place/done, channel) last changed, in ms. The last-writer-wins key for syncing. */
    val stamps: Map<String, Long> = emptyMap(),
) {
    data class Watched(val source: String, val entry: Entry, val episode: Episode?, val seconds: Double, val length: Double, val at: Long) {
        val id get() = key(source, entry.id)
        val share get() = if (length > 0) minOf(1.0, seconds / length) else 0.0
    }

    fun isFavourite(s: String, e: Entry) = key(s, e.id) in favourites
    fun toggleFavourite(s: String, e: Entry, at: Long = now()) = key(s, e.id).let { k -> copy(favourites = favourites.toggle(k), stamps = stamps + (k to at)) }
    fun isLocked(s: String, group: String) = key(s, group) in locked
    fun toggleLock(s: String, group: String) = key(s, group).let { copy(locked = if (it in locked) locked - it else locked + it) }
    fun isHidden(s: String, group: String) = key(s, group) in hidden
    fun hide(s: String, groups: List<String>, on: Boolean) = groups.map { key(s, it) }.toSet().let { copy(hidden = if (on) hidden + it else hidden - it) }
    fun isPinned(s: String, group: String) = key(s, group) in pinned
    fun togglePin(s: String, group: String) = copy(pinned = pinned.toggle(key(s, group)))
    private fun List<String>.toggle(k: String) = if (k in this) this - k else this + k

    fun tunedIn(s: String, e: Entry, at: Long = now()) = key(s, e.id).let { k -> copy(channels = (listOf(k) + (channels - k)).take(20), stamps = stamps + (k to at)) }

    /** Where playback stood when it stopped. The first minute does not count as begun, the last five per cent count as finished. */
    fun stopped(s: String, e: Entry, ep: Episode?, seconds: Double, length: Double, at: Long = System.currentTimeMillis() / 1000): History {
        if (!(length > 0) || !seconds.isFinite() || !length.isFinite()) return this
        val k = key(s, ep?.id ?: e.id)
        val finished = seconds >= length * 0.95 || length - seconds < 60
        var p = places; var d = done
        if (finished) { p = p - k; d = d + k }
        else if (seconds >= 60) { p = p + (k to seconds); d = d - k }
        else if (k !in p) return this
        else p = p - k // went back to the start
        var w = watched.filterNot { it.source == s && it.entry.id == e.id }
        // A finished episode keeps the series in the list: the next one is offered from there.
        if (k in p || finished && ep != null) w = listOf(Watched(s, e, ep, if (finished) length else seconds, length, at)) + w
        return copy(places = p, done = d, watched = w.take(60), stamps = stamps + (k to at * 1000))
    }
    fun place(s: String, id: String) = places[key(s, id)] ?: 0.0
    fun isDone(s: String, id: String) = key(s, id) in done
    fun forget(w: Watched) = key(w.source, w.episode?.id ?: w.entry.id).let { k -> copy(watched = watched.filterNot { it.id == w.id }, places = places - k, stamps = stamps + (k to now())) }

    /** A source was removed: nothing of it stays behind. */
    fun forgetSource(s: String): History {
        val p = "$s/"
        fun ok(k: String) = !k.startsWith(p)
        return History(favourites.filter(::ok), watched.filterNot { it.source == s }, places.filterKeys(::ok), done.filterTo(LinkedHashSet(), ::ok),
            channels.filter(::ok), locked.filterTo(LinkedHashSet(), ::ok), pinned.filter(::ok), hidden.filterTo(LinkedHashSet(), ::ok), stamps.filterKeys(::ok))
    }

    data class SyncItem(val item: String, val fav: Boolean = false, val place: Double = 0.0, val done: Boolean = false, val kind: String = "", val seen: Long = 0, val at: Long)

    /** Everything worth syncing for one source, keyed by entry id. The continue-watching list is rebuilt from places by the app. */
    fun itemsFor(source: String): List<SyncItem> {
        val prefix = "$source/"; val favSet = favourites.toSet(); val chanSet = channels.toSet()
        val seenOf = HashMap<String, Long>()
        for (w in watched) if (w.source == source) { seenOf[key(source, w.entry.id)] = w.at * 1000; w.episode?.let { seenOf[key(source, it.id)] = w.at * 1000 } }
        val keys = LinkedHashSet<String>()
        favourites.forEach { if (it.startsWith(prefix)) keys += it }
        places.keys.forEach { if (it.startsWith(prefix)) keys += it }
        done.forEach { if (it.startsWith(prefix)) keys += it }
        chanSet.forEach { if (it.startsWith(prefix)) keys += it }
        return keys.mapNotNull { k ->
            val at = stamps[k] ?: return@mapNotNull null
            if (at <= 0) return@mapNotNull null
            val live = k in chanSet
            SyncItem(k.removePrefix(prefix), k in favSet, places[k] ?: 0.0, k in done, if (live) "live" else "", seenOf[k] ?: if (live) at else 0L, at)
        }
    }

    /** Fold the server's items into this history, last-writer-wins by [SyncItem.at]. */
    fun merge(items: List<SyncItem>, source: String): History {
        var fav = favourites; var pl = places; var dn = done; var ch = channels; var st = stamps; var changed = false
        for (it in items) {
            val k = key(source, it.item)
            if (it.at <= (st[k] ?: 0L)) continue
            fav = if (it.fav) { if (k in fav) fav else fav + k } else fav - k
            if (it.done) { dn = dn + k; pl = pl - k } else { dn = dn - k; pl = if (it.place > 0) pl + (k to it.place) else pl - k }
            if (it.kind == "live" && k !in ch) ch = (listOf(k) + ch).take(20)
            st = st + (k to it.at); changed = true
        }
        return if (changed) copy(favourites = fav, places = pl, done = dn, channels = ch, stamps = st) else this
    }

    companion object {
        fun key(source: String, id: String) = "$source/$id"
        fun now() = System.currentTimeMillis()
    }
}
