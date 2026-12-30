package com.sofalark.core

import java.io.IOException
import java.io.InputStream
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Opens an address. The app does it over the network, the tests hand out made-up answers. Called away from the main thread. */
fun interface Fetcher { fun open(address: String): InputStream }

/**
 * A media service with a username and password (Xtream Codes compatible servers). [server] and [backup] have gone through [base].
 * When [server] doesn't answer, [backup] is asked the same, and [turned] is told if that worked.
 */
class Login(val server: String, user: String, password: String, private val fetcher: Fetcher, val backup: String? = null, private val turned: (String) -> Unit = {}) {
    val user = user.trim()
    val password = password.trim()

    data class Account(val ends: Long?, val streams: Int?, val trial: Boolean)
    class InPlaylist(val server: String, val user: String, val password: String)

    companion object {
        private val shape = Regex("^(https?)://(?:[^/?#@]*@)?((?:\\[[0-9a-fA-F:.]+]|[^/?#:@\\s]+)(?::\\d{1,5})?)([^?#]*)(?:\\?([^#]*))?(?:#.*)?$", RegexOption.IGNORE_CASE)

        /** What people type or paste ("example.com:8080/", "http://example.com/get.php?username=…") as the server's plain address. */
        fun base(typed: String): String? {
            var s = typed.trim()
            if (s.isEmpty()) return null
            if (!s.contains("://")) s = "http://$s"
            val m = shape.find(s)?.groupValues ?: return null
            val host = m[2].substringBeforeLast(':').ifEmpty { m[2] }
            if (!m[2].contains('.') && !host.equals("localhost", true) && !m[2].startsWith("[")) return null
            var path = m[3].trimEnd('/')
            for (end in listOf("/player_api.php", "/get.php", "/xmltv.php", "/panel_api.php")) path = path.removeSuffix(end)
            return m[1].lowercase() + "://" + m[2] + path.trimEnd('/')
        }
        fun host(address: String): String? = shape.find(address)?.groupValues?.get(2)?.let { if (it.startsWith("[")) it.substringBefore(']') + "]" else it.substringBefore(':') }

        /** The server an address belongs to. */
        fun root(address: String) = (base(address) ?: address).substringBefore("/live/").substringBefore("/movie/").substringBefore("/series/")
        /** A playlist address of such a service holds the login: ("http://…/get.php?username=a&password=b"). */
        fun inPlaylist(address: String): InPlaylist? {
            val m = shape.find(address.trim())?.groupValues ?: return null
            if (!m[3].endsWith("/get.php")) return null
            val q = m[4].split("&").associate { it.substringBefore('=') to unescaped(it.substringAfter('=', "")) }
            val u = q["username"]?.ifEmpty { null } ?: return null
            return InPlaylist(base(address) ?: return null, u, q["password"] ?: return null)
        }
        private fun unescaped(s: String) = try { java.net.URLDecoder.decode(s, "UTF-8") } catch (e: IllegalArgumentException) { s }
        fun escaped(s: String): String = buildString {
            for (b in s.toByteArray()) {
                val c = (b.toInt() and 255).toChar()
                if (c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in "-._~") append(c) else append(String.format("%%%02X", b.toInt() and 255))
            }
        }
    }

    private fun api(action: String?, vararg extra: Pair<String, String>) = buildString {
        append(server).append("/player_api.php?username=").append(escaped(user)).append("&password=").append(escaped(password))
        if (action != null) append("&action=").append(action)
        for ((k, v) in extra) append('&').append(k).append('=').append(escaped(v))
    }
    val guide get() = "$server/xmltv.php?username=${escaped(user)}&password=${escaped(password)}"

    /** Where a channel or movie plays from. Channels: in pieces ([hls]), or the plain stream. */
    fun address(e: Entry, hls: Boolean = false): String? = when (e.kind) {
        Kind.LIVE -> stream("live", e.id.drop(2), if (hls) "m3u8" else "ts")
        Kind.MOVIE -> stream("movie", e.id.drop(2), e.ending ?: "mp4")
        Kind.SERIES -> null
    }
    fun address(e: Episode) = stream("series", e.id, e.ending ?: "mp4")
    /**
     * Everywhere it can be had, in the order to try. Channels in pieces (HLS) first, as on iPhones: those come at once and survive a
     * weak connection, while services are slow to hand out the plain stream, or let it hang.
     */
    fun addresses(e: Entry): List<String> = listOfNotNull(if (e.kind == Kind.LIVE) address(e, hls = true) else null, address(e)).let { it + it.mapNotNull(::other) }
    fun addresses(e: Episode): List<String> = listOfNotNull(address(e), other(address(e)))
    /** The same at the backup server. */
    private fun other(address: String) = backup?.let { it + address.removePrefix(server) }
    private fun stream(kind: String, id: String, ending: String) = "$server/$kind/${escaped(user)}/${escaped(password)}/${escaped(id)}.${escaped(ending)}"

    fun check(now: Long = System.currentTimeMillis() / 1000): Account {
        fun info(a: String) = Json.map(Json.map(json(a))?.get("user_info")) ?: throw SourceError.NotAService
        val info = try { info(api(null)) } catch (e: SourceError.NotAService) { info(other(api(null)) ?: throw e).also { turned(backup!!) } } // "We'll be back soon"
        if (Json.int(info["auth"]) == 0) throw SourceError.WrongLogin
        val ends = Json.long(info["exp_date"])
        if (ends != null && ends < now) throw SourceError.Expired(ends, DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).format(Instant.ofEpochSecond(ends).atZone(ZoneId.systemDefault())))
        Json.string(info["status"])?.let { if (it.lowercase() !in listOf("active", "trial")) throw SourceError.NotActive(it) }
        return Account(ends, Json.int(info["max_connections"]), Json.int(info["is_trial"]) == 1)
    }

    /** One part of the service at a time, so channels can show before thousands of movies have arrived. */
    fun load(kind: Kind): Pair<List<Group>, List<Entry>> {
        val names = when (kind) {
            Kind.LIVE -> "get_live_categories" to "get_live_streams"
            Kind.MOVIE -> "get_vod_categories" to "get_vod_streams"
            Kind.SERIES -> "get_series_categories" to "get_series"
        }
        val groups = ArrayList<Group>()
        each(api(names.first)) { o ->
            val id = Json.string(o["category_id"]); val n = Json.string(o["category_name"])
            if (id != null && n != null) groups.add(Group("${kind.word}:$id", Playlist.clean(n), kind))
        }
        val known = groups.mapTo(HashSet()) { it.id }; val seen = HashSet<String>(); var stray = false
        val entries = ArrayList<Entry>()
        each(api(names.second)) { o ->
            val e = entry(o, kind) ?: return@each
            if (!seen.add(e.id)) return@each
            if (e.group in known) entries.add(e) else { stray = true; entries.add(e.copy(group = "${kind.word}:other")) }
        }
        if (kind == Kind.LIVE) entries.sortBy { it.number ?: Int.MAX_VALUE }
        if (stray) groups.add(Group("${kind.word}:other", "Other", kind))
        return groups to entries
    }

    /** The channels of one group as they are called now. In sports groups the name is the match that is on. */
    fun channels(group: String): List<Entry> {
        val out = ArrayList<Entry>(); val seen = HashSet<String>()
        each(api("get_live_streams", "category_id" to group.substringAfter(':'))) { o -> entry(o, Kind.LIVE)?.let { if (seen.add(it.id)) out.add(it.copy(group = group)) } }
        return out.apply { sortBy { it.number ?: Int.MAX_VALUE } }
    }

    private fun entry(o: Map<*, *>, kind: Kind): Entry? {
        val id = Json.string(o[if (kind == Kind.SERIES) "series_id" else "stream_id"]) ?: return null
        val name = Playlist.clean(Json.string(o["name"]) ?: Json.string(o["title"]) ?: return null)
        val group = "${kind.word}:" + (Json.string(o["category_id"]) ?: (o["category_ids"] as? List<*>)?.firstOrNull()?.let { Json.string(it) } ?: "")
        val art = Json.web(o[if (kind == Kind.SERIES) "cover" else "stream_icon"])
        if (kind == Kind.LIVE) return Entry("l:$id", kind, name, group, art, Json.int(o["num"]), Json.string(o["epg_channel_id"]))
        val y = Playlist.year(name)
        return Entry((if (kind == Kind.MOVIE) "m:" else "s:") + id, kind, y.first, group, art,
            ending = if (kind == Kind.MOVIE) Json.string(o["container_extension"])?.lowercase() else null,
            year = Json.string(o["year"]) ?: y.second ?: Json.string(o["releaseDate"])?.take(4),
            rating = Json.double(o["rating"])?.takeIf { it > 0 }, added = Json.long(o[if (kind == Kind.MOVIE) "added" else "last_modified"]),
            tmdb = (Json.int(o["tmdb"]) ?: Json.int(o["tmdb_id"]))?.takeIf { it > 0 }, cast = (Json.string(o["cast"]) ?: Json.string(o["actors"]))?.trim()?.take(600)?.ifEmpty { null })
    }

    fun details(e: Entry): Details {
        val id = e.id.drop(2)
        val o = Json.map(json(if (e.kind == Kind.SERIES) api("get_series_info", "series_id" to id) else api("get_vod_info", "vod_id" to id))) ?: emptyMap<Any, Any>()
        val i = Json.map(o["info"]) ?: emptyMap<Any, Any>()
        val list = ArrayList<Episode>()
        if (e.kind == Kind.SERIES) {
            // {"1": [...], "2": [...]} or [[...], [...]]
            val lists: List<Pair<Int?, List<*>>> = when (val x = o["episodes"]) {
                is Map<*, *> -> x.map { (k, v) -> k.toString().toIntOrNull() to (v as? List<*> ?: emptyList<Any>()) }
                is List<*> -> x.map { null to (it as? List<*> ?: listOf(it)) }
                else -> emptyList()
            }
            for ((key, l) in lists) for (x in l) {
                if (x !is Map<*, *>) continue
                val eid = Json.string(x["id"]) ?: continue
                val more = Json.map(x["info"]) ?: emptyMap<Any, Any>()
                val n = Json.int(x["episode_num"]) ?: 0
                val raw = Playlist.clean(Json.string(x["title"]) ?: "")
                list.add(Episode(eid, Json.int(x["season"]) ?: key ?: 1, n, Playlist.episode(raw)?.rest ?: raw.ifEmpty { "Episode $n" },
                    Json.string(x["container_extension"])?.lowercase(), Json.string(more["plot"]), Json.web(more["movie_image"]), Json.double(more["duration_secs"])?.takeIf { it > 0 }))
            }
            list.sortWith(Details.ORDER)
        }
        return Details(Json.string(i["plot"]) ?: Json.string(i["description"]), Json.string(i["cast"]) ?: Json.string(i["actors"]), Json.string(i["director"]), Json.string(i["genre"]),
            (Json.string(i["releasedate"]) ?: Json.string(i["releaseDate"]) ?: Json.string(i["release_date"]))?.take(4), Json.double(i["duration_secs"])?.takeIf { it > 0 },
            (i["backdrop_path"] as? List<*>)?.firstNotNullOfOrNull { Json.web(it) } ?: Json.web(i["backdrop_path"]) ?: Json.web(i["movie_image"]),
            Json.double(i["rating"])?.takeIf { it > 0 }, list)
    }

    /** The next few programmes of one channel, when the whole guide is not there (yet). */
    fun shortGuide(e: Entry, count: Int = 6): List<Programme> = programmes(api("get_short_epg", "stream_id" to e.id.drop(2), "limit" to "$count"))
    /** Everything the service knows of one channel. Some only answer the short question. */
    fun wholeGuide(e: Entry): List<Programme> = try { programmes(api("get_simple_data_table", "stream_id" to e.id.drop(2))) } catch (x: SourceError) { emptyList() }.ifEmpty { shortGuide(e, 20) }
    private fun programmes(address: String): List<Programme> =
        Json.list(Json.map(json(address))?.get("epg_listings")).mapNotNull { x ->
            val a = Json.long(x["start_timestamp"]); val b = Json.long(x["stop_timestamp"]); val t = Json.base64(x["title"])
            if (a == null || b == null || b <= a || t == null) null else Programme(t, Json.base64(x["description"]), a, b)
        }.sortedBy { it.start }

    private fun json(address: String): Any? = asService(open(address)) { JsonReader(it).value() }
    private fun each(address: String, f: (Map<*, *>) -> Unit) = asService(open(address)) { JsonReader(it).each(f) }
    private fun open(address: String): InputStream = try { fetcher.open(address) } catch (e: Exception) {
        // Not for a wrong password: the other server has the same accounts.
        val b = if (address.startsWith(server) && (e is IOException || e is SourceError.Offline || e is SourceError.Server)) other(address) else null
        (try { b?.let(fetcher::open) } catch (x: Exception) { null } ?: throw e).also { turned(backup!!) }
    }
    /** A connection that breaks while reading is not the same as an answer that makes no sense. */
    private inline fun <T> asService(input: InputStream, f: (InputStream) -> T): T = input.use {
        try { f(it) } catch (e: IOException) { if (e is java.net.SocketException || e is java.net.SocketTimeoutException) throw e else throw SourceError.NotAService }
    }
}
