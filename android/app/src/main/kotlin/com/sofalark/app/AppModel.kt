package com.sofalark.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.sofalark.app.player.Playable
import com.sofalark.app.player.Playback
import com.sofalark.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.async
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.ByteArrayInputStream
import java.io.File

/** What the app knows, for the screens. Main thread only. */
object AppModel {
    private val scope = MainScope()
    /** Files are written one after the other, so the last change is the one that stays. */
    @OptIn(ExperimentalCoroutinesApi::class) private val writer = Dispatchers.IO.limitedParallelism(1)
    private val sourcesFile = File(Disk.own, "sources.json")
    private val historyFile = File(Disk.own, "history.json")
    /** Goes along with the phone's backup: deleting the app doesn't bring the free ones back. */
    private val freeFile = app.getSharedPreferences("free", Context.MODE_PRIVATE)

    var sources by mutableStateOf(if (sourcesFile.exists()) Store.sources(sourcesFile.readText()) else emptyList()); private set
    var current by mutableStateOf<Source?>(null); private set
    var shelves by mutableStateOf(Shelves.none); private set
    var guide by mutableStateOf(Guide()); private set
    var loading by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    var history by mutableStateOf(if (historyFile.exists()) Store.history(historyFile.readText()) else History()); private set
    /** Locked groups show until the app is closed. */
    var unlocked by mutableStateOf(false); private set
    var free by mutableStateOf(FreeTitles(freeFile.getString("titles", null))); private set
    /** Why Pro is being offered, when somebody wanted to watch something it takes Pro for. */
    var offer by mutableStateOf<String?>(null)

    /** The whole guide is on its way: that can take a minute. */
    var readingGuide by mutableStateOf(false); private set
    /** What channels the guide knows nothing about said when they were asked alone, by their id. For the guide's grid. */
    val asked = mutableStateMapOf<String, List<Programme>>()
    /** When, also the ones that said nothing: after half an hour they may be asked again. */
    private val askedAt = java.util.concurrent.ConcurrentHashMap<String, Long>()
    /** Goes up as the search for empty channels finds something. */
    var filled by mutableIntStateOf(0); private set
    private val few = Semaphore(2)
    private var catalogue = Catalogue()
    /** episode id → its series id, for the current catalogue. Lets continue-watching place a synced resume on the right series. */
    private var episodeOwner: Map<String, String> = emptyMap()
    private var work: Job? = null
    private var syncJob: Job? = null
    /** The server that answered last, by source, for those that have two. Until the app is closed: then the first one gets another chance. */
    private val turned = java.util.concurrent.ConcurrentHashMap<String, String>()
    /** When a group's channels were asked for alone. */
    private val renewed = HashMap<String, Long>()
    /** By source: when the guide and the list were last tried, and when a fresh guide didn't reach further than the old one. */
    private val triedGuide = HashMap<String, Long>(); private val triedList = HashMap<String, Long>(); private val stuck = HashMap<String, Long>()

    init {
        Playback.onStopped = { p, at, length ->
            keep(history.stopped(p.source, p.entry, p.episode, at, length))
            if (!Pro.owned && !isDemo(p.source)) free.watched(p.entry, p.episode, at, length).let { if (it != free) { free = it; freeFile.edit().putString("titles", it.text).apply() } }
            syncSoon()
        }
        Playback.onWorks = { p, address -> sources.firstOrNull { it.id == p.source }?.let { s -> (s.place as? Place.Service)?.let { x ->
            if (s.backup != null) turned[s.id] = if (address.startsWith(s.backup!! + "/") && !address.startsWith(x.server + "/")) s.backup!! else x.server
        } } }
        Playback.allows = { mayWatch(it.entry, it.episode, it.source) }
        Playback.onRefused = { refuse(it.entry) }
        val last = prefs.getString("source", null)
        (sources.firstOrNull { it.id == last } ?: sources.firstOrNull())?.let(::select)
    }

    private fun keep(h: History) {
        if (h == history) return
        history = h
        scope.launch(writer) { Store.replace(historyFile) { it.write(Store.history(h).toByteArray()) } }
    }
    private fun keepSources() { val s = sources; scope.launch(writer) { Store.replace(sourcesFile) { it.write(Store.sources(s).toByteArray()) } } }

    // MARK: sources

    /** Checks a new source by loading it; throws what's wrong with it in words for the viewer. */
    suspend fun add(s: Source, password: String? = null) {
        password?.let { Secrets.set(s.id, it) }
        try {
            withContext(Dispatchers.IO) {
                val l = login(s)
                if (l != null) l.check() else { val c = playlist(s); Store.replace(catalogueFile(s)) { Store.write(c, it) } }
            }
        } catch (e: Exception) { Secrets.set(s.id, null); removeFile(s); throw if (e is CancellationException) e else Net.plain(e) }
        sources = sources + s
        keepSources()
        select(s)
    }
    fun addDemo() { scope.launch { try { add(Source("Free films", Place.Demo)) } catch (e: Exception) { problem = e.message } } }

    fun rename(s: Source, name: String) = change(s) { it.copy(name = name) }
    fun setGuide(s: Source, address: String?) { change(s) { it.copy(guide = address) }; if (current?.id == s.id) refresh() }
    private fun change(s: Source, f: (Source) -> Source) {
        sources = sources.map { if (it.id == s.id) f(it) else it }
        if (current?.id == s.id) current = sources.first { it.id == s.id }
        keepSources()
    }
    fun remove(s: Source) {
        sources = sources.filter { it.id != s.id }
        keepSources()
        Secrets.set(s.id, null); removeFile(s)
        catalogueFile(s).delete(); guideFile(s).delete()
        keep(history.forgetSource(s.id))
        if (!hasLocks) Secrets.set("lock", null) // the way out for a forgotten code
        if (current?.id == s.id) {
            work?.cancel()
            current = null; catalogue = Catalogue(); shelves = Shelves.none; guide = Guide(); problem = null; loading = false
            sources.firstOrNull()?.let(::select)
        }
    }
    private fun removeFile(s: Source) { (s.place as? Place.File)?.let { File(Disk.own, it.name).delete() } }

    fun login(s: Source): Login? = (s.place as? Place.Service)?.let { p ->
        val second = s.backup != null && turned[s.id] == s.backup
        Login(if (second) s.backup!! else p.server, p.user, Secrets.get(s.id) ?: "", Net, if (second) p.server else s.backup) { turned[s.id] = it }
    }
    /** A second address for the same account. */
    fun setBackup(s: Source, address: String?) { turned.remove(s.id); change(s) { it.copy(backup = address) } }
    private fun playlist(s: Source): Catalogue = when (val p = s.place) {
        is Place.Web -> Net.open(p.address)
        is Place.File -> File(Disk.own, p.name).inputStream()
        Place.Demo -> app.assets.open("demo.m3u")
        is Place.Service -> ByteArrayInputStream(ByteArray(0))
    }.use(Playlist::read)

    // MARK: loading

    private fun catalogueFile(s: Source) = File(Disk.cache, "c-${s.id}")
    private fun guideFile(s: Source) = File(Disk.cache, "g-${s.id}")
    private const val HALF_DAY = 12 * 3600_000L
    private const val HALF_HOUR = 1800_000L

    fun select(s: Source) {
        current = s
        prefs.edit().putString("source", s.id).apply()
        shelves = Shelves.none; guide = Guide(); problem = null; catalogue = Catalogue(); asked.clear(); askedAt.clear()
        run(s, false)
    }
    fun refresh() { told.clear(); asked.clear(); askedAt.clear(); current?.let { run(it, true) } }
    /** Android keeps an app for days: what is on now has to come from today's guide. */
    fun lookAgain() {
        val s = current ?: return
        if (work?.isActive == true) return
        if (Disk.age(catalogueFile(s)) > HALF_DAY && since(triedList[s.id]) > HALF_HOUR) run(s, false) else freshen()
    }
    private fun since(t: Long?) = if (t == null) Long.MAX_VALUE else System.currentTimeMillis() - t
    /** Gets the guide again when it is old or soon over; the one that is there stays until then. */
    private fun freshen() {
        val s = current ?: return
        if (work?.isActive != true && since(triedGuide[s.id]) > HALF_HOUR && isOld(s)) work = scope.launch { loadGuide(s) }
    }
    private fun isOld(s: Source): Boolean {
        val dear = try { app.getSystemService(android.net.ConnectivityManager::class.java).isActiveNetworkMetered } catch (e: RuntimeException) { false }
        return guide.isOld(Disk.age(guideFile(s)) / 1000, System.currentTimeMillis() / 1000, dear, since(stuck[s.id]) / 1000)
    }

    private fun run(s: Source, force: Boolean) {
        work?.cancel()
        loading = true; readingGuide = false; problem = null
        work = scope.launch {
            if (catalogue.isEmpty) withContext(Dispatchers.IO) { read(catalogueFile(s)) { Store.catalogue(it) } }?.let { c ->
                ensureActive(); show(c)
                withContext(Dispatchers.IO) { read(guideFile(s)) { Store.guide(it) } }?.let { ensureActive(); guide = it }
            }
            if (force || catalogue.isEmpty || Disk.age(catalogueFile(s)) > HALF_DAY) try { triedList[s.id] = System.currentTimeMillis(); load(s) } catch (e: CancellationException) { throw e } catch (e: Exception) {
                ensureActive()
                problem = Net.plain(e).message ?: "Something went wrong."
            }
            ensureActive()
            loading = false
            if (force || isOld(s)) { readingGuide = force || guide.isEmpty; try { loadGuide(s) } finally { if (current?.id == s.id && isActive) readingGuide = false } }
        }
    }
    private fun <T> read(f: File, how: (java.io.InputStream) -> T?): T? = if (f.exists()) try { how(f.inputStream()) } catch (e: java.io.IOException) { null } else null

    private suspend fun CoroutineScope.load(s: Source) {
        val l = login(s)
        val new = if (l != null) {
            withContext(Dispatchers.IO) { l.check() }
            // Channels first. Then series and movies together, each shown as soon as it is there: a few thousand series don't wait for all the movies.
            var worst: Exception? = null
            val before = catalogue; val first = before.isEmpty
            val parts = HashMap<Kind, Pair<List<Group>, List<Entry>>>()
            fun all() = Kind.entries.mapNotNull { parts[it] }.let { p -> Catalogue(p.flatMap { it.first }, p.flatMap { it.second }) }
            suspend fun part(k: Kind) { try {
                parts[k] = withContext(Dispatchers.IO) { l.load(k) }
                ensureActive()
                if (first) show(all())
            } catch (e: CancellationException) { throw e } catch (e: Exception) { worst = e } }
            part(Kind.LIVE)
            coroutineScope { launch { part(Kind.SERIES) }; launch { part(Kind.MOVIE) } }
            // Some services don't like two questions at once. What still doesn't come stays as it was.
            for (k in listOf(Kind.SERIES, Kind.MOVIE)) if (k !in parts) part(k)
            for (k in Kind.entries) if (k !in parts && !first) before.groups.filter { it.kind == k }.takeIf { it.isNotEmpty() }?.let { g -> parts[k] = g to before.entries(k) }
            val c = all()
            if (c.isEmpty) throw worst ?: SourceError.Empty
            c
        } else withContext(Dispatchers.IO) { playlist(s) }
        ensureActive()
        show(new)
        withContext(writer) { Store.replace(catalogueFile(s)) { Store.write(new, it) } }
    }

    private suspend fun show(c: Catalogue) { catalogue = c; reshelve() }
    private suspend fun reshelve() {
        val c = catalogue; val id = current?.id; val h = history
        val hidden = if (unlocked || id == null) emptySet() else c.groups.mapNotNullTo(HashSet()) { g -> g.id.takeIf { h.isLocked(id, it) } }
        val gone = if (id == null) emptySet() else c.groups.mapNotNullTo(HashSet()) { g -> g.id.takeIf { h.isHidden(id, it) } }
        val built = withContext(Dispatchers.Default) {
            val shelves = Shelves(c, hidden, PlatformFile.list, gone)
            val owner = HashMap<String, String>()
            for ((series, eps) in c.episodes) for (e in eps) if (e.id !in owner) owner[e.id] = series
            shelves to owner
        }
        if (current?.id == id) { shelves = built.first; episodeOwner = built.second }
    }

    private suspend fun loadGuide(s: Source) {
        val l = login(s); val a = s.guide ?: l?.guide ?: catalogue.guide ?: return
        val more = if (s.guide == null && l?.backup != null) l.backup + a.removePrefix(l.server) else null
        val now = System.currentTimeMillis() / 1000; val channels = catalogue.entries(Kind.LIVE)
        if (channels.isEmpty()) return
        triedGuide[s.id] = System.currentTimeMillis()
        val g = scope.async(Dispatchers.IO) { listOfNotNull(a, more).firstNotNullOfOrNull { x -> try { Net.open(x).use { Guide.read(it, now - 2 * 3600, now + 48 * 3600, channels) } } catch (e: Exception) { null } } }.await() ?: return
        if (current?.id != s.id || work?.isActive != true) return
        if (!guide.isEmpty && g.typicalEnd <= guide.typicalEnd + 1800) stuck[s.id] = System.currentTimeMillis() else stuck.remove(s.id)
        guide = g
        withContext(writer) { Store.replace(guideFile(s)) { Store.write(g, it) } }
    }

    suspend fun ask(e: Entry) {
        val s = current ?: return
        if (mayAsk(e) && login(s) != null && !reaches(listed(e))) few.withPermit { if (mayAsk(e) && current?.id == s.id) askNow(s, e) }
    }
    private fun mayAsk(e: Entry) = since(askedAt[e.id]) > HALF_HOUR
    /** False when the service didn't answer: then it may be tried again in five minutes. */
    private suspend fun askNow(s: Source, e: Entry): Boolean {
        askedAt[e.id] = System.currentTimeMillis()
        val l = try { alone(e) } catch (x: CancellationException) { askedAt.remove(e.id); throw x }
        if (current?.id != s.id) return true
        if (l == null) { askedAt[e.id] = System.currentTimeMillis() - HALF_HOUR + 300_000; return false }
        if (l.isNotEmpty()) asked[e.id] = l
        return true
    }
    /** What the service says about one channel, of the time the guide shows. null: nothing at all. */
    private suspend fun alone(e: Entry): List<Programme>? {
        val l = current?.let(::login) ?: return emptyList()
        val now = System.currentTimeMillis() / 1000
        return withContext(Dispatchers.IO) { try { l.wholeGuide(e).filter { it.end > now - 2 * 3600 && it.start < now + 48 * 3600 } } catch (x: Exception) { null } }
    }

    /**
     * While somebody looks at the guide: goes through the channels nothing is known about and asks for them one at a time, the nearest to
     * [near] first, and looks now and then whether the whole guide is old. In a list of everything only around what is in sight.
     */
    suspend fun fill(all: List<Entry>, everything: Boolean, near: () -> Int) {
        while (true) {
            freshen()
            val s = current ?: return
            if (login(s) != null && !loading && !readingGuide) {
                val g = guide; val known = asked.keys.toSet(); val from = near()
                val left = withContext(Dispatchers.Default) { all.withIndex().filter { (i, e) -> (!everything || Math.abs(i - from) <= 150) && e.id !in known && mayAsk(e) && g.list(e).isEmpty() }.toMutableList() }
                var silent = 0; var n = 0; var found = 0
                while (left.isNotEmpty() && n < 2000 && silent < 5 && current?.id == s.id && !loading) {
                    val at = near(); val x = left.minBy { Math.abs(it.index - at) }; left.remove(x); val e = x.value
                    if (!mayAsk(e)) continue
                    n++
                    if (few.withPermit { askNow(s, e) }) silent = 0 else silent++
                    if (e.id in asked && ++found % 10 == 0) filled++
                    delay(100)
                }
                if (found % 10 != 0) filled++
            }
            delay(60_000)
        }
    }

    /** What is on this channel: from the guide, else asked for this channel alone. */
    suspend fun programmes(e: Entry): List<Programme> {
        val have = listed(e)
        return if (reaches(have)) have else Guide.longer(have, alone(e) ?: emptyList())
    }
    /** As much of it as is here. */
    fun listed(e: Entry) = Guide.longer(guide.list(e), asked[e.id] ?: emptyList())
    /** Some services' guide file ends after a few hours, while they know more when asked for one channel. */
    private fun reaches(l: List<Programme>) = (l.lastOrNull()?.end ?: 0) > System.currentTimeMillis() / 1000 + 10 * 3600

    /**
     * In groups without a guide, sports mostly, a channel's name is the match that is on. While such a group is on the screen its names are
     * asked for again every ten minutes. What plays goes on.
     */
    suspend fun renew(group: String) {
        val s = current ?: return; val l = login(s) ?: return; val list = shelves.byGroup[group] ?: return
        if (loading || !group.startsWith("live:") || group == "live:other" || guide.isEmpty && readingGuide) return
        val now = System.currentTimeMillis()
        if (now - (renewed[s.id + group] ?: 0) < 600_000 || Disk.age(catalogueFile(s)) < 600_000) return
        val g = guide
        if (withContext(Dispatchers.Default) { list.count { g.list(it).isNotEmpty() } * 2 >= list.size }) return
        renewed[s.id + group] = now
        val fresh = withContext(Dispatchers.IO) { try { l.channels(group) } catch (e: Exception) { emptyList() } }
        val c = catalogue; val i = c.entries.indexOfFirst { it.group == group }
        if (fresh.isEmpty() || i < 0 || current?.id != s.id || loading || c.entries.filter { it.group == group } == fresh) return
        val new = Catalogue(c.groups, c.entries.take(i) + fresh + c.entries.drop(i).filter { it.group != group }, c.episodes, c.guide)
        show(new)
        withContext(writer) { val f = catalogueFile(s); val t = f.lastModified(); Store.replace(f) { Store.write(new, it) }; f.setLastModified(t) } // the rest is as old as it was
    }
    /** What the service said about titles, for half an hour. It takes a second or two to answer, for a series with all its episodes. */
    private val told = object : LinkedHashMap<String, Pair<Long, Deferred<Details?>>>(32, .75f, true) { override fun removeEldestEntry(x: Map.Entry<String, Pair<Long, Deferred<Details?>>>) = size > 40 }
    /** null: the service didn't answer. */
    suspend fun details(e: Entry): Details? {
        val s = current; val l = s?.let(::login) ?: return Details(episodes = (catalogue.episodes[e.id] ?: emptyList()).sortedWith(Details.ORDER))
        val key = s.id + "/" + e.id
        told[key]?.let { (at, d) -> if (since(at) < HALF_HOUR && !(d.isCompleted && d.await() == null)) return d.await() }
        val d = scope.async(Dispatchers.IO) { repeat(2) { n -> try { return@async l.details(e) } catch (x: SourceError.NotAService) { return@async Details() } catch (x: Exception) { if (n == 0) delay(700) } }; null }
        told[key] = System.currentTimeMillis() to d
        return d.await()
    }
    /** Asks for a series somebody will probably open, so that its episodes are there by then. */
    fun expect(e: Entry) { if (e.kind == Kind.SERIES && !loading) scope.launch { details(e) } }
    /** The episode somebody is in the middle of, known without asking the service. */
    fun midway(e: Entry): History.Watched? = history.watched.firstOrNull { it.source == current?.id && it.entry.id == e.id && it.episode != null && it.share < 0.95 }

    // MARK: playing

    private fun isDemo(id: String) = sources.firstOrNull { it.id == id }?.place == Place.Demo
    /** Without Pro: live channels, the films that come with the app, and a few movies and episodes. */
    fun mayWatch(e: Entry, ep: Episode? = null, source: String? = current?.id) = Pro.owned || e.kind == Kind.LIVE || source != null && isDemo(source) || free.allows(e, ep)
    /** A line under the Play button. null: nothing to say. */
    fun freeNote(e: Entry, ep: Episode? = null): String? {
        if (Pro.owned || e.kind == Kind.LIVE || current?.let { isDemo(it.id) } == true) return null
        if (free.has(e, ep)) return "One of your free ${if (e.kind == Kind.MOVIE) "movies" else "episodes"}."
        val n = free.left(e.kind); val what = (if (e.kind == Kind.MOVIE) "movie" else "episode") + if (n == 1) "" else "s"
        return if (n > 0) "$n free $what left. Pro has no limit." else "You've watched your free $what. Pro has no limit."
    }
    private fun refuse(e: Entry) {
        offer = if (e.kind == Kind.MOVIE) "You've watched your ${FreeTitles.MOVIES} free movies. With Pro you can watch them all."
                else "You've watched your ${FreeTitles.EPISODES} free episodes. With Pro you can watch them all."
    }
    private fun start(p: Playable, at: Double, queue: List<Playable> = emptyList(), channels: List<Entry> = emptyList()) {
        Playback.report() // what still plays counts first
        if (!mayWatch(p.entry, p.episode)) { refuse(p.entry); return }
        Playback.play(p, at, queue, channels)
    }
    fun playable(e: Entry, ep: Episode? = null): Playable? {
        val s = current ?: return null
        val l = login(s)
        val a = if (l == null) listOfNotNull(ep?.address ?: e.address)
                else if (ep != null) l.addresses(ep) else l.addresses(e)
        if (a.isEmpty()) return null
        return Playable(a, e.title, ep?.let { "Season ${it.season}, episode ${it.number}: ${it.title}" } ?: "", s.id, e, ep)
    }
    /** [among]: the list a channel was chosen from, to go on to the next one in the player. */
    fun play(e: Entry, fromStart: Boolean = false, among: List<Entry> = emptyList()) {
        val s = current ?: return; val p = playable(e) ?: return
        if (e.kind == Kind.LIVE) keep(history.tunedIn(s.id, e))
        start(p, if (fromStart) 0.0 else history.place(s.id, e.id), channels = among)
    }
    /** On a TV: in the corner of the guide first. */
    fun corner(e: Entry, among: List<Entry>) { current?.let { keep(history.tunedIn(it.id, e)) }; playable(e)?.let { Playback.corner(it, among) } }
    /** For the player's own next and previous channel. */
    fun tuned(e: Entry): Playable? { current?.let { keep(history.tunedIn(it.id, e)) }; return playable(e) }
    fun play(e: Entry, ep: Episode, d: Details, fromStart: Boolean = false) {
        val s = current ?: return; val p = playable(e, ep) ?: return
        start(p, if (fromStart) 0.0 else history.place(s.id, ep.id), d.after(ep).mapNotNull { playable(e, it) })
    }
    /** From the "Continue watching" row; a finished episode leads to the next one. */
    fun resume(w: History.Watched) {
        val ep = w.episode ?: return play(w.entry)
        if (w.share < 0.95) {
            // It starts at once. Which episodes follow is known a moment later.
            play(w.entry, ep, Details())
            scope.launch { details(w.entry)?.after(ep)?.mapNotNull { playable(w.entry, it) }?.let { Playback.follow(w.entry, ep, it) } }
        } else {
            // The next one is only known from the list of episodes: the series' page shows while that comes.
            val page = Spot.Title(w.entry); Go.to(page)
            scope.launch {
                val d = details(w.entry) ?: return@launch
                val here = d.episodes.firstOrNull { it.id == ep.id } ?: return@launch
                if (Go.stack.lastOrNull() == page) d.after(here).firstOrNull()?.let { play(w.entry, it, d) }
            }
        }
    }

    // MARK: favourites, pins, locks

    fun isFavourite(e: Entry) = current?.let { history.isFavourite(it.id, e) } ?: false
    fun toggleFavourite(e: Entry) { current?.let { keep(history.toggleFavourite(it.id, e)); syncSoon() } }
    private fun entries(keys: List<String>): List<Entry> { val p = (current?.id ?: return emptyList()) + "/"; return keys.mapNotNull { if (it.startsWith(p)) shelves.byId[it.substring(p.length)] else null } }
    fun favourites(vararg kinds: Kind) = entries(history.favourites).filter { it.kind in kinds }
    val recentChannels get() = entries(history.channels)
    /** Continue watching: what this device recorded, plus resume positions synced from another device that aren't shown
     *  yet (a movie, or an episode mapped back to its series), newest first. */
    val watching: List<History.Watched> get() {
        val s = current ?: return emptyList()
        val out = history.watched.filter { it.source == s.id && it.entry.id in shelves.byId }.toMutableList()
        val have = out.mapTo(HashSet()) { it.entry.id }
        val p = "${s.id}/"
        for ((key, secs) in history.places) {
            if (!key.startsWith(p)) continue
            val id = key.substring(p.length)
            val at = (history.stamps[key] ?: 0L) / 1000
            val m = shelves.byId[id]
            if (m != null && m.kind == Kind.MOVIE) { if (id !in have) { out += History.Watched(s.id, m, null, secs, 0.0, at); have += id } }
            else {
                val sid = episodeOwner[id] ?: continue
                if (sid in have) continue
                val series = shelves.byId[sid] ?: continue
                val ep = catalogue.episodes[sid]?.firstOrNull { it.id == id } ?: continue
                out += History.Watched(s.id, series, ep, secs, ep.seconds ?: 0.0, at); have += sid
            }
        }
        return out.sortedByDescending { it.at }
    }
    fun forget(w: History.Watched) = keep(history.forget(w))

    // MARK: sync

    /** Load profiles then sync: called on launch and when the app returns to the front. */
    fun startSync() { scope.launch { Pro.loadProfiles(); sync() } }
    /** A little after a change, sync in the background (debounced so a burst of changes is one round-trip). */
    fun syncSoon() { syncJob?.cancel(); syncJob = scope.launch { delay(3000); sync() } }
    /** Push this device's changes for every signed-in source and merge back what the profile holds. Watch data only. */
    suspend fun sync() {
        if (!Pro.canSync || Pro.profile == null) return
        for (s in sources) {
            val fp = s.fingerprint ?: continue
            val reply = Pro.syncSource(fp, history.itemsFor(s.id)) ?: continue
            keep(history.merge(reply.items, s.id))
        }
    }

    fun isPinned(g: Group) = current?.let { history.isPinned(it.id, g.id) } ?: false
    fun togglePin(g: Group) { current?.let { keep(history.togglePin(it.id, g.id)) } }
    /** In the order they were pinned. A group that is locked or gone isn't there. */
    fun pinned(k: Kind): List<Group> {
        val p = (current?.id ?: return emptyList()) + "/"
        if (history.pinned.isEmpty()) return emptyList()
        val here = (shelves.platforms[k] ?: emptyList()) + (shelves.groups[k] ?: emptyList())
        return history.pinned.mapNotNull { x -> if (x.startsWith(p)) here.firstOrNull { it.id == x.substring(p.length) } else null }
    }
    val allGroups get() = catalogue.groups
    /** Without the locked ones, unless the code was typed in. */
    val openGroups: List<Group> get() = current?.let { s -> shelves; catalogue.groups.filter { unlocked || !history.isLocked(s.id, it.id) } } ?: emptyList()
    fun isHidden(g: Group) = current?.let { history.isHidden(it.id, g.id) } == true
    /** Shows after [sortAgain]. */
    fun hide(l: List<Group>, on: Boolean) { current?.let { keep(history.hide(it.id, l.map { g -> g.id }, on)) } }
    fun sortAgain() { scope.launch { reshelve() } }
    /** The channel before this one, to go back to. */
    fun before(e: Entry): Entry? = recentChannels.firstOrNull { it.id != e.id }
    fun isLocked(g: Group) = current?.let { history.isLocked(it.id, g.id) } ?: false
    fun toggleLock(g: Group) { current?.let { keep(history.toggleLock(it.id, g.id)); scope.launch { reshelve() } } }
    val hasLocks get() = history.locked.isNotEmpty()
    fun showLocked(v: Boolean) { unlocked = v; scope.launch { reshelve() } }

    /** About once a week. Nothing is sent along; when it doesn't work, the list we have stays. */
    fun renewPlatforms() { scope.launch(Dispatchers.IO) { PlatformFile.renew() } }
}

/** Which platform a title was made for: the list in the app, or the one from the website if that is newer (from the next start on). */
object PlatformFile {
    private val fetched = File(Disk.own, "platforms.tsv")
    val list: PlatformList by lazy {
        val inside = app.assets.open("platforms.tsv").use { it.readBytes() }
        val other = if (fetched.exists()) try { fetched.readBytes() } catch (e: java.io.IOException) { null } else null
        PlatformList(if (other != null && PlatformList.day(other) > PlatformList.day(inside)) other else inside)
    }
    fun renew() {
        val now = System.currentTimeMillis()
        if (Math.abs(now - prefs.getLong("platforms.asked", 0)) < 7 * 86_400_000L) return
        try {
            val d = Net.open("https://sofalark.com/platforms.tsv").use { it.readBytes() }
            prefs.edit().putLong("platforms.asked", now).apply()
            if (PlatformList.whole(d)) Store.replace(fetched) { it.write(d) }
        } catch (e: Exception) { }
    }
}

/** Who is in which film: pieces of a list on the website, by the first two letters of a name (see [People]). Only those two letters are asked for. */
object PeopleFile {
    private val folder by lazy { File(app.cacheDir, "people").apply { mkdirs() } }
    private val missed = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private fun file(typed: String) = People.piece(typed)?.let { File(folder, "$it.tsv") }
    fun kept(typed: String): ByteArray? = try { file(typed)?.takeIf { it.exists() }?.readBytes() } catch (e: java.io.IOException) { null }
    /** Not there yet, or a week old. After a failure not again for some minutes. */
    fun wanted(typed: String): Boolean {
        val f = file(typed) ?: return false
        return Disk.age(f) > 7 * 86_400_000L && System.currentTimeMillis() - (missed[f.name] ?: 0) > 5 * 60_000
    }
    fun fetch(typed: String): ByteArray? {
        val f = file(typed) ?: return null
        try {
            val d = Net.open(BuildConfig.PEOPLE + f.name).use { it.readBytes() }
            if (People.whole(d)) { Store.replace(f) { it.write(d) }; return d }
        } catch (e: Exception) { }
        missed[f.name] = System.currentTimeMillis()
        return null
    }
}
