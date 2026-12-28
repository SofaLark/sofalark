package com.sofalark.core

import java.util.Locale

/** Groups that begin with the same country or language ("USA | News", "[EN] Kids", "UK Sports") belong together. */
object Regions {
    class Region(val name: String, val groups: List<Group>)

    /** A word and then a sign that parts it from the rest, or a short one in capitals. */
    private val parted = Regex("^\\p{L}{2,12}(?=\\s*[|┃:/\\-–—·•»>\\])])")
    private val capitals = Regex("^\\p{Lu}{2,4}(?=\\s)")
    private val before = Regex("^[^\\p{L}\\p{N}]+")

    fun prefix(name: String): String = name.replaceFirst(before, "").trim().let { s -> (parted.find(s) ?: capitals.find(s))?.value ?: "" }

    /** In the order in which each first appears. A beginning that only one group has is none; those come last, as "Other". Empty when there are none at all. */
    fun of(groups: List<Group>): List<Region> {
        val by = groups.groupBy { prefix(it.name).lowercase(Locale.ROOT) }
        val (together, alone) = by.entries.partition { it.key.isNotEmpty() && it.value.size > 1 }
        if (together.isEmpty()) return emptyList()
        val out = together.map { (k, l) -> Region(if (k.length <= 4) k.uppercase(Locale.ROOT) else k.replaceFirstChar { it.uppercase(Locale.ROOT) }, l) }
        val rest = alone.flatMap { it.value }.toSet()
        return if (rest.isEmpty()) out else out + Region("Other", groups.filter { it in rest })
    }
}
