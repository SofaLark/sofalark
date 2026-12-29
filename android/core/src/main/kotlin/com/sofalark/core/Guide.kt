package com.sofalark.core

import java.io.BufferedInputStream
import java.io.IOException
import java.io.InputStream
import java.io.InputStreamReader
import java.util.zip.GZIPInputStream

/** What is on, by channel. */
class Guide(
    /** By guide name in small letters; sorted by start. */
    val programmes: Map<String, List<Programme>> = emptyMap(),
    /** Channel names the guide gives, for playlists whose channels carry no guide name. */
    internal val names: Map<String, String> = emptyMap(),
) {
    val isEmpty get() = programmes.isEmpty()
    /** Where most channels' programmes end: the middle one of all. A few that go on for days don't hide that the rest is over at noon. */
    val typicalEnd: Long by lazy { programmes.values.mapNotNull { it.lastOrNull()?.end }.sorted().let { if (it.isEmpty()) 0 else it[it.size / 2] } }
    /**
     * Whether to get the guide again. [age] in seconds; [stuck]: how long ago a fresh copy didn't reach further than the one before it.
     * [dear]: over mobile data, where a big file costs the viewer something.
     */
    fun isOld(age: Long, now: Long, dear: Boolean, stuck: Long = Long.MAX_VALUE) = isEmpty || age > 12 * 3600 || !dear && (age > 2 * 3600 || age > 1800 && typicalEnd < now + 12 * 3600 && stuck > 3 * 3600)
    fun list(e: Entry): List<Programme> = e.guideId?.let { programmes[it.lowercase()] } ?: names[plain(e.title)]?.let { programmes[it] } ?: emptyList()
    fun now(e: Entry, at: Long) = now(list(e), at)
    fun next(e: Entry, at: Long) = list(e).let { l -> after(l, at).let { l.getOrNull(it) } }

    companion object {
        /** Of two lists for the same channel the one that reaches further. */
        fun longer(a: List<Programme>, b: List<Programme>) = if ((b.lastOrNull()?.end ?: 0) > (a.lastOrNull()?.end ?: 0)) b else a
        private fun after(l: List<Programme>, at: Long): Int { var lo = 0; var hi = l.size; while (lo < hi) { val m = (lo + hi) / 2; if (l[m].start <= at) lo = m + 1 else hi = m }; return lo }
        fun now(l: List<Programme>, at: Long): Programme? = l.getOrNull(after(l, at) - 1)?.takeIf { it.end > at }

        private val country = Regex("^[a-z]{2,3}\\s*[:|\\-]\\s*")
        private val filler = setOf("hd", "fhd", "uhd", "sd", "4k", "hevc", "h265", "raw")
        /** "UK: BBC One FHD" and "BBC One" are the same channel. */
        fun plain(s: String): String {
            val t = s.lowercase().replaceFirst(country, "")
            val out = StringBuilder(); var i = 0
            while (i < t.length) {
                var j = i
                while (j < t.length && (t[j].isLetterOrDigit() || t[j] == '+')) j++
                if (j > i) { val w = t.substring(i, j); if (w !in filler) out.append(w) }
                i = j + 1
            }
            return out.toString()
        }

        /** "20261222183000 -0400" (seconds and zone may be missing: then it is UTC). */
        fun date(s: String): Long? {
            fun num(a: Int, n: Int): Int? {
                if (s.length < a + n) return null
                var v = 0
                for (i in a until a + n) { if (s[i] !in '0'..'9') return null; v = v * 10 + (s[i] - '0') }
                return v
            }
            val y = num(0, 4) ?: return null; val mo = num(4, 2) ?: return null; val d = num(6, 2) ?: return null
            val h = num(8, 2) ?: return null; val mi = num(10, 2) ?: return null; val sec = num(12, 2) ?: 0
            if (mo !in 1..12 || d !in 1..31) return null
            // days since 1970 (Howard Hinnant's civil calendar formula)
            val yy = if (mo <= 2) y - 1 else y; val era = yy / 400; val yoe = yy - era * 400
            val doy = (153 * (mo + (if (mo > 2) -3 else 9)) + 2) / 5 + d - 1; val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            var t = (era * 146097L + doe - 719468) * 86400 + h * 3600 + mi * 60 + sec
            val z = s.indexOfAny(charArrayOf('+', '-'))
            if (z >= 0) num(z + 1, 2)?.let { zh -> val off = zh * 3600L + (num(z + 3, 2) ?: 0) * 60; t -= if (s[z] == '-') -off else off }
            return t
        }

        /**
         * Reads an XMLTV file, packed or not, keeping what runs between [from] and [to] on the [channels] we have. The file may be
         * hundreds of megabytes, so it is read piece by piece and never kept whole.
         */
        fun read(input: InputStream, from: Long, to: Long, channels: List<Entry>? = null): Guide {
            val ids = channels?.mapNotNullTo(HashSet()) { it.guideId?.lowercase() }
            val titles = channels?.mapTo(HashSet()) { plain(it.title) }
            val out = HashMap<String, ArrayList<Programme>>(); val names = HashMap<String, String>()
            var channel = ""; var start = 0L; var end = 0L; var on = false; var inName = false
            var title = ""; var text = ""; val take = StringBuilder()
            try {
                val b = BufferedInputStream(input, 65536)
                b.mark(4); val m = b.read() or (b.read() shl 8); b.reset()
                Xml(if (m == 0x8b1f) UpToTheBreak(GZIPInputStream(b, 65536)) else b).run(
                    open = { tag, a ->
                        when (tag) {
                            "channel" -> channel = (a("id") ?: "").lowercase()
                            "display-name" -> { inName = true; take.setLength(0) }
                            "programme" -> {
                                channel = (a("channel") ?: "").lowercase(); title = ""; text = ""
                                val s = a("start")?.let(::date); val e = a("stop")?.let(::date)
                                on = s != null && e != null && e > from && s < to && e > s && channel.isNotEmpty() && (ids == null || channel in ids)
                                if (on) { start = s!!; end = e!! }
                            }
                            "title", "desc" -> take.setLength(0)
                        }
                        inName || on
                    },
                    text = { take.append(it) },
                    close = { tag ->
                        when (tag) {
                            "display-name" -> {
                                inName = false
                                val n = plain(take.toString())
                                if (n.isNotEmpty() && n !in names && (titles == null || n in titles)) { names[n] = channel; ids?.add(channel) }
                            }
                            "title" -> if (on && title.isEmpty()) title = Playlist.clean(take.toString())
                            "desc" -> if (on && text.isEmpty()) text = take.toString().trim().take(400)
                            "programme" -> { if (on && title.isNotEmpty()) out.getOrPut(channel) { ArrayList() }.add(Programme(title, text.ifEmpty { null }, start, end)); on = false }
                        }
                    })
            } catch (e: IOException) { if (out.isEmpty()) throw SourceError.NotAPlaylist } // a guide that breaks off half way is still worth showing
            for (l in out.values) l.sortBy { it.start }
            return Guide(out, names)
        }
    }

    /** A packed file that is cut off ends where it breaks, instead of taking what was read before down with it. */
    private class UpToTheBreak(private val of: InputStream) : InputStream() {
        override fun read(): Int = try { of.read() } catch (e: IOException) { -1 }
        override fun read(b: ByteArray, from: Int, n: Int): Int = try { of.read(b, from, n) } catch (e: IOException) { -1 }
    }

    /** As much XML as a TV guide needs. */
    private class Xml(input: InputStream) {
        private val b = BufferedInputStream(input, 65536)
        private val r: InputStreamReader
        private val buf = CharArray(65536); private var n = 0; private var p = 0
        init {
            b.mark(300)
            val head = ByteArray(200); var k = 0
            while (k < 200) { val x = b.read(head, k, 200 - k); if (x < 0) break; k += x }
            b.reset()
            val h = String(head, 0, k, Charsets.ISO_8859_1).substringBefore("?>").lowercase()
            r = InputStreamReader(b, if ("iso-8859-1" in h || "windows-1252" in h) charset("windows-1252") else Charsets.UTF_8)
        }
        private fun next(): Int { if (p == n) { n = r.read(buf); p = 0; if (n <= 0) { n = 0; return -1 } }; return buf[p++].code }

        fun run(open: (String, (String) -> String?) -> Boolean, text: (String) -> Unit, close: (String) -> Unit) {
            val s = StringBuilder(); var want = false; var tags = 0
            while (true) {
                var c: Int
                s.setLength(0)
                while (true) { c = next(); if (c < 0 || c == '<'.code) break; if (want) s.append(c.toChar()) }
                if (want && s.isNotEmpty()) text(unescape(s))
                if (c < 0) { if (tags == 0) throw IOException("no XML"); return }
                s.setLength(0)
                var quote = 0
                while (true) {
                    c = next()
                    if (c < 0) throw IOException("cut off")
                    if (quote != 0) { if (c == quote) quote = 0 }
                    else if (c == '>'.code) {
                        if (s.startsWith("!--") && !(s.length >= 5 && s.endsWith("--"))) { s.append('>'); continue }
                        if (s.startsWith("![CDATA[") && !s.endsWith("]]")) { s.append('>'); continue }
                        break
                    }
                    else if ((c == '"'.code || c == '\''.code) && s.isNotEmpty() && s[0] != '!' && s[0] != '/') quote = c
                    s.append(c.toChar())
                    if (s.length > 200_000) throw IOException("no XML")
                }
                if (s.startsWith("![CDATA[")) { if (want) text(s.substring(8, s.length - 2)); continue }
                if (s.isEmpty() || s[0] == '!' || s[0] == '?') continue
                tags++
                if (s[0] == '/') { close(s.substring(1).trim()); continue }
                val empty = s.last() == '/'
                var e = 0
                while (e < s.length && !s[e].isWhitespace() && s[e] != '/') e++
                val tag = s.substring(0, e)
                want = open(tag) { attribute(s, it) }
                if (empty) close(tag)
            }
        }
        private fun attribute(s: StringBuilder, name: String): String? {
            var i = 0
            while (true) {
                i = s.indexOf(name, i)
                if (i < 1) return null
                var j = i + name.length
                if (!s[i - 1].isWhitespace()) { i = j; continue }
                while (j < s.length && s[j].isWhitespace()) j++
                if (j >= s.length || s[j] != '=') { i = j; continue }
                j++
                while (j < s.length && s[j].isWhitespace()) j++
                if (j >= s.length) return null
                val end = s.indexOf(s[j].toString(), j + 1)
                return if (end < 0) null else unescape(s.substring(j + 1, end))
            }
        }
        private fun unescape(s: CharSequence): String {
            if ('&' !in s) return s.toString()
            val o = StringBuilder(); var i = 0
            while (i < s.length) {
                val e = if (s[i] == '&') s.indexOf(';', i) else -1
                if (e < 0 || e - i > 10) { o.append(s[i]); i++; continue }
                val w = s.substring(i + 1, e)
                val c = when (w) {
                    "amp" -> 38; "lt" -> 60; "gt" -> 62; "quot" -> 34; "apos" -> 39; "nbsp" -> 160
                    else -> if (w.startsWith("#x") || w.startsWith("#X")) w.substring(2).toIntOrNull(16) else if (w.startsWith("#")) w.substring(1).toIntOrNull() else null
                }
                if (c == null || !Character.isValidCodePoint(c)) { o.append('&'); i++ } else { o.appendCodePoint(c); i = e + 1 }
            }
            return o.toString()
        }
    }
}
