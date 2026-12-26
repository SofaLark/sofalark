package com.sofalark.core

import java.io.ByteArrayOutputStream
import java.io.InputStream

/** Reads M3U playlists: channels, movies and episodes ("Show S01E02"), with the tags that are in common use. */
object Playlist {
    private val films = setOf("mp4", "m4v", "mov", "mkv", "avi", "wmv", "flv", "mpg", "mpeg", "webm")

    fun read(input: InputStream): Catalogue {
        val groups = ArrayList<Group>(); val entries = ArrayList<Entry>(); val episodes = LinkedHashMap<String, MutableList<Episode>>()
        var guide: String? = null
        val groupsSeen = HashSet<String>(); val ids = HashMap<String, Int>()
        var info: Pair<Map<String, String>, String>? = null
        var groupLine: String? = null; var agent: String? = null
        var header = false; var anything = false

        fun add(name: String, k: Kind): String {
            val id = k.word + ":" + name
            if (groupsSeen.add(id)) groups.add(Group(id, name, k))
            return id
        }

        lines(input) { line ->
            if (line.startsWith("#")) {
                when {
                    line.startsWith("#EXTM3U") -> {
                        header = true
                        val a = attributes(line, 7).first
                        (a["url-tvg"] ?: a["x-tvg-url"] ?: a["tvg-url"])?.let { guide = it.split(",").first() }
                    }
                    line.startsWith("#EXTINF:") -> {
                        anything = true
                        var i = 8
                        while (i < line.length && (line[i] == '-' || line[i] == '.' || line[i] in '0'..'9')) i++
                        info = attributes(line, i)
                    }
                    line.startsWith("#EXTGRP:") -> groupLine = line.substring(8).trim()
                    line.startsWith("#EXTVLCOPT:http-user-agent=") -> agent = line.substring(27)
                    // the address of one stream, not a list of them
                    line.startsWith("#EXT-X-STREAM-INF") || line.startsWith("#EXT-X-TARGETDURATION") -> throw SourceError.NotAPlaylist
                }
                return@lines
            }
            val i = info ?: if (header) emptyMap<String, String>() to line.trimEnd('/').substringAfterLast('/') else null
            val myAgent = agent; val myGroup = groupLine
            info = null; agent = null; groupLine = null
            if (i == null || !line.contains("://")) return@lines
            val a = i.first
            val title = clean(i.second.ifEmpty { a["tvg-name"] ?: "Untitled" })
            val group = clean((a["group-title"]?.ifEmpty { null } ?: myGroup ?: "Other").substringBefore(';'))
            val path = pathOf(line); val ending = endingOf(path)
            val art = a["tvg-logo"]?.takeIf { it.contains("://") }
            val film = path.contains("/movie/") || path.contains("/series/") || ending in films

            val e = if (film) episode(title) else null
            if (e != null) {
                val sid = "s:" + group + "|" + e.show
                if (sid !in episodes) entries.add(Entry(sid, Kind.SERIES, e.show, add(group, Kind.SERIES), art))
                val all = episodes.getOrPut(sid) { ArrayList() }
                all.add(Episode("$sid|${e.season}|${e.number}|${all.size}", e.season, e.number, e.rest, ending, art = art, address = line))
                return@lines
            }
            val kind = if (film) Kind.MOVIE else Kind.LIVE
            var id = (if (film) "m:" else "l:") + group + "|" + title
            val count = (ids[id] ?: 0) + 1
            ids[id] = count
            if (count > 1) id += "#$count"
            val y = if (film) year(title) else title to null
            entries.add(Entry(id, kind, y.first, add(group, kind), art, a["tvg-chno"]?.toIntOrNull(), a["tvg-id"]?.ifEmpty { null },
                ending.ifEmpty { null }, y.second, address = line, agent = myAgent))
        }
        if (!header && !anything) throw SourceError.NotAPlaylist
        if (entries.isEmpty()) throw SourceError.Empty
        return Catalogue(groups, entries, episodes, guide)
    }

    private fun text(b: ByteArray, from: Int, to: Int): String {
        var a = from; var z = to
        if (z - a >= 3 && b[a] == 0xEF.toByte() && b[a + 1] == 0xBB.toByte() && b[a + 2] == 0xBF.toByte()) a += 3
        while (a < z && (b[a] == 32.toByte() || b[a] == 9.toByte())) a++
        while (z > a && (b[z - 1] == 32.toByte() || b[z - 1] == 9.toByte())) z--
        return String(b, a, z - a, Charsets.UTF_8)
    }

    /** Lines that aren't empty, without the space around them. */
    private inline fun lines(input: InputStream, f: (String) -> Unit) {
        val buf = ByteArray(65536); val rest = ByteArrayOutputStream(512)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            var start = 0
            for (i in 0 until n) if (buf[i] == 10.toByte() || buf[i] == 13.toByte()) {
                val s = if (rest.size() > 0) { rest.write(buf, start, i - start); val b = rest.toByteArray(); rest.reset(); text(b, 0, b.size) } else text(buf, start, i)
                start = i + 1
                if (s.isNotEmpty()) f(s)
            }
            // a "line" without an end is no playlist
            if (rest.size() < 1_000_000) rest.write(buf, start, n - start)
        }
        if (rest.size() > 0) { val b = rest.toByteArray(); val s = text(b, 0, b.size); if (s.isNotEmpty()) f(s) }
    }

    /** key="value" pairs and what follows the comma after them (the title may hold commas and quotes itself). */
    internal fun attributes(s: String, from: Int): Pair<Map<String, String>, String> {
        val out = HashMap<String, String>(); val n = s.length
        fun space(c: Char) = c == ' ' || c == '\t'
        var i = from
        while (i < n) {
            if (s[i] == ',') { i++; while (i < n && space(s[i])) i++; return out to s.substring(i) }
            if (space(s[i])) { i++; continue }
            val key = i
            while (i < n && s[i] != '=' && s[i] != ',' && !space(s[i])) i++
            val end = i
            if (i >= n || s[i] != '=') continue
            i++
            val quoted = i < n && s[i] == '"'
            if (quoted) i++
            val v = i
            while (i < n && (if (quoted) s[i] != '"' else s[i] != ',' && !space(s[i]))) i++
            if (i > v) out[s.substring(key, end).lowercase()] = s.substring(v, i)
            if (quoted && i < n) i++
        }
        return out to ""
    }

    fun clean(s: String): String {
        var before = ' '; var dirty = s.isNotEmpty() && s.last().isWhitespace()
        if (!dirty) for (c in s) { if (c != ' ' && c.isWhitespace() || c == ' ' && before == ' ') { dirty = true; break }; before = c }
        return if (dirty) s.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ") else s
    }

    internal fun endingOf(path: String): String {
        val dot = path.lastIndexOf('.')
        return if (dot < 0 || path.length - dot > 6 || path.indexOf('/', dot) >= 0) "" else path.substring(dot + 1).lowercase()
    }
    internal fun pathOf(address: String): String {
        val host = address.indexOf("://") + 3
        if (host < 3) return address
        val start = address.indexOf('/', host)
        if (start < 0) return ""
        val end = address.indexOfAny(charArrayOf('?', '#', '|'), start)
        return address.substring(start, if (end < 0) address.length else end)
    }

    internal class Part(val show: String, val season: Int, val number: Int, val rest: String)
    private val episodePattern = Regex("^(.+?)[\\s._-]*\\b[sS](\\d{1,3})[\\s._-]*[eE][pP]?(\\d{1,4})\\b[\\s._:-]*(.*)$")
    private val yearPattern = Regex("^(.+?)\\s*[(\\[]((?:19|20)\\d{2})[)\\]]\\s*$")

    internal fun episode(title: String): Part? {
        if (title.none { it in '0'..'9' } || title.none { it == 'e' || it == 'E' }) return null
        val m = episodePattern.find(title)?.groupValues ?: return null
        val show = clean(m[1]).trim(' ', '-', ':', '|', '.', '_')
        if (show.isEmpty()) return null
        val n = m[3].toInt()
        return Part(show, m[2].toInt(), n, clean(m[4]).ifEmpty { "Episode $n" })
    }
    internal fun year(title: String): Pair<String, String?> {
        val last = title.lastOrNull()
        if (last != ')' && last != ']') return title to null
        val m = yearPattern.find(title)?.groupValues ?: return title to null
        return m[1] to m[2]
    }
}
