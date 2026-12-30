package com.sofalark.core

/** A catalogue sorted for showing. Made away from the main thread: there can be tens of thousands of titles. */
class Shelves(c: Catalogue, locked: Set<String> = emptySet(), list: PlatformList = PlatformList.none, hidden: Set<String> = emptySet()) {
    private val open = if (locked.isEmpty()) c.entries else c.entries.filter { it.group !in locked }
    private val seen = if (hidden.isEmpty()) open else open.filter { it.group !in hidden }
    /** Netflix, Disney+ and so on (see [Platforms]). Their titles are in [byGroup] as well. */
    val platforms: Map<Kind, List<Group>>
    /** The source's groups within a platform, by the platform's id. */
    val inside: Map<String, List<Group>>
    val byGroup: Map<String, List<Entry>>
    val groups: Map<Kind, List<Group>>
    /** Also what is in hidden groups: a favourite is a choice of its own. Not what is locked. */
    val byId: Map<String, Entry> = HashMap<String, Entry>(open.size * 2).also { m -> for (e in open) m.putIfAbsent(e.id, e) }
    val newest: Map<Kind, List<Entry>>
    val search by lazy { Search(seen) }
    val people by lazy { People(seen) }
    val isEmpty = c.isEmpty

    init {
        val by: MutableMap<String, List<Entry>> = seen.groupByTo(HashMap()) { it.group }.toMutableMap()
        groups = c.groups.filter { it.id in by }.groupBy { it.kind }
        val made = HashMap<Kind, List<Group>>(); val within = HashMap<String, List<Group>>(); val fresh = HashMap<Kind, List<Entry>>()
        for (k in listOf(Kind.MOVIE, Kind.SERIES)) {
            val s = Platforms.shelves(k, seen, c.groups, list)
            for (x in s) { by[x.group.id] = x.entries; within[x.group.id] = x.inside }
            made[k] = s.map { it.group }
            fresh[k] = seen.filter { it.kind == k && it.added != null }.sortedByDescending { it.added }.take(20)
        }
        platforms = made; inside = within; byGroup = by; newest = fresh
    }

    fun titles(chosen: String): List<Entry>? {
        val (group, part) = parts(chosen)
        val all = byGroup[group] ?: return null
        return if (part == null) all else all.filter { it.group == part }
    }
    fun all(k: Kind): List<Entry> = (groups[k] ?: emptyList()).flatMap { byGroup[it.id] ?: emptyList() }

    companion object {
        val none = Shelves(Catalogue())
        /** A chosen group, or one of the source's groups within a platform: "movie:platform:Netflix|movie:12". */
        fun parts(id: String): Pair<String, String?> {
            val i = if (":platform:" in id) id.indexOf('|') else -1
            return if (i < 0) id to null else id.substring(0, i) to id.substring(i + 1)
        }
    }
}
