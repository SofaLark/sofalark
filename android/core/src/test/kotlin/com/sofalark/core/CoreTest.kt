package com.sofalark.core

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.GZIPOutputStream

/** The same cases as the iPhone's CoreTests.swift: both apps have to read a source the same way. */
class CoreTest {
    private fun bytes(s: String) = ByteArrayInputStream(s.toByteArray())
    private fun fails(want: SourceError, f: () -> Unit) { try { f() } catch (e: SourceError) { assertEquals(want, e); return }; fail("no error, wanted $want") }

    // MARK: playlists

    private val text = listOf("\uFEFF#EXTM3U url-tvg=\"https://guide.example/g.xml.gz,https://other.example/x.xml\" x=1\r",
        "#EXTINF:-1 tvg-id=\"one.uk\" tvg-name=\"One\" tvg-logo=\"https://a.example/1.png\" tvg-chno=\"12\" group-title=\"News, UK\",One, the \"first\" HD\r", "#EXTVLCOPT:http-user-agent=Test/1\r",
        "https://a.example/live/one.m3u8?token=a,b\r", "#EXTINF:-1 group-title=\"News, UK\",One, the \"first\" HD", "https://a.example/live/two.m3u8",
        "#EXTINF:5400 tvg-logo=\"none\" group-title=\"Films\",Night Train (1959)", "https://a.example/movie/9.mkv", "#EXTINF:-1 group-title=\"Shows\",The Long Road S01E02 - Rain", "https://a.example/series/2.mp4",
        "#EXTINF:-1 group-title=\"Shows\",The Long Road S01 E01", "https://a.example/series/1.mp4", "#EXTINF:-1,Bare", "#EXTGRP:Extra", "http://b.example:8080/u/p/77", "# a remark", "not an address").joinToString("\n")

    @Test fun everything() {
        val c = Playlist.read(bytes(text))
        assertEquals("https://guide.example/g.xml.gz", c.guide)
        val live = c.entries(Kind.LIVE)
        assertEquals(listOf("One, the \"first\" HD", "One, the \"first\" HD", "Bare"), live.map { it.title })
        assertEquals(3, live.map { it.id }.toSet().size)
        assertEquals("one.uk", live[0].guideId); assertEquals(12, live[0].number); assertEquals("Test/1", live[0].agent); assertNull(live[1].agent)
        assertEquals("https://a.example/live/one.m3u8?token=a,b", live[0].address)
        assertEquals(listOf("News, UK", "Extra"), c.groups(Kind.LIVE).map { it.name })
        val film = c.entries(Kind.MOVIE).single()
        assertEquals("Night Train", film.title); assertEquals("1959", film.year); assertEquals("mkv", film.ending); assertNull(film.art)
        val show = c.entries(Kind.SERIES).single()
        assertEquals("The Long Road", show.title); assertEquals(listOf("Rain", "Episode 1"), c.episodes[show.id]?.map { it.title })
        val o = ByteArrayOutputStream(); Store.write(c, o)
        val back = Store.catalogue(ByteArrayInputStream(o.toByteArray()))!!
        assertEquals(c.entries, back.entries); assertEquals(c.groups, back.groups); assertEquals(c.episodes, back.episodes); assertEquals(c.guide, back.guide)
        for (n in 0 until o.size() step 7) assertNull(Store.catalogue(ByteArrayInputStream(o.toByteArray().copyOf(n)))) // cut off anywhere
    }
    @Test fun notPlaylists() {
        fails(SourceError.NotAPlaylist) { Playlist.read(bytes("<html>no</html>")) }
        fails(SourceError.Empty) { Playlist.read(bytes("#EXTM3U\n")) }
        fails(SourceError.NotAPlaylist) { Playlist.read(bytes("#EXTM3U\n#EXT-X-TARGETDURATION:6\nhttps://a.example/1.ts")) }
        fails(SourceError.NotAPlaylist) { Playlist.read(bytes("")) }
    }
    @Test fun big() {
        val b = StringBuilder("#EXTM3U\n")
        for (i in 0 until 60_000) b.append("#EXTINF:-1 tvg-id=\"c$i\" tvg-logo=\"https://a.example/$i.png\" group-title=\"G${i % 300}\",Title number $i\nhttps://a.example/movie/$i.mp4\n")
        val d = b.toString().toByteArray(); val t = System.nanoTime()
        val c = Playlist.read(ByteArrayInputStream(d)); assertEquals(60_000, c.entries.size)
        val t2 = System.nanoTime(); val s = Shelves(c); assertEquals(300, s.groups[Kind.MOVIE]!!.size); assertEquals(60_000, s.byId.size)
        val t3 = System.nanoTime(); assertEquals(60, s.search.find("numb 59").size)
        println("60,000 titles: read ${(t2 - t) / 1_000_000} ms, sorted ${(t3 - t2) / 1_000_000} ms, first search ${(System.nanoTime() - t3) / 1_000_000} ms")
    }

    // MARK: services

    private fun make(vararg m: Pair<String, String>): Login { val a = m.toMap(); return Login("http://example.com", "a/b", "c&d?", { u -> bytes(a[Regex("action=([a-z_]+)").find(u)?.groupValues?.get(1) ?: ""] ?: throw SourceError.Server(404)) }) }

    @Test fun base() {
        assertEquals("http://example.com:8080", Login.base(" example.com:8080/ "))
        assertEquals("https://example.com/tv", Login.base("https://example.com/tv/get.php?username=a&password=b"))
        assertEquals("http://example.com", Login.base("http://me:pw@example.com//")); assertEquals("http://localhost:80", Login.base("localhost:80")); assertEquals("http://[::1]:80", Login.base("http://[::1]:80/"))
        for (x in listOf("", "hello", "ftp://example.com", "http://", "http://a b.com")) assertNull(x, Login.base(x))
        val p = Login.inPlaylist("http://example.com:80/get.php?username=a%20b&password=c&type=m3u_plus")!!
        assertEquals("http://example.com:80", p.server); assertEquals("a b", p.user); assertEquals("c", p.password)
        assertNull(Login.inPlaylist("http://example.com/list.m3u")); assertEquals("example.com", Login.host("http://example.com:80/x"))
    }
    @Test fun check() {
        assertEquals(Login.Account(2000, 2, false), make("" to """{"user_info":{"auth":1,"status":"Active","exp_date":"2000","max_connections":"2","is_trial":"0"}}""").check(1000))
        assertNull(make("" to """{"user_info":{"auth":"1","status":"Active","exp_date":null}}""").check().ends)
        fails(SourceError.WrongLogin) { make("" to """{"user_info":{"auth":0}}""").check(1000) }
        fails(SourceError.NotActive("Banned")) { make("" to """{"user_info":{"auth":1,"status":"Banned"}}""").check(1000) }
        try { make("" to """{"user_info":{"auth":1,"status":"Expired","exp_date":"999"}}""").check(1000); fail() } catch (e: SourceError.Expired) { assertEquals(999, e.at) }
        for (x in listOf("<html>", "[]", "", "{\"user_info\":", "null")) fails(SourceError.NotAService) { make("" to x).check(1000) }
    }
    @Test fun load() {
        val l = make("get_live_categories" to """[{"category_id":"1","category_name":" News  UK "},{"category_id":2,"category_name":"Sport"}]""",
            "get_live_streams" to """[{"num":2,"name":"Two","stream_id":22,"stream_icon":"","epg_channel_id":null,"category_id":"1"},{"num":1,"name":"One","stream_id":"21","stream_icon":"https://a.example/1.png","epg_channel_id":"one.uk","category_id":2},{"num":3,"name":"Lost","stream_id":23,"category_id":"99"},{"num":3,"name":"Again","stream_id":23,"category_id":"1"},{"name":"No number"}]""",
            "get_vod_categories" to "[]", "get_vod_streams" to """{"0":{"name":"Night Train (1959)","stream_id":5,"container_extension":"MKV","rating":"7.2","added":"1700000000","category_ids":[4],"tmdb":"77"}}""")
        val (g, e) = l.load(Kind.LIVE)
        assertEquals(listOf("News UK", "Sport", "Other"), g.map { it.name }); assertEquals(listOf("One", "Two", "Lost"), e.map { it.title })
        assertEquals("live:2", e[0].group); assertEquals("live:other", e[2].group)
        assertEquals("http://example.com/live/a%2Fb/c%26d%3F/21.ts", l.address(e[0])); assertEquals("http://example.com/live/a%2Fb/c%26d%3F/21.m3u8", l.address(e[0], hls = true))
        val f = l.load(Kind.MOVIE).second.single()
        assertEquals("Night Train", f.title); assertEquals("1959", f.year); assertEquals(7.2, f.rating!!, 0.0); assertEquals(1700000000L, f.added); assertEquals(77, f.tmdb)
        assertEquals("http://example.com/movie/a%2Fb/c%26d%3F/5.mkv", l.address(f))
        fails(SourceError.Server(404)) { l.load(Kind.SERIES) }
    }
    @Test fun details() {
        val l = make("get_series_info" to """{"info":{"plot":"A road.","backdrop_path":["https://a.example/b.jpg"]},"episodes":{"2":[{"id":"31","episode_num":1,"title":"Road - S02E01 - Snow","container_extension":"mp4","season":2}],"1":[{"id":12,"episode_num":"2","title":"","container_extension":"mkv","info":[]},{"id":"11","episode_num":1,"title":"Road - S01E01","container_extension":"mkv","info":{"duration_secs":3000}}]}}""",
            "get_vod_info" to """{"info":[],"movie_data":[]}""", "get_short_epg" to """{"epg_listings":[{"title":"TmV3cw==","description":"","start_timestamp":"100","stop_timestamp":"200"}]}""")
        val d = l.details(Entry("s:7", Kind.SERIES, "Road", ""))
        assertEquals(listOf(1, 2), d.seasons); assertEquals(listOf("11", "12", "31"), d.episodes.map { it.id }); assertEquals(listOf("Episode 1", "Episode 2", "Snow"), d.episodes.map { it.title })
        assertEquals("https://a.example/b.jpg", d.backdrop); assertEquals(listOf("31"), d.after(d.episodes[1]).map { it.id }); assertEquals(3000.0, d.episodes[0].seconds!!, 0.0)
        assertEquals("http://example.com/series/a%2Fb/c%26d%3F/11.mkv", l.address(d.episodes[0]))
        assertNull(l.details(Entry("m:7", Kind.MOVIE, "x", "")).plot)
        assertEquals(listOf(Programme("News", null, 100, 200)), l.shortGuide(Entry("l:7", Kind.LIVE, "x", "")))
    }
    @Test fun backup() {
        val said = ArrayList<String>(); var dead = true
        val f = Fetcher { a -> if (a.startsWith("http://a.example") && dead) throw SourceError.Offline("x"); said.add(a.substringBefore("?")); bytes(if ("get_" in a) "[]" else """{"user_info":{"auth":1}}""") }
        var on = ""
        val l = Login("http://a.example", "u", "p", f, "http://b.example:80") { on = it }
        l.check(); assertEquals("http://b.example:80", on); assertEquals("http://b.example:80/player_api.php", said.single())
        dead = false; on = ""; l.load(Kind.LIVE); assertEquals("", on); assertTrue(said.last().startsWith("http://a.example"))
        val c = Entry("l:7", Kind.LIVE, "x", "")
        assertEquals(listOf("http://a.example/live/u/p/7.m3u8", "http://a.example/live/u/p/7.ts", "http://b.example:80/live/u/p/7.m3u8", "http://b.example:80/live/u/p/7.ts"), l.addresses(c))
        assertEquals(Login.root("http://a.example/live/u/p/7.ts"), Login.root("http://a.example/live/u/p/7.m3u8")); assertNotEquals(Login.root("http://a.example/live/u/p/7.ts"), Login.root("http://b.example:80/live/u/p/7.ts"))
        assertEquals(listOf("http://a.example/series/u/p/9.mkv", "http://b.example:80/series/u/p/9.mkv"), l.addresses(Episode("9", 1, 1, "x", "mkv")))
        fails(SourceError.Offline("y")) { Login("http://a.example", "u", "p", { throw SourceError.Offline("y") }).check() }
        // a page that says "back soon", and a wrong password
        Login("http://a.example", "u", "p", { a -> bytes(if ("a.example" in a) "<html>" else """{"user_info":{"auth":1}}""") }, "http://b.example") { on = it }.check(); assertEquals("http://b.example", on)
        fails(SourceError.WrongLogin) { Login("http://a.example", "u", "p", { a -> bytes("""{"user_info":{"auth":${if ("a.example" in a) 0 else 1}}}""") }, "http://b.example").check() }
    }
    @Test fun oneGroupAndWholeGuide() {
        val l = make("get_live_streams" to """[{"num":2,"name":"NHL: Halifax - Boston","stream_id":22,"category_id":"1"},{"num":1,"name":"One","stream_id":"21"}]""",
            "get_simple_data_table" to """{"epg_listings":[{"title":"TmV3cw==","description":"","start_timestamp":"100","stop_timestamp":"200"},{"title":"TmV3cw==","start_timestamp":"50","stop_timestamp":"100"}]}""")
        assertEquals(listOf("One", "NHL: Halifax - Boston"), l.channels("live:2").map { it.title }); assertTrue(l.channels("live:2").all { it.group == "live:2" })
        assertEquals(listOf(50L, 100L), l.wholeGuide(Entry("l:7", Kind.LIVE, "x", "")).map { it.start })
        val short = make("get_short_epg" to """{"epg_listings":[{"title":"TmV3cw==","start_timestamp":"100","stop_timestamp":"200"}]}""")
        assertEquals(1, short.wholeGuide(Entry("l:7", Kind.LIVE, "x", "")).size)
        val a = listOf(Programme("a", null, 0, 10)); val b = listOf(Programme("b", null, 0, 20)); assertEquals(b, Guide.longer(a, b)); assertEquals(b, Guide.longer(b, a)); assertEquals(a, Guide.longer(a, emptyList()))
    }
    @Test fun regions() {
        for ((n, p) in mapOf("USA | News" to "USA", "[EN] Kids" to "EN", "Canada - Sports" to "Canada", "UK Sports" to "UK", "★ FR: Cinéma" to "FR", "News" to "", "Kids Movies" to "", "24/7 Shows" to "", "" to "", "NF ┃ Drama" to "NF")) assertEquals(n, p, Regions.prefix(n))
        val g = listOf("USA | News", "Canada - Sports", "Local", "usa | Kids", "CANADA | French", "MX | One").mapIndexed { i, n -> Group("live:$i", n, Kind.LIVE) }
        assertEquals(listOf("USA" to 2, "Canada" to 2, "Other" to 2), Regions.of(g).map { it.name to it.groups.size }); assertTrue(Regions.of(g.subList(2, 3)).isEmpty())
    }
    @Test fun fingerprint() {
        // Pinned to the shared reference vectors (same values the Swift and TypeScript builds pin to).
        assertEquals("a", "1a00f0f9f9d800016fe6f140b802a7ac", Sync.fingerprint("http://Example.com:8080/", "Bob"))
        assertEquals("b", "02dc83635a51600c253835397b65fc17", Sync.fingerprint("example.com:8080", "alice"))
        assertEquals("c", "02e07bf7262226b06ff054e0f520861e", Sync.fingerprint("HTTP://Host.TV:80", "User Name"))
        assertEquals("empty", "01ba4719c80b6fe911b091a7c05124b6", Sync.fingerprint("", ""))
        assertEquals("trim", Sync.fingerprint("example.com:8080", "alice"), Sync.fingerprint("  example.com:8080///  ", " alice "))
    }
    @Test fun genres() {
        for ((g, n) in mapOf("Horror" to "Horror", "Western Movies" to "Western", "HD Action" to "Action", "Action 4K" to "Action", "Comedies" to "Comedy",
            "EN - Horror" to "Horror", "Documentaries" to "Documentary", "Sci-Fi" to "Sci-Fi", "Science Fiction" to "Sci-Fi", "Sport" to "Sport",
            "Kids Movies" to "Kids", "Animation" to "Animation")) assertEquals(g, n, Genres.name(g))
        for (g in listOf("Prime Time Crime", "Action & Adventure", "Mad Max Collection", "Turkish Drama", "New", "Movies", "", "Disney Classics", "IMAX")) assertNull(g, Genres.name(g))
    }
    @Test fun hiddenGroups() {
        val c = Catalogue(listOf(Group("a", "A", Kind.LIVE), Group("b", "B", Kind.LIVE), Group("c", "C", Kind.LIVE)), listOf("a", "b", "c").map { Entry("l:$it", Kind.LIVE, "Channel $it", it) })
        val x = Shelves(c, setOf("a"), hidden = setOf("b"))
        assertEquals(listOf("C"), x.groups[Kind.LIVE]!!.map { it.name }); assertEquals(setOf("l:b", "l:c"), x.byId.keys); assertEquals(1, x.search.find("channel").size)
        var h = History().hide(s, listOf("a", "b"), true); assertTrue(h.isHidden(s, "a")); assertEquals(h, Store.history(Store.history(h))); h = h.hide(s, listOf("a"), false); assertFalse(h.isHidden(s, "a")); assertEquals(History(), h.forgetSource(s))
    }
    @Test fun syncStampsAndMerge() {
        val src = "src1"; val film = Entry("m:1", Kind.MOVIE, "Film", "g")
        var a = History()
        a = a.toggleFavourite(src, film, at = 100L)
        assertTrue("fav", a.isFavourite(src, film)); assertEquals("favstamp", 100L, a.stamps[History.key(src, "m:1")])
        a = a.stopped(src, film, null, 900.0, 5000.0, at = 2L) // at seconds → stamp 2000 ms
        assertEquals("stopstamp", 2000L, a.stamps[History.key(src, "m:1")])
        a = a.tunedIn(src, Entry("l:9", Kind.LIVE, "Ch", "g"), at = 300L)
        assertEquals("chstamp", 300L, a.stamps[History.key(src, "l:9")])
        assertEquals("roundtrip keeps stamps", a, Store.history(Store.history(a)))

        val items = a.itemsFor(src)
        val mi = items.first { it.item == "m:1" }
        assertEquals("place", 900.0, mi.place, 0.0); assertTrue("item fav", mi.fav); assertEquals("item at", 2000L, mi.at)
        assertEquals("live", "live", items.first { it.item == "l:9" }.kind)

        var b = History().merge(items, src)
        assertTrue("b fav", b.isFavourite(src, film)); assertEquals("b place", 900.0, b.place(src, "m:1"), 0.0)
        assertTrue("b channel", History.key(src, "l:9") in b.channels)
        b = b.merge(listOf(History.SyncItem("m:1", fav = false, at = 50L)), src); assertTrue("older loses", b.isFavourite(src, film))
        b = b.merge(listOf(History.SyncItem("m:1", fav = false, at = 9999L)), src); assertFalse("newer wins", b.isFavourite(src, film))
    }
    @Test fun json() {
        val o = Json.parse(bytes("""{"a":"q\"\\\u00e9\n\/","b":[1,-2.5,1e3,true,null],"c":{}}""")) as Map<*, *>
        assertEquals("q\"\\é\n/", o["a"]); assertEquals(listOf(1L, -2.5, 1000.0, true, null), o["b"])
        assertEquals(o["a"], (Json.parse(bytes(Json.write(o))) as Map<*, *>)["a"])
        val long = "x".repeat(40_000) + "é\\\"" // longer than the reader's own buffer
        assertEquals(long, Json.parse(bytes(Json.write(long))))
        for (x in listOf("[1,", "{\"a\"}", "[1 2]", "\"abc", "[".repeat(5000), "tru")) try { Json.parse(bytes(x)); fail(x) } catch (e: java.io.IOException) {}
    }

    // MARK: guide

    private val xml = """<?xml version="1.0" encoding="UTF-8"?><!-- made > by hand --><tv><channel id="One.uk"><display-name>UK: One HD</display-name></channel>
        <programme start="20261222120000 +0000" stop="20261222130000 +0000" channel="One.uk"><title lang="en">Lunch &amp; news</title><desc>Two
        lines</desc><icon src="a>b"/></programme>
        <programme start="20261222080000 -0400" stop="20261222070000 -0400" channel="One.uk"><title>Backwards</title></programme>
        <programme start="20261222090000 -0400" stop="20261222100000 -0400" channel="One.uk"><title><![CDATA[Later <b>]]></title></programme>
        <programme start="20261222120000 +0000" stop="20261222130000 +0000" channel="Two.uk"><title>Elsewhere</title></programme>
        <programme start="20251222090000" stop="20251222100000" channel="One.uk"><title>Last year</title></programme></tv>"""
    private fun guide(b: ByteArray, c: List<Entry>? = null) = Guide.read(ByteArrayInputStream(b), Guide.date("20261222000000")!!, Guide.date("20261224000000")!!, c)

    @Test fun guidePlainAndPacked() {
        val e = Entry("l:1", Kind.LIVE, "One FHD", ""); val now = Guide.date("20261222123000 +0000")!!
        val packed = ByteArrayOutputStream().also { o -> GZIPOutputStream(o).use { it.write(xml.toByteArray()) } }.toByteArray()
        for (g in listOf(guide(xml.toByteArray()), guide(packed), guide(xml.toByteArray(), listOf(e)))) {
            assertEquals(listOf("Lunch & news", "Later <b>"), g.list(e).map { it.title }) // found by its name
            assertEquals("Lunch & news", g.now(e, now)?.title); assertEquals(0.5f, g.now(e, now)!!.progress(now), 0f); assertEquals("Later <b>", g.next(e, now)?.title)
            val by = e.copy(title = "?", guideId = "ONE.UK"); assertEquals(2, g.list(by).size); assertNull(g.now(by, Guide.date("20261222150000")!!))
        }
        assertEquals(2, guide(xml.toByteArray()).programmes.size); assertEquals(1, guide(xml.toByteArray(), listOf(e)).programmes.size) // only the channels we have
        fails(SourceError.NotAPlaylist) { guide("hello".toByteArray()) }
        assertTrue(guide(xml.toByteArray().copyOf(700)).list(e).isNotEmpty()); assertTrue(guide(packed.copyOf(packed.size - 20)).list(e).isNotEmpty())
        val o = ByteArrayOutputStream(); val g = guide(xml.toByteArray()); Store.write(g, o)
        assertEquals(g.programmes, Store.guide(ByteArrayInputStream(o.toByteArray()))!!.programmes)
    }
    @Test fun whenTheGuideIsOld() {
        fun g(vararg ends: Long) = Guide(ends.withIndex().associate { (i, e) -> "c$i" to listOf(Programme("x", null, 0, e)) })
        val now = 1_000_000L; val h = 3600L; val long = g(now + 40 * h, now + 40 * h, now + h); val short = g(now + 2 * h, now + 2 * h, now + 47 * h)
        assertEquals(now + 40 * h, long.typicalEnd); assertEquals(now + 2 * h, short.typicalEnd); assertEquals(0L, Guide().typicalEnd)
        assertFalse(long.isOld(h, now, false)); assertTrue(long.isOld(2 * h + 1, now, false)); assertFalse(long.isOld(11 * h, now, true)); assertTrue(long.isOld(13 * h, now, true))
        assertFalse(short.isOld(1000, now, false)); assertTrue(short.isOld(1801, now, false)); assertFalse(short.isOld(1801, now, false, stuck = h)); assertFalse(short.isOld(1801, now, true)); assertTrue(Guide().isOld(0, now, true))
    }
    @Test fun dates() {
        assertEquals(0L, Guide.date("19700101000000")); assertEquals(1709245799L, Guide.date("20240229235959 +0130"))
        assertEquals(Guide.date("20261222223000 +0000"), Guide.date("202612221830 -0400")); assertNull(Guide.date("yesterday")); assertNull(Guide.date(""))
    }

    // MARK: history, search, free titles

    private val s = "src"; private val film = Entry("m:1", Kind.MOVIE, "Film", "g"); private val show = Entry("s:1", Kind.SERIES, "Show", "g")
    @Test fun places() {
        var h = History()
        h = h.stopped(s, film, null, 30.0, 5000.0); assertTrue(h.watched.isEmpty())
        h = h.stopped(s, film, null, 900.0, 5000.0); assertEquals(900.0, h.place(s, "m:1"), 0.0); assertEquals(1, h.watched.size)
        h = h.stopped(s, film, null, 4990.0, 5000.0); assertEquals(0.0, h.place(s, "m:1"), 0.0); assertTrue(h.isDone(s, "m:1")); assertTrue(h.watched.isEmpty())
        val e1 = Episode("11", 1, 1, "a"); val e2 = Episode("12", 1, 2, "b")
        h = h.stopped(s, show, e1, 1500.0, 1500.0); assertEquals("11", h.watched[0].episode?.id)
        h = h.stopped(s, show, e2, 300.0, 1500.0); assertEquals(1, h.watched.size); assertEquals("12", h.watched[0].episode?.id)
        h = h.stopped(s, show, e2, Double.NaN, 1500.0); assertEquals(300.0, h.place(s, "12"), 0.0)
        h = h.toggleFavourite(s, film).toggleLock(s, "g").togglePin(s, "p"); assertTrue(h.isFavourite(s, film)); assertTrue(h.isLocked(s, "g")); assertTrue(h.isPinned(s, "p"))
        for (i in 0..30) h = h.tunedIn(s, film.copy(id = "l:$i")); assertEquals(20, h.channels.size); assertEquals("src/l:30", h.channels[0])
        assertEquals(h, Store.history(Store.history(h))); assertEquals(History(), Store.history("rubbish"))
        assertEquals(History(), h.forgetSource(s))
        val all = listOf(Source("A", Place.Web("http://a.example/x?y=\"1\"")), Source("B", Place.File("b.m3u"), "http://g.example"), Source("C", Place.Service("http://c.example", "me"), backup = "http://d.example"), Source("D", Place.Demo))
        assertEquals(all, Store.sources(Store.sources(all))); assertTrue(Store.sources("[]").isEmpty())
    }
    @Test fun search() {
        val f = Search(listOf("The Night Train", "Night Moves", "Knight Rider", "Amélie", "Train to Nowhere").mapIndexed { i, t -> Entry("m:$i", Kind.MOVIE, t, "") })
        assertEquals(listOf("Night Moves", "The Night Train"), f.find("night").map { it.title }); assertEquals(listOf("The Night Train"), f.find("tra nig").map { it.title })
        assertEquals(listOf("Amélie"), f.find("amelie").map { it.title }); assertTrue(f.find("  ").isEmpty())
    }
    @Test fun freeTitles() {
        var f = FreeTitles(null); val a = Entry("m:1", Kind.MOVIE, "Night Train", "g", year = "1959"); val b = Entry("m:2", Kind.MOVIE, "Road", "g"); val c = Entry("m:3", Kind.MOVIE, "Snow", "g")
        f = f.watched(a, null, 179.0, 6000.0); assertEquals(2, f.left(Kind.MOVIE)) // opened by mistake
        f = f.watched(a, null, 180.0, 6000.0).watched(a, null, 5900.0, 6000.0); assertEquals(1, f.left(Kind.MOVIE))
        f = f.watched(b, null, 30.0, 60.0).watched(b, null, 0.0, 0.0); assertEquals(0, f.left(Kind.MOVIE))
        assertFalse(f.allows(c)); assertTrue(f.allows(a)); assertFalse(f.allows(a.copy(year = "2020"))); assertTrue(f.allows(a.copy(id = "m:999", group = "other"))) // the source was added again
        val s = Entry("s:1", Kind.SERIES, "The Long Road", "g"); fun part(n: Int) = Episode("$n", 1, n, "x")
        for (n in 1..3) { assertTrue(f.allows(s, part(n))); f = f.watched(s, part(n), 1500.0, 1600.0) }
        assertFalse(f.allows(s, part(4))); assertTrue(f.allows(s, part(2))); assertEquals(f, FreeTitles(f.text)); assertTrue(f.allows(Entry("l:1", Kind.LIVE, "x", "")))
        println("codes ${f.text}")
    }

    // MARK: platforms

    @Test fun platformNames() {
        for ((g, n) in mapOf("EN | NETFLIX KIDS 4K" to "Netflix", "NF - Drama" to "Netflix", "Disney Plus" to "Disney+", "|EN| DISNEY+ MOVIES" to "Disney+", "D+ Kids 4K" to "Disney+", "EN - Amazon Prime" to "Prime Video",
            "Prime Video" to "Prime Video", "PRIME SERIES" to "Prime Video", "Apple TV+" to "Apple TV", "APPLE TV PLUS" to "Apple TV", "EN | HBO MAX" to "HBO Max", "MAX ORIGINALS" to "HBO Max",
            "Paramount +" to "Paramount+", "FR ┃ PARAMOUNT+" to "Paramount+", "HULU" to "Hulu", "Peacock TV" to "Peacock", "Crave" to "Crave")) assertEquals(g, n, Platforms.name(g))
        for (g in listOf("EN | Action", "Disney Classics", "Prime Time Crime", "Mad Max Collection", "IMAX", "Discovery", "Paramount Pictures", "Info nf", "Apple Orchard", "", "Cinemax")) assertNull(g, Platforms.name(g))
    }
    @Test fun keys() {
        for ((a, b) in listOf("EN - Marvel's Loki (2021) [4K]" to "marvels loki", "4K | Soul" to "Soul", "|FR| Lupin" to "Lupin", "EN | 4K | Dune" to "dune", "Mr. & Mrs. Smith" to "Mr and Mrs Smith", "Señorita 89" to "senorita 89",
            "WALL-E" to "walle", "X-Men '97" to "XMen 97", "1883" to "1883", "BEEF - Season" to "season")) assertEquals(a, PlatformList.key(b), PlatformList.key(a))
        assertEquals("911", PlatformList.key("9-1-1")); assertEquals("tedlassos1", PlatformList.key("Ted Lasso - S1")); assertTrue(PlatformList.key("Кухня").isNotEmpty())
    }
    private val list = PlatformList("Netflix\ts\t66732\t2016\tStranger Things\nNetflix\tm\t398978\t2019\tThe Irishman\nDisney+\tm\t\t2020\tSoul\nPrime Video\ts\t1\t2024\tThe Office\nHBO Max\ts\t2\t\tFriends of X\nHulu\ts\t66732\t2016\tStranger Things\nbroken\nNope\tm\t1\t2\t3\n".toByteArray())
    private fun e(t: String, k: Kind, year: String? = null, tmdb: Int? = null, g: String = "g") = Entry("$k:$t${year ?: ""}$g", k, t, g, year = year, tmdb = tmdb)
    @Test fun platformList() {
        assertEquals(listOf("Netflix", "Hulu"), list.platforms(e("whatever it is called here", Kind.SERIES, null, 66732))); assertEquals(listOf("Netflix", "Hulu"), list.platforms(e("EN - Stranger Things", Kind.SERIES)))
        for (x in listOf(e("Stranger Things", Kind.MOVIE, "2016"), e("Stranger Things", Kind.SERIES, "2016", 5), e("The Irishman", Kind.MOVIE, "1978"), e("The Irishman", Kind.MOVIE), e("The Office", Kind.SERIES), e("The Office", Kind.SERIES, "2005"), e("Soul", Kind.LIVE))) assertTrue(x.title, list.platforms(x).isEmpty())
        assertEquals(listOf("Netflix"), list.platforms(e("The Irishman", Kind.MOVIE, "2020-01-01"))); assertEquals(listOf("Disney+"), list.platforms(e("Soul", Kind.MOVIE, "2020", 508442)))
    }
    @Test fun platformShelves() {
        val groups = listOf(Group("a", "EN | Action", Kind.MOVIE), Group("n", "EN | Netflix", Kind.MOVIE), Group("d", "DE | Netflix 4K", Kind.MOVIE), Group("k", "Kids", Kind.MOVIE))
        val all = listOf(e("X", Kind.MOVIE, g = "n"), e("Y", Kind.MOVIE, g = "a"), e("The Irishman", Kind.MOVIE, "2019", g = "a"), e("Z", Kind.MOVIE, g = "d"), e("The Irishman", Kind.MOVIE, "2019", g = "n"), e("Soul", Kind.MOVIE, "2020", g = "k"), e("Stranger Things", Kind.SERIES))
        val s = Platforms.shelves(Kind.MOVIE, all, groups, list).single() // one Disney film is not a shelf
        assertEquals("movie:platform:Netflix", s.group.id); assertEquals(listOf("X", "The Irishman", "Z", "The Irishman"), s.entries.map { it.title }); assertEquals(listOf("n", "a", "d"), s.inside.map { it.id })
        val h = Shelves(Catalogue(groups, all), setOf("d"), list)
        assertEquals(3, h.titles("movie:platform:Netflix")!!.size); assertEquals(2, h.titles("movie:platform:Netflix|n")!!.size); assertNull(h.titles("nope")); assertEquals(listOf("a", "n", "k"), h.groups[Kind.MOVIE]!!.map { it.id })
    }
    @Test fun theRealList() {
        val f = listOf("../../App/Resources/platforms.tsv", "App/Resources/platforms.tsv").map(::File).first { it.exists() }
        val d = f.readBytes(); val t = System.nanoTime(); val l = PlatformList(d); println("platforms: ${l.count} names in ${(System.nanoTime() - t) / 1_000_000} ms")
        assertTrue(l.count > 7000); assertTrue(PlatformList.whole(d)); assertFalse(PlatformList.whole(d.copyOf(d.size - 50))); assertFalse(PlatformList.whole("<html>Sign in</html>\n".toByteArray())); assertEquals("", PlatformList.day(ByteArray(0)))
        for ((x, p) in listOf(e("Stranger Things", Kind.SERIES, "2016") to "Netflix", e("EN - The Mandalorian (4K)", Kind.SERIES, "2019") to "Disney+", e("Soul", Kind.MOVIE, "2020") to "Disney+", e("Ted Lasso", Kind.SERIES, "2020") to "Apple TV"))
            assertTrue(x.title, p in l.platforms(x))
    }

    // MARK: actors

    private val cruz = "Penélope Cruz\tm5 m9 m9000 s7\nTom Cruise\tm1\nCruz Beckham\tm12\nPeter Cruzado\tm77777\n".toByteArray()
    @Test fun people() {
        val shown = e("Voyages", Kind.SERIES, "2020", 7).copy(cast = "Penelope Cruz, Jane O'Doe"); val other = e("Home", Kind.SERIES, "2001").copy(cast = "Jane O’Doe")
        val p = People(listOf(e("Old", Kind.MOVIE, "1999", 5), e("Old 4K", Kind.MOVIE, "1999", 5), e("New", Kind.MOVIE, "2019", 9), e("Nine", Kind.SERIES, "2000", 9), e("Boy", Kind.MOVIE, "2024", 12), e("Cruz TV", Kind.LIVE), shown, other))
        val a = p.find("penelope cruz", cruz).single()
        assertEquals("Penelope Cruz", a.name); assertEquals(listOf("Voyages", "New", "Old", "Old 4K"), a.entries.map { it.title }) // the source's name and the list's are one person
        assertEquals(listOf("Penelope Cruz", "Cruz Beckham"), p.find("cruz", cruz).map { it.name }) // nobody without a title here
        assertEquals(listOf("Penelope Cruz"), p.find("CRUZ pen", cruz).map { it.name }); assertEquals(1, p.find("Penélope").single().entries.size) // without the list: what the source says
        assertEquals(listOf("Voyages", "Home"), p.find("o'doe").single().entries.map { it.title }); assertEquals(1, p.find("jane odoe").size)
        for (t in listOf("", "cr", "a b", "ruz", "—")) assertTrue(t, p.find(t, cruz).isEmpty())
        assertFalse(People(listOf(other)).hasNumbers); assertTrue(p.hasNumbers)
    }
    @Test fun peoplePieces() {
        for ((t, x) in listOf("keanu reeves" to "ke", "Tom Ha" to "to", "O'Brien" to "ob", "Penélope" to "pe", "Łukasz Nowak" to "no", "Li Na" to "li", "50 Cent" to "ce")) assertEquals(t, x, People.piece(t))
        for (t in listOf("", "ke", "Кухня")) assertNull(t, People.piece(t))
        assertTrue(People.whole(cruz)); assertFalse(People.whole(cruz.copyOf(cruz.size - 3))); assertFalse(People.whole("<html>\nSign in</html>\n".toByteArray())); assertFalse(People.whole(ByteArray(0)))
    }
    @Test fun castIsKept() {
        val c = Catalogue(listOf(Group("g", "G", Kind.SERIES)), listOf(e("A", Kind.SERIES).copy(cast = "Jane Doe"), e("B", Kind.SERIES))); val o = java.io.ByteArrayOutputStream()
        Store.write(c, o); assertEquals(listOf("Jane Doe", null), Store.catalogue(o.toByteArray().inputStream())!!.entries.map { it.cast })
    }
    @Test fun bigPiece() {
        val d = (0 until 40_000).joinToString("") { "Maria Person$it\tm${it + 1} m${it + 2} s${it + 3}\n" }.toByteArray(); val p = People(List(44_000) { e("$it", Kind.MOVIE, tmdb = it + 1) })
        val at = System.nanoTime(); val r = p.find("person39999", d); val mid = System.nanoTime(); val some = p.find("maria", d)
        println("people: one of 40,000 names ${(mid - at) / 1_000_000} ms, all of them ${(System.nanoTime() - mid) / 1_000_000} ms"); assertEquals(2, r.single().entries.size); assertEquals(20, some.size)
    }

    /** Plays a film that comes in at [speed] times what it needs: how long until it runs, and with how much in hand. */
    private fun start(speed: Double, again: Boolean = false): Pair<Double, Double> { var t = 0.0; while (true) { val has = t * speed; if (HeadStart.go(t, has, 0.0, again)) return t to has; t += .05 } }
    @Test fun `a fast film runs at once, a slow one loads ahead`() {
        assertTrue(start(20.0).first < 1); assertTrue(start(3.0).first < 2); assertTrue(start(1.5).first < 5)
        val (took, has) = start(1.1); assertTrue(has >= 19.9 && took < 19)
        assertTrue(start(.6).let { it.first < 34 && it.second >= 19.9 }); assertEquals(45.0, start(.2).first, .1) // not for ever
        assertTrue(start(1.1, again = true).second >= 39.9)
        assertTrue(HeadStart.words(2_000_000, 5.0, 2.0).contains("3.2 of the 8.0 Mbit/s")); assertFalse(HeadStart.words(2_000_000, 5.0, 8.0).contains("Mbit"))
    }
}
