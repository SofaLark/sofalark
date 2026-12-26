package com.sofalark.app.cast

import android.content.Context
import android.net.wifi.WifiManager
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.sofalark.app.Net
import com.sofalark.app.app
import com.sofalark.app.player.Playable
import com.sofalark.app.player.Playback
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Plays on a TV in the same Wi-Fi (DLNA, which Samsung, LG and most others have). The TV gets the address and fetches the film
 * itself; when it refuses, the film goes through the phone. DTS and TrueHD sound, which most TVs can't play, is turned into
 * Dolby Digital on the way. Main thread; the talking is done elsewhere.
 */
object Cast {
    var tvs by mutableStateOf<List<UpnpCast.Renderer>>(emptyList()); private set
    var searching by mutableStateOf(false); private set
    var tv by mutableStateOf<UpnpCast.Renderer?>(null); private set
    var item by mutableStateOf<Playable?>(null); private set
    var queue by mutableStateOf<List<Playable>>(emptyList()); private set
    /** The TV is being asked to play. */
    var busy by mutableStateOf(false); private set
    var paused by mutableStateOf(false); private set
    var seconds by mutableStateOf(0.0); private set
    var length by mutableStateOf(0.0); private set
    /** What the viewer should know: why something didn't work, or that it takes a moment. */
    var note by mutableStateOf<String?>(null); private set

    private val scope = MainScope()
    @OptIn(ExperimentalCoroutinesApi::class) private val line = Dispatchers.IO.limitedParallelism(1) // a TV gets one question at a time
    private val relay by lazy { CastRelay() }
    private var watch: Job? = null
    private var jump: Job? = null
    /** The TV's stream begins at this second of the film; only when the sound is converted. */
    private var base = 0.0
    private var converted = false
    private var startedAt = 0L

    fun search() {
        if (searching) return
        searching = true
        scope.launch {
            val found = withContext(Dispatchers.IO) {
                val lock = (app.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.createMulticastLock("sofalark:cast")?.apply { setReferenceCounted(false) }
                try { lock?.acquire(); UpnpCast.discover(3000) } catch (e: RuntimeException) { emptyList() } finally { if (lock?.isHeld == true) lock.release() }
            }
            tvs = (found + tvs.filter { t -> found.none { it.udn == t.udn } }).sortedBy { it.name.lowercase() }
            searching = false
        }
    }

    /** [done]: whether the TV took it. */
    fun play(t: UpnpCast.Renderer, p: Playable, at: Double, long: Double, then: List<Playable>, done: (Boolean) -> Unit = {}) {
        report()
        watch?.cancel(); jump?.cancel()
        tv = t; item = p; queue = then; busy = true; paused = false; seconds = at; length = long; base = 0.0; converted = false
        note = "Asking ${t.name}…"
        CastService.start(app)
        watch = scope.launch {
            val why = send(t, p, if (at > 30) at else 0.0)
            if (!isActive) return@launch
            busy = false
            if (why != null) { val n = "${t.name} didn't take it.\n$why"; clear(); note = n; done(false); return@launch }
            note = null; startedAt = SystemClock.elapsedRealtime()
            done(true)
            follow(t, p)
        }
    }

    /** The ways to a TV, one after the other. Returns why none worked. */
    private suspend fun send(t: UpnpCast.Renderer, p: Playable, at: Double): String? = withContext(line) {
        DtsConverter.agent = p.entry.agent ?: Net.agent
        val url = p.addresses[0]
        if (!p.live && DtsConverter.available() && DtsConverter.needsConverting(url, true)) {
            scope.launch { note = "Getting the sound ready for ${t.name}. This takes about 10 seconds…" }
            convert(t, p, at)?.let { why -> if (why.isEmpty()) return@withContext null }
        }
        val straight = UpnpCast.play(t, url, p.title)
        val why = if (straight == null) null else {
            val mine = relay.urlFor(url) ?: return@withContext "The phone isn't on Wi-Fi."
            val through = UpnpCast.play(t, mine, p.title) ?: null
            if (through == null) null else if (through == straight) through else "$straight; through the phone: $through"
        }
        if (why == null && at > 0) { delay(2500); if (UpnpCast.seek(t, (at * 1000).toLong()) != null) { delay(3000); UpnpCast.seek(t, (at * 1000).toLong()) } }
        why
    }
    /** Empty: it plays. */
    private fun convert(t: UpnpCast.Renderer, p: Playable, at: Double): String {
        val url = p.addresses[0]; val from = if (url.startsWith("http://")) at else 0.0
        val mine = relay.urlFor(url, true, DtsVariant.DEFAULT, (from * 1000).toLong()) ?: return "The phone isn't on Wi-Fi."
        // A TV gives up after a few seconds of silence: it isn't told before the first of the film is there.
        if (!relay.warmUp(mine, 40_000)) return "The sound couldn't be prepared."
        UpnpCast.play(t, mine, p.title, true)?.let { return it }
        base = from; converted = true
        return ""
    }

    /** Asks the TV every few seconds how far it is, remembers the place, and goes on to the next episode. */
    private suspend fun follow(t: UpnpCast.Renderer, p: Playable) {
        var played = false; var silent = 0; var n = 0
        while (scope.isActive && tv === t && item == p) {
            delay(3000)
            if (busy || jump?.isActive == true) continue
            val (state, at, long) = withContext(line) { Triple(UpnpCast.state(t), UpnpCast.position(t), if (length <= 0 && !p.live) UpnpCast.length(t) else -1) }
            if (tv !== t || item != p) return
            if (state == null) { if (++silent > 20) { note = "${t.name} doesn't answer any more."; clear(keepNote = true); return }; continue }
            silent = 0
            if (state == "PLAYING") played = true
            paused = state.startsWith("PAUSED")
            val fresh = SystemClock.elapsedRealtime() - startedAt > 8000 // before that some TVs still tell where the last film was
            if (long > 0 && !converted) length = long / 1000.0
            if (fresh && at >= 0 && state != "STOPPED") { seconds = base + at / 1000.0; if (++n % 5 == 0) report() }
            if (played && fresh && (state == "STOPPED" || state == "NO_MEDIA_PRESENT")) {
                val finished = !p.live && length > 0 && seconds > length - maxOf(60.0, length * 0.03)
                report()
                val next = queue.firstOrNull()
                if (finished && next != null) { if (Playback.allows(next)) scope.launch { play(t, next, 0.0, next.episode?.seconds ?: 0.0, queue.drop(1)) } else { clear(); Playback.onRefused?.invoke(next) } }
                else clear() // somebody stopped it with the TV's own remote
                return
            }
        }
    }

    fun toggle() {
        val t = tv ?: return; val p = !paused
        paused = p
        scope.launch { val why = withContext(line) { if (p) UpnpCast.pause(t) else UpnpCast.resume(t) }; if (why != null) { paused = !p; note = "${t.name} can't pause this." } else note = null }
    }
    /** Several taps count together. A film with converted sound starts anew at the other place, which takes a moment. */
    fun seek(to: Double) {
        val t = tv ?: return; val p = item ?: return
        if (p.live || converted && !p.addresses[0].startsWith("http://")) { note = "This can't be moved on the TV."; return }
        val at = to.coerceIn(0.0, if (length > 0) maxOf(0.0, length - 5) else Double.MAX_VALUE)
        seconds = at
        jump?.cancel()
        jump = scope.launch {
            delay(900)
            if (!converted) { val why = withContext(line) { UpnpCast.seek(t, (at * 1000).toLong()) }; note = if (why == null) null else "${t.name} can't move in this film."; startedAt = SystemClock.elapsedRealtime() - 5000; return@launch }
            note = "Moving to another place. This takes about 10 seconds…"
            val why = withContext(line) { relay.stallConversions(); convert(t, p, at) }
            startedAt = SystemClock.elapsedRealtime()
            note = why.ifEmpty { null }
        }
    }
    fun next() { val t = tv ?: return; val n = queue.firstOrNull() ?: return; report(); if (Playback.allows(n)) play(t, n, 0.0, n.episode?.seconds ?: 0.0, queue.drop(1)) else { stop(); Playback.onRefused?.invoke(n) } }

    fun stop() {
        report()
        val t = tv
        clear()
        if (t != null) scope.launch(line) { UpnpCast.stop(t); relay.stopConversions() }
    }
    private fun clear(keepNote: Boolean = false) {
        val w = watch
        tv = null; item = null; queue = emptyList(); busy = false; paused = false; seconds = 0.0; length = 0.0; converted = false; base = 0.0
        if (!keepNote) note = null
        watch = null; jump?.cancel(); w?.cancel()
        CastService.stop(app)
    }
    fun read() { note = null }

    private fun report() { val p = item ?: return; if (!p.live && !busy && length > 0 && seconds > 0) Playback.onStopped?.invoke(p, seconds, length) }
}
