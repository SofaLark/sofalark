package com.sofalark.core

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream

/** How the app's own files look: small ones as JSON, the big ones (a source's titles, the guide) packed. */
object Store {
    // MARK: small files

    fun sources(l: List<Source>) = Json.write(l.map { s ->
        val p = when (val x = s.place) {
            is Place.Web -> mapOf("web" to x.address); is Place.File -> mapOf("file" to x.name)
            is Place.Service -> mapOf("server" to x.server, "user" to x.user); Place.Demo -> mapOf("demo" to true)
        }
        mapOf("id" to s.id, "name" to s.name, "guide" to s.guide, "backup" to s.backup) + p
    })
    fun sources(text: String): List<Source> = Json.list(parse(text)).mapNotNull { o ->
        val place = Json.string(o["web"])?.let { Place.Web(it) } ?: Json.string(o["file"])?.let { Place.File(it) }
            ?: Json.string(o["server"])?.let { Place.Service(it, o["user"] as? String ?: "") } ?: if (o["demo"] == true) Place.Demo else return@mapNotNull null
        Source(o["name"] as? String ?: "", place, Json.string(o["guide"]), Json.string(o["id"]) ?: return@mapNotNull null, Json.string(o["backup"]))
    }

    fun history(h: History) = Json.write(mapOf("favourites" to h.favourites, "places" to h.places, "done" to h.done, "channels" to h.channels, "locked" to h.locked, "pinned" to h.pinned, "hidden" to h.hidden, "stamps" to h.stamps,
        "watched" to h.watched.map { w -> mapOf("source" to w.source, "entry" to entry(w.entry), "episode" to w.episode?.let(::episode), "seconds" to w.seconds, "length" to w.length, "at" to w.at) }))
    fun history(text: String): History {
        val o = Json.map(parse(text)) ?: return History()
        fun words(k: String) = (o[k] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
        return History(words("favourites"), Json.list(o["watched"]).mapNotNull { w ->
            History.Watched(Json.string(w["source"]) ?: return@mapNotNull null, entry(Json.map(w["entry"]) ?: return@mapNotNull null) ?: return@mapNotNull null, Json.map(w["episode"])?.let(::episode),
                Json.double(w["seconds"]) ?: 0.0, Json.double(w["length"]) ?: 0.0, Json.long(w["at"]) ?: 0)
        }, Json.map(o["places"])?.entries?.mapNotNull { (k, v) -> Json.double(v)?.let { k.toString() to it } }?.toMap() ?: emptyMap(),
            words("done").toSet(), words("channels"), words("locked").toSet(), words("pinned"), words("hidden").toSet(),
            Json.map(o["stamps"])?.entries?.mapNotNull { (k, v) -> Json.long(v)?.let { k.toString() to it } }?.toMap() ?: emptyMap())
    }
    private fun parse(text: String) = try { Json.parse(text.byteInputStream()) } catch (e: java.io.IOException) { null }
    private fun entry(e: Entry) = mapOf("id" to e.id, "kind" to e.kind.word, "title" to e.title, "group" to e.group, "art" to e.art, "ending" to e.ending, "year" to e.year, "rating" to e.rating, "address" to e.address, "agent" to e.agent)
    private fun entry(o: Map<*, *>): Entry? {
        return Entry(Json.string(o["id"]) ?: return null, Kind.entries.firstOrNull { it.word == o["kind"] } ?: return null, o["title"] as? String ?: "", o["group"] as? String ?: "",
        Json.string(o["art"]), ending = Json.string(o["ending"]), year = Json.string(o["year"]), rating = Json.double(o["rating"]), address = Json.string(o["address"]), agent = Json.string(o["agent"]))
    }
    private fun episode(e: Episode) = mapOf("id" to e.id, "season" to e.season, "number" to e.number, "title" to e.title, "ending" to e.ending, "art" to e.art, "seconds" to e.seconds, "address" to e.address)
    private fun episode(o: Map<*, *>) = Episode(Json.string(o["id"]) ?: "", Json.int(o["season"]) ?: 1, Json.int(o["number"]) ?: 0, o["title"] as? String ?: "", Json.string(o["ending"]), null, Json.string(o["art"]), Json.double(o["seconds"]), Json.string(o["address"]))

    // MARK: big files

    private const val CATALOGUE = 0x534C4302
    private const val GUIDE = 0x534C4701
    private fun DataOutputStream.text(s: String?) { if (s == null) writeInt(-1) else { val b = s.toByteArray(); writeInt(b.size); write(b) } }
    private fun DataInputStream.text(): String? {
        val n = readInt()
        if (n < 0) return null
        if (n > 1_000_000) throw java.io.IOException("damaged")
        val b = ByteArray(n); readFully(b); return String(b)
    }
    private fun DataInputStream.word() = text() ?: ""

    fun write(c: Catalogue, to: OutputStream) = DataOutputStream(to.buffered(65536)).use { d ->
        d.writeInt(CATALOGUE); d.text(c.guide)
        d.writeInt(c.groups.size); for (g in c.groups) { d.text(g.id); d.text(g.name); d.writeByte(g.kind.ordinal) }
        d.writeInt(c.entries.size)
        for (e in c.entries) {
            d.text(e.id); d.writeByte(e.kind.ordinal); d.text(e.title); d.text(e.group); d.text(e.art); d.writeInt(e.number ?: Int.MIN_VALUE); d.text(e.guideId); d.text(e.ending); d.text(e.year)
            d.writeDouble(e.rating ?: -1.0); d.writeLong(e.added ?: Long.MIN_VALUE); d.text(e.address); d.text(e.agent); d.writeInt(e.tmdb ?: 0); d.text(e.cast)
        }
        d.writeInt(c.episodes.size)
        for ((k, l) in c.episodes) { d.text(k); d.writeInt(l.size); for (e in l) { d.text(e.id); d.writeInt(e.season); d.writeInt(e.number); d.text(e.title); d.text(e.ending); d.text(e.art); d.text(e.address) } }
    }
    /** null: there is none, or it is damaged or from another version. Then it is loaded anew. */
    fun catalogue(from: InputStream): Catalogue? = whole(from, CATALOGUE) { d ->
        val guide = d.text(); val names = HashMap<String, String>()
        fun same(s: String) = names.getOrPut(s) { s } // the same few group names thousands of times
        val groups = List(d.readInt()) { Group(same(d.word()), d.word(), Kind.entries[d.readByte().toInt()]) }
        val entries = List(d.readInt()) {
            val id = d.word(); val k = Kind.entries[d.readByte().toInt()]; val t = d.word(); val g = same(d.word()); val art = d.text(); val n = d.readInt(); val gid = d.text(); val end = d.text()?.let(::same); val y = d.text()?.let(::same)
            val r = d.readDouble(); val add = d.readLong(); val a = d.text(); val ag = d.text(); val tm = d.readInt(); val cast = d.text()
            Entry(id, k, t, g, art, n.takeIf { it != Int.MIN_VALUE }, gid, end, y, r.takeIf { it >= 0 }, add.takeIf { it != Long.MIN_VALUE }, a, ag, tm.takeIf { it > 0 }, cast)
        }
        val eps = LinkedHashMap<String, List<Episode>>()
        repeat(d.readInt()) { val k = d.word(); eps[k] = List(d.readInt()) { Episode(d.word(), d.readInt(), d.readInt(), d.word(), d.text(), null, d.text(), null, d.text()) } }
        Catalogue(groups, entries, eps, guide)
    }
    fun write(g: Guide, to: OutputStream) = DataOutputStream(to.buffered(65536)).use { d ->
        d.writeInt(GUIDE)
        d.writeInt(g.names.size); for ((k, v) in g.names) { d.text(k); d.text(v) }
        d.writeInt(g.programmes.size)
        for ((k, l) in g.programmes) { d.text(k); d.writeInt(l.size); for (p in l) { d.text(p.title); d.text(p.text); d.writeLong(p.start); d.writeLong(p.end) } }
    }
    fun guide(from: InputStream): Guide? = whole(from, GUIDE) { d ->
        val names = HashMap<String, String>(); repeat(d.readInt()) { val k = d.word(); names[k] = d.word() }
        val all = HashMap<String, List<Programme>>(); repeat(d.readInt()) { val k = d.word(); all[k] = List(d.readInt()) { Programme(d.word(), d.text(), d.readLong(), d.readLong()) } }
        Guide(all, names)
    }
    private fun <T> whole(from: InputStream, mark: Int, f: (DataInputStream) -> T): T? = try {
        DataInputStream(from.buffered(65536)).use { if (it.readInt() == mark) f(it) else null }
    } catch (e: java.io.IOException) { null } catch (e: IndexOutOfBoundsException) { null } catch (e: IllegalArgumentException) { null }

    /** All or nothing: a phone that is switched off while writing keeps the old file. */
    fun replace(f: File, write: (OutputStream) -> Unit) {
        val t = File(f.path + ".new")
        t.outputStream().use(write)
        if (!t.renameTo(f)) { f.delete(); t.renameTo(f) }
    }
}
