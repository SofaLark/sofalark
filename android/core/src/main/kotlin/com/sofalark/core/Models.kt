package com.sofalark.core

import java.util.UUID

enum class Kind(val word: String) { LIVE("live"), MOVIE("movie"), SERIES("series") }

/** Where a source's channels and films come from. */
sealed interface Place {
    /** A playlist on the web (M3U). */
    data class Web(val address: String) : Place
    /** A playlist file the viewer picked; the app keeps its own copy under this name. */
    data class File(val name: String) : Place
    /** A service that is signed in to (Xtream Codes compatible). The password is not in here. */
    data class Service(val server: String, val user: String) : Place
    /** The free films that come with the app. */
    data object Demo : Place
}

/** A place the viewer's own videos and channels come from. */
data class Source(val name: String, val place: Place, val guide: String? = null, val id: String = UUID.randomUUID().toString(),
    /** Services only: a second address with the same account, for when the first one doesn't answer. */
    val backup: String? = null)

data class Group(val id: String, val name: String, val kind: Kind)

/** A channel, a movie or a series. */
data class Entry(
    /** Unique within its source and the same after a refresh. */
    val id: String, val kind: Kind, val title: String, val group: String, val art: String? = null, val number: Int? = null,
    val guideId: String? = null,
    /** File ending of a movie ("mkv"). */
    val ending: String? = null, val year: String? = null, val rating: Double? = null,
    /** When it was added, seconds since 1970. */
    val added: Long? = null,
    /** Playlists only: services get their addresses from [Login.address]. */
    val address: String? = null, val agent: String? = null,
    /** The number of the title at themoviedb.org, when the source sends it. */
    val tmdb: Int? = null,
    /** Who plays in it, when the source's list says so ("Jane Doe, John Roe"). */
    val cast: String? = null,
)

data class Episode(
    val id: String, val season: Int, val number: Int, val title: String, val ending: String? = null, val plot: String? = null,
    val art: String? = null, val seconds: Double? = null, val address: String? = null,
)

/** What a movie's or series' own page shows. */
data class Details(
    val plot: String? = null, val cast: String? = null, val director: String? = null, val genre: String? = null, val year: String? = null,
    val seconds: Double? = null, val backdrop: String? = null, val rating: Double? = null, val episodes: List<Episode> = emptyList(),
) {
    val seasons: List<Int> get() = episodes.map { it.season }.distinct().sorted()
    fun season(n: Int) = episodes.filter { it.season == n }.sortedBy { it.number }
    fun after(e: Episode): List<Episode> {
        val all = episodes.sortedWith(ORDER)
        val i = all.indexOfFirst { it.id == e.id }
        return if (i < 0) emptyList() else all.drop(i + 1)
    }
    companion object { val ORDER: Comparator<Episode> = compareBy({ it.season }, { it.number }) }
}

/** Everything one source offers. */
class Catalogue(
    val groups: List<Group> = emptyList(), val entries: List<Entry> = emptyList(),
    /** Playlists only: the episodes found, by series id. Services are asked when a series is opened. */
    val episodes: Map<String, List<Episode>> = emptyMap(),
    /** Address of the TV guide the playlist names. */
    val guide: String? = null,
) {
    fun groups(k: Kind) = groups.filter { it.kind == k }
    fun entries(k: Kind) = entries.filter { it.kind == k }
    val isEmpty get() = entries.isEmpty()
}

/** Times are seconds since 1970. */
data class Programme(val title: String, val text: String?, val start: Long, val end: Long) {
    fun progress(now: Long): Float = if (end > start) ((now - start).toFloat() / (end - start)).coerceIn(0f, 1f) else 0f
}

/** Something went wrong, in words for the viewer. */
sealed class SourceError(override val message: String) : Exception(message) {
    data object BadAddress : SourceError("This address isn't complete. It should start with http:// or https://.") { private fun readResolve(): Any = BadAddress }
    data object WrongLogin : SourceError("The server didn't accept this username and password. Check both, including capital letters.") { private fun readResolve(): Any = WrongLogin }
    data class NotActive(val said: String) : SourceError("The server says this account is “$said”. Ask whoever runs it.")
    data class Expired(val at: Long, val day: String) : SourceError("This account ran out on $day. Ask whoever runs it to renew it.")
    data object NotAPlaylist : SourceError("There is no playlist at this address. It should be an M3U file.") { private fun readResolve(): Any = NotAPlaylist }
    data object NotAService : SourceError("This server answered, but not the way a media service does. Check the server address.") { private fun readResolve(): Any = NotAService }
    data class Server(val code: Int) : SourceError("The server answered with error $code. Try again later or check the address.")
    data object Empty : SourceError("This playlist has nothing in it.") { private fun readResolve(): Any = Empty }
    data class Offline(val why: String) : SourceError("The server couldn't be reached ($why). Check the address and your connection.")
}
