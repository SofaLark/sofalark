package com.sofalark.app

import android.content.Context
import androidx.compose.runtime.getValue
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
    private val few = Semaphore(2)
    private var catalogue = Catalogue()
    private var work: Job? = null

    init {
        Playback.onStopped = { p, at, length ->
            keep(history.stopped(p.source, p.entry, p.episode, at, length))
            if (!Pro.owned && !isDemo(p.source)) free.watched(p.entry, p.episode, at, length).let { if (it != free) { free = it; freeFile.edit().putString("titles", it.text).apply() } }
        }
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

    fun login(s: Source): Login? = (s.place as? Place.Service)?.let { Login(it.server, it.user, Secrets.get(s.id) ?: "", Net) }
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

    fun select(s: Source) {
        current = s
        prefs.edit().putString("source", s.id).apply()
        shelves = Shelves.none; guide = Guide(); problem = null; catalogue = Catalogue(); asked.clear()
        run(s, false)
    }
    fun refresh() { asked.clear(); current?.let { run(it, true) } }
    /** Android keeps an app for days: what is on now has to come from today's guide. */
    fun lookAgain() { current?.let { if (work?.isActive != true && Disk.age(guideFile(it)) > HALF_DAY && Disk.age(catalogueFile(it)) > HALF_DAY) run(it, false) } }

    private fun run(s: Source, force: Boolean) {
        work?.cancel()
        loading = true; readingGuide = false; problem = null
        work = scope.launch {
            if (catalogue.isEmpty) withContext(Dispatchers.IO) { read(catalogueFile(s)) { Store.catalogue(it) } }?.let { c ->
                ensureActive(); show(c)
                withContext(Dispatchers.IO) { read(guideFile(s)) { Store.guide(it) } }?.let { ensureActive(); guide = it }
            }
            if (force || catalogue.isEmpty || Disk.age(catalogueFile(s)) > HALF_DAY) try { load(s) } catch (e: CancellationException) { throw e } catch (e: Exception) {
                ensureActive()
                problem = Net.plain(e).message ?: "Something went wrong."
            }
            ensureActive()
            loading = false
            if (force || guide.isEmpty || Disk.age(guideFile(s)) > HALF_DAY) { readingGuide = true; try { loadGuide(s) } finally { if (current?.id == s.id && isActive) readingGuide = false } }
        }
    }
    private fun <T> read(f: File, how: (java.io.InputStream) -> T?): T? = if (f.exists()) try { how(f.inputStream()) } catch (e: java.io.IOException) { null } else null

    private suspend fun CoroutineScope.load(s: Source) {
        val l = login(s)
        val new = if (l != null) {
            withContext(Dispatchers.IO) { l.check() }
            // Channels first, then movies, then series, each shown as soon as it is there.
            var worst: Exception? = null
            val first = catalogue.isEmpty
            var c = Catalogue()
            for (k in Kind.entries) try {
                val (g, e) = withContext(Dispatchers.IO) { l.load(k) }
                ensureActive()
                c = Catalogue(c.groups + g, c.entries + e)
                if (first) show(c)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { worst = e }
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
        val s = withContext(Dispatchers.Default) { Shelves(c, hidden, PlatformFile.list) }
        if (current?.id == id) shelves = s
    }

    private suspend fun loadGuide(s: Source) {
        val a = s.guide ?: login(s)?.guide ?: catalogue.guide ?: return
        val now = System.currentTimeMillis() / 1000; val channels = catalogue.entries(Kind.LIVE)
        if (channels.isEmpty()) return
        val g = scope.async(Dispatchers.IO) { try { Net.open(a).use { Guide.read(it, now - 2 * 3600, now + 48 * 3600, channels) } } catch (e: Exception) { null } }.await() ?: return
        if (current?.id != s.id || work?.isActive != true) return
        guide = g
        withContext(writer) { Store.replace(guideFile(s)) { Store.write(g, it) } }
    }

    suspend fun ask(e: Entry) {
        val s = current ?: return
        if (e.id in asked || login(s) == null) return
        few.withPermit { if (e.id !in asked) { val l = programmes(e); if (current?.id == s.id) asked[e.id] = l } }
    }

    /** What is on this channel: from the guide, else asked for this channel alone. */
    suspend fun programmes(e: Entry): List<Programme> {
        guide.list(e).let { if (it.isNotEmpty()) return it }
        val l = current?.let(::login) ?: return emptyList()
        return withContext(Dispatchers.IO) { try { l.shortGuide(e) } catch (x: Exception) { emptyList() } }
    }
    suspend fun details(e: Entry): Details {
        val l = current?.let(::login) ?: return Details(episodes = (catalogue.episodes[e.id] ?: emptyList()).sortedWith(Details.ORDER))
        return withContext(Dispatchers.IO) { try { l.details(e) } catch (x: Exception) { Details() } }
    }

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
                else if (ep != null) listOf(l.address(ep)) else listOfNotNull(l.address(e), if (e.kind == Kind.LIVE) l.address(e, hls = true) else null)
        if (a.isEmpty()) return null
        return Playable(a, e.title, ep?.let { "Season ${it.season}, episode ${it.number}: ${it.title}" } ?: "", s.id, e, ep)
    }
    /** [among]: the list a channel was chosen from, to go on to the next one in the player. */
    fun play(e: Entry, fromStart: Boolean = false, among: List<Entry> = emptyList()) {
        val s = current ?: return; val p = playable(e) ?: return
        if (e.kind == Kind.LIVE) keep(history.tunedIn(s.id, e))
        start(p, if (fromStart) 0.0 else history.place(s.id, e.id), channels = among)
    }
    /** For the player's own next and previous channel. */
    fun tuned(e: Entry): Playable? { current?.let { keep(history.tunedIn(it.id, e)) }; return playable(e) }
    fun play(e: Entry, ep: Episode, d: Details, fromStart: Boolean = false) {
        val s = current ?: return; val p = playable(e, ep) ?: return
        start(p, if (fromStart) 0.0 else history.place(s.id, ep.id), d.after(ep).mapNotNull { playable(e, it) })
    }
    /** From the "Continue watching" row; a finished episode leads to the next one. */
    fun resume(w: History.Watched) {
        val ep = w.episode ?: return play(w.entry)
        scope.launch {
            val d = details(w.entry)
            val here = d.episodes.firstOrNull { it.id == ep.id } ?: return@launch play(w.entry, ep, d)
            if (w.share >= 0.95) d.after(here).firstOrNull()?.let { play(w.entry, it, d) } else play(w.entry, here, d)
        }
    }

    // MARK: favourites, pins, locks

    fun isFavourite(e: Entry) = current?.let { history.isFavourite(it.id, e) } ?: false
    fun toggleFavourite(e: Entry) { current?.let { keep(history.toggleFavourite(it.id, e)) } }
    private fun entries(keys: List<String>): List<Entry> { val p = (current?.id ?: return emptyList()) + "/"; return keys.mapNotNull { if (it.startsWith(p)) shelves.byId[it.substring(p.length)] else null } }
    fun favourites(vararg kinds: Kind) = entries(history.favourites).filter { it.kind in kinds }
    val recentChannels get() = entries(history.channels)
    val watching get() = history.watched.filter { it.source == current?.id && it.entry.id in shelves.byId }
    fun forget(w: History.Watched) = keep(history.forget(w))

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
