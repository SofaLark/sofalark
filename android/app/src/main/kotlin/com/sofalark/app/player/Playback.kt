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
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.mediacodec.MediaCodecDecoderException
import androidx.media3.exoplayer.mediacodec.MediaCodecRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.session.MediaSession
import com.sofalark.app.AppModel
import com.sofalark.app.Net
import com.sofalark.app.app
import com.sofalark.app.cast.Cast
import com.sofalark.app.cast.UpnpCast
import com.sofalark.core.Entry
import com.sofalark.core.Episode
import com.sofalark.core.Kind
import com.sofalark.picture.PictureRenderer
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
    /** It plays, from this address: the server there is the one that works. */
    var onWorks: ((Playable, String) -> Unit)? = null

    var player by mutableStateOf<ExoPlayer?>(null); private set
    @Volatile private var refused: String? = null
    var item by mutableStateOf<Playable?>(null); private set
    var queue by mutableStateOf<List<Playable>>(emptyList()); private set
    var channels by mutableStateOf<List<Entry>>(emptyList()); private set
    /** What went wrong, for the viewer. */
    var problem by mutableStateOf<String?>(null); private set
    var playing by mutableStateOf(false); private set
    var waiting by mutableStateOf(true); private set
    /** What the viewer is waiting for, when it takes longer than usual. */
    var note by mutableStateOf<String?>(null); private set
    /** Goes up when the choice of sounds and subtitles changed. */
    var tracks by mutableIntStateOf(0); private set
    /** The player screen should go. */
    var onClose: (() -> Unit)? = null

    private var session: MediaSession? = null
    private val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setConnectTimeoutMs(15_000).setReadTimeoutMs(20_000).setTransferListener(object : TransferListener {
        override fun onTransferInitializing(s: DataSource, d: DataSpec, net: Boolean) {}
        override fun onTransferStart(s: DataSource, d: DataSpec, net: Boolean) {}
        override fun onBytesTransferred(s: DataSource, d: DataSpec, net: Boolean, n: Int) { arrived.addAndGet(n.toLong()) }
        override fun onTransferEnd(s: DataSource, d: DataSpec, net: Boolean) {}
    })
    private val shortWay = ShortWay(http) { item?.live == false && !asHls }
    /** Bytes that came in, ever. */
    internal val arrived = java.util.concurrent.atomic.AtomicLong()
    /** A server that says no is not asked again at once: that is for [again], which waits a little longer each time. */
    private val patience = object : DefaultLoadErrorHandlingPolicy() {
        override fun getRetryDelayMsFor(i: LoadErrorHandlingPolicy.LoadErrorInfo) =
            if (refusal(i.exception) != null || !ready && item?.live == true && i.errorCount >= 2) C.TIME_UNSET // a channel that never started: the player would try six times by itself, in silence
            else super.getRetryDelayMsFor(i)
    }
    /** The number a server refused with. Some say 407, which is meant for proxies: Android then gives no answer at all, only this complaint. */
    private fun refusal(e: Throwable?): Int? {
        var c = e
        while (c != null) {
            if (c is HttpDataSource.InvalidResponseCodeException) return c.responseCode
            if (c is java.net.ProtocolException && c.message?.contains("407") == true) return 407
            c = c.cause
        }
        return null
    }
    private val main = Handler(Looper.getMainLooper())
    private var address = 0
    @Volatile private var asHls = false
    /** Not to look for an .mkv's index: some say they have one and don't, and some servers answer with the wrong bytes. */
    private var noIndex = false
    private var tries = 0
    private var startAt = 0L
    @Volatile var ready = false; private set // also read where the player loads
    private var retry: Runnable? = null

    fun play(p: Playable, seconds: Double, queue: List<Playable>, channels: List<Entry>) {
        if (Dual.take(p, seconds)) return // it was chosen for a half of the screen
        report()
        Cast.tv?.let { Cast.play(it, p, seconds, p.episode?.seconds ?: 0.0, queue); return } // the TV goes on with what is chosen next
        this.queue = queue; this.channels = channels
        wanted = null; corner = false; fromCorner = false
        way = Way.FIRST // the next episodes keep the decoders that worked
        open(p, seconds)
        app.startActivity(Intent(app, PlayerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** The episodes after this one, for when it started before they were known. */
    fun follow(e: Entry, ep: Episode, then: List<Playable>) {
        fun same(p: Playable?) = p?.entry?.id == e.id && p.episode?.id == ep.id
        if (Cast.tv != null) { if (same(Cast.item)) Cast.follow(then) } else if (same(item) && queue.isEmpty()) queue = then
    }

    // MARK: the guide's corner on a TV

    /** Plays in the corner of the TV's guide, without the player's screen. */
    var corner by mutableStateOf(false); private set
    /** The channel that was on when the player's screen went: the guide goes there. */
    var cameFrom: String? = null
    fun corner(p: Playable, channels: List<Entry>) {
        if (Dual.take(p, 0.0)) return
        report(); queue = emptyList(); this.channels = channels; wanted = null; way = Way.FIRST; corner = true
        open(p, 0.0)
    }
    /** The same on the whole screen: it just goes on. */
    fun fill() { if (item == null) return; corner = false; fromCorner = true; app.startActivity(Intent(app, PlayerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    private var fromCorner = false
    /** Back to the guide: the channel goes on in the corner, if that is where it came from. */
    fun shrink(): Boolean { if (!fromCorner || item?.live != true || problem != null) return false; cameFrom = item?.entry?.id; fromCorner = false; corner = true; return true }
    fun endCorner() { if (corner) stop() }

    /**
     * Some phones' chips give up on films that are fine, or can't do 10-bit colour at all. Then the same film is tried from the
     * same place with other decoders: first the app's own, which run on the processor, then Android's, then the chip again but
     * without Dolby Vision (most such films hold a normal picture as well).
     */
    internal enum class Way(val decoders: MediaCodecSelector) {
        FIRST(MediaCodecSelector.DEFAULT),
        OWN(MediaCodecSelector.DEFAULT),
        ANDROID({ type, secure, tunnel -> MediaCodecUtil.getDecoderInfos(type, secure, tunnel).sortedBy { it.hardwareAccelerated } }),
        PLAIN({ type, secure, tunnel -> if (type == MimeTypes.VIDEO_DOLBY_VISION) emptyList() else MediaCodecUtil.getDecoderInfos(type, secure, tunnel) })
    }
    /** The phone's decoders and ours. Ours come second: they are for what the phone says it can't do. In [Way.OWN] they come first. */
    private class Renderers(private val own: Boolean) : DefaultRenderersFactory(app) {
        override fun buildVideoRenderers(c: Context, mode: Int, s: MediaCodecSelector, fallback: Boolean, h: Handler, l: VideoRendererEventListener, joining: Long, out: ArrayList<Renderer>) {
            val at = out.size
            super.buildVideoRenderers(c, mode, s, fallback, h, l, joining, out)
            out.add(if (own) at else out.size, PictureRenderer(joining, h, l))
        }
    }
    /** Our decoder has drawn on this player's surface. Android then won't let the chip use it any more: the next film gets a new one. */
    private var drawn = false
    private val watch = object : AnalyticsListener {
        override fun onVideoDecoderInitialized(t: AnalyticsListener.EventTime, name: String, at: Long, took: Long) { if (name.startsWith("ffmpeg")) drawn = true }
    }
    private var way = Way.FIRST
    private var made = Way.FIRST
    private var madeBuffer = Buffer.NORMAL
    private var extractors = DefaultExtractorsFactory()
    /** What the tracks said they are: the player forgets it when a decoder fails. */
    private var picture: Format? = null
    private var sound: Format? = null

    /** The app's own decoders only for what the phone can't do; the second time they go first. */
    internal fun decoders(way: Way) = Renderers(way == Way.OWN).setExtensionRendererMode(if (way == Way.OWN || way == Way.ANDROID) DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER else DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        .setEnableDecoderFallback(true).setMediaCodecSelector(way.decoders)

    private fun make(live: Boolean): ExoPlayer {
        val sound = decoders(way)
        extractors = DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true)
        made = way
        madeBuffer = Buffer.chosen
        val x = ExoPlayer.Builder(app, sound, DefaultMediaSourceFactory(shortWay, Readers(extractors)).setLoadErrorHandlingPolicy(patience)).setLoadControl(madeBuffer.control(live))
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true).setWakeMode(C.WAKE_MODE_NETWORK).setSeekBackIncrementMs(10_000).setSeekForwardIncrementMs(10_000).build()
        // Subtitles that a file only marks as "default" stay off until somebody chooses them; "forced" ones (signs, foreign lines) show.
        x.trackSelectionParameters = x.trackSelectionParameters.buildUpon().setIgnoredTextSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
        x.addListener(listener); x.addAnalyticsListener(watch); drawn = false
        return x
    }

    private fun open(p: Playable, seconds: Double) {
        retry?.let(main::removeCallbacks); retry = null
        if (player == null || item?.live != p.live || made != way || madeBuffer != Buffer.chosen || drawn) build(p.live) // live and films buffer differently
        player?.let { x -> x.trackSelectionParameters = x.trackSelectionParameters.buildUpon().run { Sound.chosen.language?.let { setPreferredAudioLanguages(it) } ?: setPreferredAudioLanguages() }.build() }
        item = p; picture = null; sound = null; silent = false; problem = null; refused = null; address = 0; asHls = false; noIndex = false; tries = 0; ready = false
        startAt = (seconds * 1000).toLong()
        prepare()
    }

    private fun build(live: Boolean) {
        session?.release(); session = null
        val speed = player?.playbackParameters
        player?.removeListener(listener); player?.release()
        player = make(live).also { x -> speed?.let { x.playbackParameters = it }; session = MediaSession.Builder(app, x).setId("sofalark").build() }
    }

    private fun prepare() {
        val p = item ?: return; val x = player ?: return
        // Some services let in only players they know. The second time round a channel is asked for the way VLC does.
        http.setUserAgent(p.entry.agent ?: if (p.live && tries > 0) "VLC/3.0.20 LibVLC/3.0.20" else Net.agent)
        val m = MediaItem.Builder().setUri(p.addresses[address])
            .setMediaMetadata(MediaMetadata.Builder().setTitle(p.title).setArtist(p.subtitle.ifEmpty { null }).setArtworkUri((p.episode?.art ?: p.entry.art)?.let(android.net.Uri::parse)).build())
        extractors.setMatroskaExtractorFlags(if (noIndex || tries >= 2) MatroskaExtractor.FLAG_DISABLE_SEEK_FOR_CUES else 0)
        if (asHls) m.setMimeType(MimeTypes.APPLICATION_M3U8)
        waiting = true; slow(p); Ahead.reset(); if (tries > 0) shortWay.forget()
        if (startAt > 0) x.setMediaItem(m.build(), startAt) else x.setMediaItem(m.build())
        x.prepare(); x.play()
        patient(true)
    }

    /** Nobody should look at a turning ring without knowing why. */
    private fun slow(p: Playable) { hurry?.let(main::removeCallbacks); if (tries == 0 && address == 0 && !asHls) note = null
        hurry = Runnable { if (item == p && waiting && problem == null && !ready) note = if (note == null) "Waiting for the server…" else note }.also { main.postDelayed(it, 6_000) } }
    private var hurry: Runnable? = null

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(on: Boolean) { playing = on; if (!on) report() }
        override fun onPlaybackStateChanged(state: Int) {
            waiting = state == Player.STATE_BUFFERING || state == Player.STATE_IDLE && problem == null
            if (state == Player.STATE_READY) {
                ready = true; problem = null; note = null; refused = null
                val p = item; if (p != null) { onWorks?.invoke(p, p.addresses[address]); main.postDelayed({ if (playing && item == p) tries = 0 }, if (p.live) 20_000 else 60_000) }
            }
            patient(state == Player.STATE_BUFFERING, player?.totalBufferedDuration ?: 0)
            if (state == Player.STATE_ENDED) if (item?.live == true) again("The channel stopped sending.") else finished()
        }
        override fun onPlayWhenReadyChanged(on: Boolean, why: Int) { if (on && player?.playbackState == Player.STATE_BUFFERING) patient(true) }
        override fun onTracksChanged(t: Tracks) { tracks++; look(t); choose(t) }
        override fun onPositionDiscontinuity(a: Player.PositionInfo, b: Player.PositionInfo, why: Int) { if (why == Player.DISCONTINUITY_REASON_SEEK) Ahead.reset() }
        override fun onPlayerError(e: PlaybackException) = failed(e)
    }

    private var stalled: Runnable? = null
    /**
     * How long nothing may come. Starts anew with every try: the player says nothing when it goes from waiting for one address to
     * waiting for the next.
     */
    private fun patient(waiting: Boolean, had: Long = 0, more: Int = 2) {
        stalled?.let(main::removeCallbacks); stalled = null
        val p = item ?: return
        /** It is coming, only slowly, or a big buffer takes its time to fill: leave it alone. */
        val bytes = arrived.get()
        fun coming(): Boolean {
            val now = player?.totalBufferedDuration ?: 0
            if (now > had + 300) patient(true, now) else if (!ready && more > 0 && arrived.get() > bytes + 100_000) patient(true, now, more - 1) else return false
            return true
        }
        // A channel that sends nothing for a while without breaking off: a fresh connection often helps.
        if (waiting && p.live) stalled = Runnable { val x = player
            if (x != null && item == p && x.playbackState == Player.STATE_BUFFERING && x.playWhenReady && !coming()) {
                // Another way to the same channel first, as when it is refused.
                if (!ready && address + 1 < p.addresses.size) { address++; asHls = false; prepare() }
                else if (!ready) { tries = 9; again("The server doesn't send anything for this channel. Try another one, or try again in a while.") } // every way was tried
                else again("The channel stopped sending.")
            }
        }.also { main.postDelayed(it, if (!ready && p.addresses.getOrNull(address)?.contains(".m3u8") == true) 12_000 else 18_000) }
        // A film that stands still: only when there is another server to go on from.
        if (waiting && !p.live && elsewhere() != null) stalled = Runnable { val x = player
            if (x != null && item == p && x.playbackState == Player.STATE_BUFFERING && x.playWhenReady && !coming()) { if (ready) startAt = x.currentPosition; again("The server stopped sending.") }
        }.also { main.postDelayed(it, if (ready) 15_000 else 25_000) }
    }
    private var silent = false
    /** Remembers what is in the film, and says so when it has sound that can't be played here. */
    private fun look(t: Tracks) {
        for (g in t.groups) if (g.length > 0) { if (g.type == C.TRACK_TYPE_VIDEO) picture = g.getTrackFormat(0); if (g.type == C.TRACK_TYPE_AUDIO && (sound == null || g.isSelected)) sound = g.getTrackFormat(0) }
        val sounds = t.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        if (!silent && sounds.isNotEmpty() && sounds.none { it.isSupported }) { silent = true; android.widget.Toast.makeText(app, "This ${com.sofalark.app.tv.device} can't play this kind of sound (${sound?.let(::kind)}).", android.widget.Toast.LENGTH_LONG).show() }
    }
    /** "HEVC 3840x2160 10-bit HDR", "E-AC-3 5.1": for the viewer to pass on. */
    private fun kind(f: Format): String {
        val name = when (f.sampleMimeType) {
            MimeTypes.VIDEO_H264 -> "H.264"; MimeTypes.VIDEO_H265 -> "HEVC"; MimeTypes.VIDEO_DOLBY_VISION -> "Dolby Vision"; MimeTypes.VIDEO_AV1 -> "AV1"
            MimeTypes.AUDIO_AC3 -> "AC-3"; MimeTypes.AUDIO_E_AC3 -> "E-AC-3"; MimeTypes.AUDIO_E_AC3_JOC -> "E-AC-3 Atmos"; MimeTypes.AUDIO_TRUEHD -> "TrueHD"; MimeTypes.AUDIO_DTS -> "DTS"; MimeTypes.AUDIO_DTS_HD -> "DTS-HD"
            else -> f.sampleMimeType?.substringAfter('/') ?: "unknown"
        }
        val out = mutableListOf(name)
        if (f.width > 0) out += "${f.width}x${f.height}"
        f.codecs?.let { if (f.width > 0) out += it }
        f.colorInfo?.let { if (it.colorTransfer == C.COLOR_TRANSFER_ST2084 || it.colorTransfer == C.COLOR_TRANSFER_HLG) out += "HDR" }
        if (f.channelCount > 0) out += "${f.channelCount} channels"
        return out.joinToString(" ")
    }

    private fun failed(e: PlaybackException) {
        val p = item ?: return; val x = player ?: return
        if (e.errorCode in DECODERS) {
            val next = when (way) { Way.FIRST -> Way.OWN; Way.OWN -> Way.ANDROID; Way.ANDROID -> if (picture?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION) Way.PLAIN else null; Way.PLAIN -> null }
            if (next != null) {
                if (!p.live && x.currentPosition > 0) startAt = x.currentPosition
                way = next; ready = false; waiting = true
                // Not from inside the player's own message: it is thrown away.
                retry = Runnable { if (item == p) { build(p.live); prepare() } }.also { main.post(it) }
                return
            }
            waiting = false; problem = "This video couldn't be played.\n\n" + reason(e)
            return // the same again would end the same
        }
        if (e.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) { x.seekToDefaultPosition(); x.prepare(); return }
        // An address without an ending can be a playlist after all.
        val strange = e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED || e.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED
        if (strange && !ready && !asHls) { if (!p.live && !noIndex) noIndex = true else asHls = true; prepare(); return }
        if (asHls && !ready) asHls = false // it wasn't one
        if (!p.live && ready) startAt = x.currentPosition
        if (refusal(e) != null) refused = reason(e)
        if (p.live && !ready && address + 1 < p.addresses.size) { address++; asHls = false; prepare(); return }
        // Out of order on their side: asking a third and fourth time only makes the viewer wait.
        if (p.live && !ready && refusal(e) == 407 && tries >= 1) tries = 9
        again(reason(e))
    }

    /** A film gets two more tries, a channel three: servers take a moment to notice that the last viewer has gone. */
    private fun again(why: String) {
        val p = item ?: return
        val other = elsewhere()
        if (tries < (if (p.live && ready) 3 else if (p.live) 1 else 2) + if (other != null) 1 else 0) {
            tries++; waiting = true; if (p.live && !ready) note = "Trying again…"
            if (other != null) { address = other; asHls = false }
            else if (p.live && !ready) { address = (address + 1) % p.addresses.size; asHls = false }
            retry = Runnable { if (item == p) prepare() }.also { main.postDelayed(it, if (tries == 1) 700L else 1_500L * tries) }
            return
        }
        waiting = false; note = null
        problem = (if (p.live) "This channel isn't playing right now." else "This video couldn't be played.") + "\n\n" + (refused?.takeIf { p.live } ?: why)
        player?.stop() // lets go of the connection: many accounts allow only one or two
    }
    /** The same at the source's other server, when it has one. */
    private fun elsewhere(): Int? { val a = item?.addresses ?: return null; val now = com.sofalark.core.Login.root(a[address]); return a.indexOfFirst { com.sofalark.core.Login.root(it) != now }.takeIf { it >= 0 } }
    /** Hands what plays to a TV. The phone lets go of it first: many accounts allow one viewer at a time. */
    fun toTV(tv: UpnpCast.Renderer) {
        val p = item ?: return; val x = player ?: return
        val at = x.currentPosition; val long = if (x.duration == C.TIME_UNSET) 0L else x.duration
        report()
        val works = if (ready) p.addresses[address] else null
        retry?.let(main::removeCallbacks); retry = null
        ready = false; handing = true; waiting = true; x.stop()
        Cast.play(tv, p, if (p.live) 0.0 else at / 1000.0, long / 1000.0, queue, works) { ok ->
            handing = false
            if (item != p) return@play
            if (ok) { item = null; close() } else { startAt = if (p.live) 0 else at; address = 0; asHls = false; noIndex = false; tries = 0; prepare() }
        }
    }
    /** A TV is being asked. */
    var handing by mutableStateOf(false); private set
    fun tryAgain() { problem = null; refused = null; note = null; tries = 0; address = 0; asHls = false; way = Way.FIRST; item?.let { if (made != way || drawn) build(it.live) }; prepare() }
    internal val DECODERS = setOf(PlaybackException.ERROR_CODE_DECODING_FAILED, PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED,
        PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES, PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED)

    /** Codes only, never an address: it may hold a login. */
    internal fun reason(e: PlaybackException): String {
        refusal(e)?.let { n -> return when (n) {
            401, 403 -> "The server didn't let us in ($n). Is the account already in use on another device?"
            404 -> "The server doesn't have it any more (404)."
            407 -> "The service refused this channel (407). Often it is out of order there, or too many devices use the account. Try another channel, or ask your service."
            else -> "The server answered with error $n."
        } }
        return when (e.errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED -> "The server couldn't be reached. Check your connection."
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "The server took too long to answer."
            in 4000..4999 -> {
                val part = (e as? ExoPlaybackException)?.rendererFormat
                (if (part?.sampleMimeType?.startsWith("audio") == true) "This ${com.sofalark.app.tv.device} couldn't decode the sound." else "This ${com.sofalark.app.tv.device} couldn't decode the picture.") +
                    "\n" + listOfNotNull(picture?.let(::kind), sound?.let(::kind)).joinToString("\n") + "\n" + listOfNotNull(decoder(e), "try ${way.ordinal + 1}", android.os.Build.MODEL, "Android ${android.os.Build.VERSION.RELEASE}").joinToString(", ")
            }
            else -> "Reason: ${e.errorCodeName}"
        }
    }

    /** "c2.exynos.hevc.decoder 0x80001000": which part of the phone gave up. */
    private fun decoder(e: Throwable): String? {
        var c: Throwable? = e
        while (c != null) {
            when (c) {
                is MediaCodecDecoderException -> return listOfNotNull(c.codecInfo?.name, c.diagnosticInfo?.takeLast(24)).joinToString(" ").ifEmpty { null }
                is MediaCodecRenderer.DecoderInitializationException -> return "no start: ${c.codecInfo?.name ?: "no decoder"}"
                is androidx.media3.decoder.DecoderException -> return "own decoder"
            }
            c = c.cause
        }
        return null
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

    /** The channel that was on before this one. */
    fun last() { item?.entry?.let(AppModel::before)?.let(AppModel::tuned)?.let { open(it, 0.0) } }

    fun report() {
        val p = item ?: return; val x = player ?: return
        if (p.live || !ready || x.duration == C.TIME_UNSET || x.duration <= 0) return
        onStopped?.invoke(p, x.currentPosition / 1000.0, x.duration / 1000.0)
    }

    private fun close() { val c = onClose; stop(); c?.invoke() }
    fun stop() {
        report()
        retry?.let(main::removeCallbacks); retry = null
        session?.release(); session = null; Ahead.reset()
        player?.removeListener(listener); player?.release(); player = null
        stalled?.let(main::removeCallbacks); stalled = null
        if (item?.live == true && !corner) cameFrom = item?.entry?.id
        corner = false; fromCorner = false; item = null; queue = emptyList(); channels = emptyList(); problem = null; playing = false; waiting = true; ready = false; handing = false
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
