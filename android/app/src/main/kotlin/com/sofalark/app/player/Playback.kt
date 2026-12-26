package com.sofalark.app.player

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.session.MediaSession
import com.sofalark.app.AppModel
import com.sofalark.app.Net
import com.sofalark.app.app
import com.sofalark.app.cast.Cast
import com.sofalark.app.cast.UpnpCast
import com.sofalark.core.Entry
import com.sofalark.core.Episode
import com.sofalark.core.Kind
import java.util.Locale

/** One thing to play. A live channel can have more than one address: they are tried in turn. */
data class Playable(val addresses: List<String>, val title: String, val subtitle: String, val source: String, val entry: Entry, val episode: Episode?) {
    val live get() = entry.kind == Kind.LIVE
}

/**
 * What plays: starts where the viewer left off, goes on to the next episode, tries a live channel again when it breaks off.
 * [PlayerActivity] shows it. Main thread only.
 */
@OptIn(UnstableApi::class)
object Playback {
    /** Set by the app: where playback stopped (seconds, length). */
    var onStopped: ((Playable, Double, Double) -> Unit)? = null
    /** Whether the next episode may start by itself, and what to do when it may not. */
    var allows: (Playable) -> Boolean = { true }
    var onRefused: ((Playable) -> Unit)? = null

    var player by mutableStateOf<ExoPlayer?>(null); private set
    var item by mutableStateOf<Playable?>(null); private set
    var queue by mutableStateOf<List<Playable>>(emptyList()); private set
    var channels by mutableStateOf<List<Entry>>(emptyList()); private set
    /** What went wrong, for the viewer. */
    var problem by mutableStateOf<String?>(null); private set
    var playing by mutableStateOf(false); private set
    var waiting by mutableStateOf(true); private set
    /** Goes up when the choice of sounds and subtitles changed. */
    var tracks by mutableIntStateOf(0); private set
    /** The player screen should go. */
    var onClose: (() -> Unit)? = null

    private var session: MediaSession? = null
    private val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setConnectTimeoutMs(15_000).setReadTimeoutMs(20_000)
    /** A server that says no is not asked again at once: that is for [again], which waits a little longer each time. */
    private val patience = object : DefaultLoadErrorHandlingPolicy() {
        override fun getRetryDelayMsFor(i: LoadErrorHandlingPolicy.LoadErrorInfo) = if (i.exception is HttpDataSource.InvalidResponseCodeException) C.TIME_UNSET else super.getRetryDelayMsFor(i)
    }
    private val main = Handler(Looper.getMainLooper())
    private var address = 0
    private var asHls = false
    private var tries = 0
    private var startAt = 0L
    private var ready = false
    private var retry: Runnable? = null

    fun play(p: Playable, seconds: Double, queue: List<Playable>, channels: List<Entry>) {
        report()
        Cast.tv?.let { Cast.play(it, p, seconds, p.episode?.seconds ?: 0.0, queue); return } // the TV goes on with what is chosen next
        this.queue = queue; this.channels = channels
        wanted = null
        open(p, seconds)
        app.startActivity(Intent(app, PlayerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun make(live: Boolean): ExoPlayer {
        val sound = DefaultRenderersFactory(app).setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON).setEnableDecoderFallback(true)
        val memory = if (live) DefaultLoadControl.Builder().setBufferDurationsMs(15_000, 40_000, 1_200, 3_000).build() else DefaultLoadControl.Builder().setBufferDurationsMs(30_000, 60_000, 1_500, 4_000).build()
        val x = ExoPlayer.Builder(app, sound, DefaultMediaSourceFactory(http, DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true)).setLoadErrorHandlingPolicy(patience)).setLoadControl(memory)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true).setWakeMode(C.WAKE_MODE_NETWORK).setSeekBackIncrementMs(10_000).setSeekForwardIncrementMs(10_000).build()
        // Subtitles that a file only marks as "default" stay off until somebody chooses them; "forced" ones (signs, foreign lines) show.
        x.trackSelectionParameters = x.trackSelectionParameters.buildUpon().setIgnoredTextSelectionFlags(C.SELECTION_FLAG_DEFAULT)
            .setPreferredAudioLanguage(Locale.getDefault().language).build() // of several sounds the one in the phone's language
        x.addListener(listener)
        return x
    }

    private fun open(p: Playable, seconds: Double) {
        retry?.let(main::removeCallbacks); retry = null
        val old = player
        if (old == null || item?.live != p.live) { // live and films buffer differently
            session?.release(); session = null
            old?.removeListener(listener); old?.release()
            player = make(p.live).also { session = MediaSession.Builder(app, it).setId("sofalark").build() }
        }
        item = p; problem = null; address = 0; asHls = false; tries = 0; ready = false
        startAt = (seconds * 1000).toLong()
        prepare()
    }

    private fun prepare() {
        val p = item ?: return; val x = player ?: return
        http.setUserAgent(p.entry.agent ?: Net.agent)
        val m = MediaItem.Builder().setUri(p.addresses[address])
            .setMediaMetadata(MediaMetadata.Builder().setTitle(p.title).setArtist(p.subtitle.ifEmpty { null }).setArtworkUri((p.episode?.art ?: p.entry.art)?.let(android.net.Uri::parse)).build())
        if (asHls) m.setMimeType(MimeTypes.APPLICATION_M3U8)
        waiting = true
        if (startAt > 0) x.setMediaItem(m.build(), startAt) else x.setMediaItem(m.build())
        x.prepare(); x.play()
    }

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(on: Boolean) { playing = on; if (!on) report() }
        override fun onPlaybackStateChanged(state: Int) {
            waiting = state == Player.STATE_BUFFERING || state == Player.STATE_IDLE && problem == null
            if (state == Player.STATE_READY) { ready = true; problem = null; if (item?.live == true) main.postDelayed({ if (playing) tries = 0 }, 20_000) }
            if (state == Player.STATE_ENDED) if (item?.live == true) again("the channel stopped sending") else finished()
        }
        override fun onTracksChanged(t: Tracks) { tracks++; choose(t) }
        override fun onPlayerError(e: PlaybackException) = failed(e)
    }

    private fun failed(e: PlaybackException) {
        val p = item ?: return; val x = player ?: return
        if (e.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) { x.seekToDefaultPosition(); x.prepare(); return }
        // An address without an ending can be a playlist after all.
        val strange = e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED || e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED
        if (strange && !asHls && !ready) { asHls = true; prepare(); return }
        if (!p.live && ready) startAt = x.currentPosition
        if (p.live && !ready && address + 1 < p.addresses.size) { address++; asHls = false; prepare(); return }
        again(reason(e))
    }

    /** A film gets two more tries, a channel three: servers take a moment to notice that the last viewer has gone. */
    private fun again(why: String) {
        val p = item ?: return
        if (tries < if (p.live) 3 else 2) {
            tries++; waiting = true
            if (p.live && !ready) { address = (address + 1) % p.addresses.size; asHls = false }
            retry = Runnable { if (item == p) prepare() }.also { main.postDelayed(it, if (tries == 1) 700L else 1_500L * tries) }
            return
        }
        waiting = false
        problem = (if (p.live) "This channel isn't playing right now." else "This video couldn't be played.") + "\n\n" + why
    }
    /** Hands what plays to a TV. The phone lets go of it first: many accounts allow one viewer at a time. */
    fun toTV(tv: UpnpCast.Renderer) {
        val p = item ?: return; val x = player ?: return
        val at = x.currentPosition; val long = if (x.duration == C.TIME_UNSET) 0L else x.duration
        report()
        retry?.let(main::removeCallbacks); retry = null
        ready = false; handing = true; waiting = true; x.stop()
        Cast.play(tv, p, if (p.live) 0.0 else at / 1000.0, long / 1000.0, queue) { ok ->
            handing = false
            if (item != p) return@play
            if (ok) { item = null; close() } else { startAt = if (p.live) 0 else at; address = 0; asHls = false; tries = 0; prepare() }
        }
    }
    /** A TV is being asked. */
    var handing by mutableStateOf(false); private set
    fun tryAgain() { problem = null; tries = 0; address = 0; asHls = false; prepare() }

    /** Codes only, never an address: it may hold a login. */
    private fun reason(e: PlaybackException): String {
        var c: Throwable? = e.cause
        while (c != null) {
            if (c is HttpDataSource.InvalidResponseCodeException) return when (c.responseCode) {
                401, 403 -> "The server didn't let us in (${c.responseCode}). Is the account already in use on another device?"
                404 -> "The server doesn't have it any more (404)."
                else -> "The server answered with error ${c.responseCode}."
            }
            c = c.cause
        }
        return when (e.errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED -> "The server couldn't be reached. Check your connection."
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "The server took too long to answer."
            in 4000..4999 -> "This phone can't show this kind of picture (${e.errorCodeName})."
            else -> "Reason: ${e.errorCodeName}"
        }
    }

    private fun finished() {
        report()
        val next = queue.firstOrNull()
        if (next == null) { close(); return }
        if (!allows(next)) { close(); onRefused?.invoke(next); return }
        queue = queue.drop(1)
        open(next, 0.0)
    }
    fun next() { if (queue.isNotEmpty()) finished() }

    /** The channel before or after this one, in the list it was chosen from. */
    fun zap(step: Int) {
        val i = channels.indexOfFirst { it.id == item?.entry?.id }
        if (i < 0 || channels.size < 2) return
        val e = channels[Math.floorMod(i + step, channels.size)]
        AppModel.tuned(e)?.let { open(it, 0.0) }
    }

    fun report() {
        val p = item ?: return; val x = player ?: return
        if (p.live || !ready || x.duration == C.TIME_UNSET || x.duration <= 0) return
        onStopped?.invoke(p, x.currentPosition / 1000.0, x.duration / 1000.0)
    }

    private fun close() { val c = onClose; stop(); c?.invoke() }
    fun stop() {
        report()
        retry?.let(main::removeCallbacks); retry = null
        session?.release(); session = null
        player?.removeListener(listener); player?.release(); player = null
        item = null; queue = emptyList(); channels = emptyList(); problem = null; playing = false; waiting = true; ready = false; handing = false
    }

    // MARK: sounds and subtitles

    class Track(val name: String, val group: Tracks.Group, val index: Int, val on: Boolean) { val format: Format get() = group.getTrackFormat(index) }
    /** The subtitle and the sound somebody chose, for the next episode as well. */
    private class Wanted(val name: String?, val language: String?)
    private var wanted: Map<Int, Wanted?>? = null

    fun list(type: Int): List<Track> {
        val out = ArrayList<Track>()
        for (g in player?.currentTracks?.groups ?: return out) if (g.type == type) for (i in 0 until g.length) if (g.isTrackSupported(i)) {
            val f = g.getTrackFormat(i)
            if (type == C.TRACK_TYPE_TEXT && f.selectionFlags and C.SELECTION_FLAG_FORCED != 0) continue
            out.add(Track(name(f, type, out.size + 1), g, i, g.isTrackSelected(i)))
        }
        return out
    }
    /** null: off. */
    fun pick(type: Int, t: Track?) {
        val x = player ?: return
        val b = x.trackSelectionParameters.buildUpon().clearOverridesOfType(type)
        if (t != null) b.setTrackTypeDisabled(type, false).setOverrideForType(TrackSelectionOverride(t.group.mediaTrackGroup, t.index))
        x.trackSelectionParameters = b.build()
        wanted = (wanted ?: emptyMap()) + (type to t?.let { Wanted(it.format.label, it.format.language) })
    }
    /** Another film with the same choice: overrides are for one file only. */
    private fun choose(t: Tracks) {
        val x = player ?: return
        for ((type, w) in wanted ?: return) {
            if (w == null || x.trackSelectionParameters.overrides.values.any { o -> o.type == type && t.groups.any { it.mediaTrackGroup == o.mediaTrackGroup } }) continue
            val all = list(type)
            val best = all.firstOrNull { it.format.label == w.name && it.format.language == w.language } ?: all.firstOrNull { w.language != null && it.format.language == w.language } ?: continue
            if (!best.on) x.trackSelectionParameters = x.trackSelectionParameters.buildUpon().clearOverridesOfType(type).setOverrideForType(TrackSelectionOverride(best.group.mediaTrackGroup, best.index)).build()
        }
    }
    private fun name(f: Format, type: Int, n: Int): String {
        val language = f.language?.takeIf { it != "und" }?.let { Locale.forLanguageTag(it).getDisplayName(Locale.ENGLISH) }?.takeIf { it.isNotEmpty() }
        val label = f.label?.trim()?.ifEmpty { null }
        var s = if (label != null && language != null && !label.contains(language, true)) "$language: $label" else label ?: language ?: "${if (type == C.TRACK_TYPE_TEXT) "Subtitles" else "Sound"} $n"
        if (type == C.TRACK_TYPE_AUDIO) when { f.channelCount >= 8 -> s += ", 7.1"; f.channelCount >= 6 -> s += ", 5.1" }
        else if (label == null && f.roleFlags and C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND != 0) s += " (SDH)"
        return s
    }
}
