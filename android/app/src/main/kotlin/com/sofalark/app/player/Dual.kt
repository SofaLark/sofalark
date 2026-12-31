package com.sofalark.app.player

import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import com.sofalark.app.AppModel
import com.sofalark.app.Go
import com.sofalark.app.Net
import com.sofalark.app.Pro
import com.sofalark.app.SofalarkTheme
import com.sofalark.app.app
import com.sofalark.app.prefs
import com.sofalark.app.tv.DualScreen
import com.sofalark.app.tv.TvGo
import com.sofalark.app.tv.TvTab

/**
 * Two things at once on a TV, side by side or one above the other. Each half is chosen like anything else: while a half waits for
 * something ([picking]), whatever is played next goes there instead of starting.
 */
object Dual {
    class Half(val p: Playable, val at: Double)
    enum class Fit(val word: String) { WHOLE("Whole picture"), FILL("Fill, cut the edges"), STRETCH("Stretch") }

    val halves = mutableStateListOf<Half?>(null, null)
    var picking by mutableStateOf<Int?>(null)
    /** The half with the frame around it. It has the sound, unless a half has a speaker of its own. */
    var active by mutableIntStateOf(0)
    val muted = mutableStateListOf(false, false)
    /** The speaker or headphones of a half. null: the TV. */
    val speaker = mutableStateListOf<Int?>(null, null)

    private var above by mutableStateOf(prefs.getBoolean("dual.above", false))
    var stacked: Boolean get() = above; set(v) { above = v; prefs.edit().putBoolean("dual.above", v).apply() }
    private var kept by mutableStateOf(Fit.entries.firstOrNull { it.name == prefs.getString("dual.fit", null) } ?: Fit.WHOLE)
    var fit: Fit get() = kept; set(v) { kept = v; prefs.edit().putString("dual.fit", v.name).apply() }

    fun word(i: Int) = if (stacked) (if (i == 0) "top" else "bottom") else if (i == 0) "left" else "right"
    fun pick(i: Int) { picking = i; if (TvGo.tab == TvTab.DUAL) TvGo.tab = TvTab.LIVE }
    fun clear() { halves[0] = null; halves[1] = null; picking = null }

    /** Takes what somebody chose, if a half waits for it. */
    fun take(p: Playable, seconds: Double): Boolean {
        val i = picking ?: return false
        halves[i] = Half(p, seconds); picking = null; active = i
        Go.stack.clear(); TvGo.tab = TvTab.DUAL
        if (halves[1 - i] != null) start()
        return true
    }
    /** From the player: this one stays, the other half is chosen now. */
    fun with(p: Playable, seconds: Double) { clear(); halves[0] = Half(p, seconds); active = 0; Go.stack.clear(); TvGo.tab = TvTab.DUAL }
    fun start() {
        if (halves.any { it == null }) return
        if (!Pro.owned) { AppModel.offer = "Two screens at once come with Pro."; return }
        app.startActivity(Intent(app, DualActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // MARK: where the sound goes

    private val manager get() = app.getSystemService(AudioManager::class.java)
    /** Headphones and speakers that are connected now, besides the TV. */
    fun speakers(): List<AudioDeviceInfo> = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { it.type in OWN }.distinctBy { it.productName.toString() + it.type }
    fun tv(): AudioDeviceInfo? = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).run { firstOrNull { it.type == AudioDeviceInfo.TYPE_HDMI || it.type == 10 || it.type == 29 } ?: firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER } } // 10: HDMI ARC, 29: eARC
    private val OWN = setOf(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE, 22, 23, 26, 27) // USB headset, hearing aid, Bluetooth LE
}

/** One of the two. Simpler than [Playback]: no list of channels, no subtitles, but the same decoders and the same patience. */
@OptIn(UnstableApi::class)
class DualSide(val index: Int, half: Dual.Half) {
    val p = half.p
    var player by mutableStateOf<ExoPlayer?>(null); private set
    var note by mutableStateOf<String?>("Loading…"); private set
    var running by mutableStateOf(true); private set
    private val main = Handler(Looper.getMainLooper()); private var again: Runnable? = null
    private var at = (half.at * 1000).toLong(); private var address = 0; private var hls = false; private var way = Playback.Way.FIRST; private var tries = 0; private var ready = false

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(s: Int) {
            if (s == Player.STATE_READY) { ready = true; note = null; Playback.onWorks?.invoke(p, p.addresses[address]) } else if (s == Player.STATE_BUFFERING) note = "Loading…"
            else if (s == Player.STATE_ENDED) { if (p.live) retry("The channel stopped sending.") else note = "The end" }
        }
        override fun onIsPlayingChanged(on: Boolean) { if (on) main.postDelayed({ if (player?.isPlaying == true) tries = 0 }, 20_000) }
        override fun onPlayWhenReadyChanged(on: Boolean, why: Int) { running = on }
        override fun onPlayerError(e: PlaybackException) = failed(e)
    }

    fun open() {
        close()
        val own = way == Playback.Way.OWN
        val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setConnectTimeoutMs(15_000).setReadTimeoutMs(20_000)
            .setUserAgent(p.entry.agent ?: if (p.live && tries > 0) "VLC/3.0.20 LibVLC/3.0.20" else Net.agent)
        val x = ExoPlayer.Builder(app, Playback.decoders(way), DefaultMediaSourceFactory(http, Readers(DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true))))
            // Two at once have to share what memory a stick has.
            .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(15_000, 40_000, 1_500, 3_000).setTargetBufferBytes((Runtime.getRuntime().maxMemory() / 5).coerceIn(24L shl 20, 90L shl 20).toInt()).setPrioritizeTimeOverSizeThresholds(false).build())
            // Without asking for the sound to itself: one would silence the other.
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), false)
            .setWakeMode(C.WAKE_MODE_NETWORK).build()
        x.trackSelectionParameters = x.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).run { if (!p.live) Sound.chosen.language?.let { setPreferredAudioLanguages(it) }; this }.build()
        x.addListener(listener); player = x; voice()
        val m = MediaItem.Builder().setUri(p.addresses[address]); if (hls) m.setMimeType(MimeTypes.APPLICATION_M3U8)
        if (!p.live && at > 0) x.setMediaItem(m.build(), at) else x.setMediaItem(m.build())
        note = "Loading…"; x.playWhenReady = running; x.prepare()
    }

    private fun failed(e: PlaybackException) {
        val x = player ?: return
        if (!p.live && x.currentPosition > 0) at = x.currentPosition
        if (e.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) { x.seekToDefaultPosition(); x.prepare(); return }
        if (e.errorCode in Playback.DECODERS) {
            way = when (way) { Playback.Way.FIRST -> Playback.Way.OWN; Playback.Way.OWN -> Playback.Way.ANDROID; else -> { note = "This ${com.sofalark.app.tv.device} can't show this one next to the other."; return } }
            soon(0); return
        }
        val strange = e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED || e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED
        if (strange && !ready && !hls) { hls = true; soon(0); return }
        hls = false
        if (!ready && address + 1 < p.addresses.size) { address++; soon(0); return }
        retry(Playback.reason(e))
    }
    private fun retry(why: String) {
        if (tries++ < 3) { if (!ready) address = 0; note = "Trying again…"; soon(1_500L * tries); return }
        note = "$why\n\nIf your account allows only one stream at a time, the second one is refused."; player?.stop()
    }
    private fun soon(wait: Long) { again?.let(main::removeCallbacks); again = Runnable { open() }.also { main.postDelayed(it, wait) } }

    /** Which of the two is heard, and where. */
    fun voice() {
        val x = player ?: return
        val all = Dual.speakers(); val mine = Dual.speaker[index]?.let { id -> all.firstOrNull { it.id == id } }
        val anyOwn = Dual.speaker.any { id -> id != null && all.any { it.id == id } }
        x.volume = if (Dual.muted[index]) 0f else if (anyOwn || Dual.active == index) 1f else 0f
        x.setPreferredAudioDevice(mine ?: if (anyOwn) Dual.tv() else null)
    }
    fun toggle() { player?.let { if (it.playWhenReady) it.pause() else { if (p.live) it.seekToDefaultPosition(); it.play() } } }
    fun skip(ms: Long) { val x = player ?: return; if (!p.live && x.isCurrentMediaItemSeekable) x.seekTo((x.currentPosition + ms).coerceIn(0, if (x.duration > 0) maxOf(0, x.duration - 2000) else Long.MAX_VALUE)) }
    fun place() = if (p.live || player?.playbackState == Player.STATE_ENDED) 0.0 else (player?.currentPosition?.takeIf { ready } ?: at) / 1000.0
    /** Keeps the place in a film, as the player does. */
    fun report() { val x = player ?: return; if (!p.live && ready && x.duration > 0) Playback.onStopped?.invoke(p, x.currentPosition / 1000.0, x.duration / 1000.0) }
    fun close() { report(); again?.let(main::removeCallbacks); again = null; player?.removeListener(listener); player?.release(); player = null; ready = false }
}

class DualActivity : ComponentActivity() {
    private var sides: List<DualSide> = emptyList()
    /** Somebody is in Android's settings to pair headphones: both stay as they are. */
    var pairing = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val h = Dual.halves.toList().filterNotNull(); if (h.size < 2) { finish(); return }
        enableEdgeToEdge(); window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.getInsetsController(window, window.decorView).hide(WindowInsetsCompat.Type.systemBars())
        sides = h.mapIndexed { i, x -> DualSide(i, x) }
        setContent { SofalarkTheme { DualScreen(sides, this) } }
        sides.forEach { it.open() }
    }
    override fun onResume() { super.onResume(); pairing = false; sides.forEach { it.voice() } }
    override fun onStop() { super.onStop(); if (!pairing && !isFinishing) finish() }
    override fun finish() {
        for (s in sides) Dual.halves[s.index]?.let { if (it.p == s.p) Dual.halves[s.index] = Dual.Half(s.p, s.place()) } // to go on from here next time
        sides.forEach { it.close() }
        super.finish()
    }
}
