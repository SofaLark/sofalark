package com.sofalark.app.player

import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.util.Rational
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.sofalark.app.*
import com.sofalark.app.R
import com.sofalark.app.cast.Cast
import com.sofalark.app.cast.PickTV
import com.sofalark.app.tv.TvPlayerScreen
import com.sofalark.app.tv.device
import com.sofalark.app.tv.onTV
import kotlinx.coroutines.delay

/** The full-screen player, and the small window (Pro) while other apps are used. */
class PlayerActivity : ComponentActivity() {
    private var small by mutableStateOf(false)
    private val canShrink get() = !onTV && Pro.owned && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (Playback.item == null) { finish(); return } // Android brought the screen back without what played on it
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        hideBars()
        setContent { SofalarkTheme { if (onTV) TvPlayerScreen(::leave) else PlayerScreen(small, ::leave) } }
    }
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent) }
    override fun onStart() { super.onStart(); Playback.onClose = { finish() }; if (Playback.item == null) finish()
        // Back from the TV's own home screen: a channel goes on.
        if (onTV && Playback.item?.live == true) Playback.player?.run { if (!playWhenReady) { seekToDefaultPosition(); play() } }
    }
    override fun onResume() { super.onResume(); shrinkRules() }
    override fun onWindowFocusChanged(on: Boolean) { super.onWindowFocusChanged(on); if (on) hideBars() }
    private fun hideBars() = WindowCompat.getInsetsController(window, window.decorView).run {
        systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE; hide(WindowInsetsCompat.Type.systemBars())
    }

    private fun shape(): PictureInPictureParams.Builder {
        val v = Playback.player?.videoSize
        val r = if (v != null && v.width > 0 && v.height > 0) Rational((v.width * v.pixelWidthHeightRatio).toInt(), v.height) else Rational(16, 9)
        return PictureInPictureParams.Builder().setAspectRatio(if (r.toFloat() in 0.42f..2.38f) r else Rational(16, 9))
    }
    private fun shrinkRules() { if (Build.VERSION.SDK_INT >= 31 && canShrink) setPictureInPictureParams(shape().setAutoEnterEnabled(true).build()) }
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < 31 && canShrink && Playback.playing) try { enterPictureInPictureMode(shape().build()) } catch (e: IllegalStateException) { }
    }
    override fun onPictureInPictureModeChanged(on: Boolean, c: android.content.res.Configuration) { super.onPictureInPictureModeChanged(on, c); small = on }

    override fun onStop() {
        super.onStop()
        Playback.report()
        // The small window was closed, or somebody went to another app without it: nothing goes on playing unseen.
        if (small) { Playback.stop(); finish() } else if (!isFinishing && !Playback.handing) Playback.player?.pause()
    }
    private fun leave() { finish() }
    override fun finish() { if (Playback.onClose != null) Playback.onClose = null; if (!Playback.shrink()) Playback.stop(); super.finish() }
}

private enum class Sheet { NONE, TRACKS, TV }

@OptIn(UnstableApi::class)
@Composable private fun PlayerScreen(small: Boolean, leave: () -> Unit) {
    val p = Playback; val x = p.player; val item = p.item
    var shown by remember { mutableStateOf(true) }; var touched by remember { mutableIntStateOf(0) }
    var sheet by remember { mutableStateOf(Sheet.NONE) }; var fill by remember { mutableStateOf(false) }
    var at by remember { mutableLongStateOf(0) }; var length by remember { mutableLongStateOf(0) }; var loaded by remember { mutableLongStateOf(0) }
    var drag by remember { mutableStateOf<Float?>(null) }; var hint by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(x, item) { var n = 0; while (true) {
        if (x != null) { at = x.currentPosition; length = if (x.duration == C.TIME_UNSET) 0 else x.duration; loaded = x.bufferedPosition }
        if (++n % 60 == 0) p.report() // half a minute at most is lost when the phone switches the app off
        delay(500)
    } }
    LaunchedEffect(shown, touched, p.playing, sheet, drag) { if (shown && p.playing && sheet == Sheet.NONE && drag == null) { delay(4000); shown = false } }
    LaunchedEffect(hint, at / 10_000) { if (hint != null) { delay(if (hint?.startsWith("This") == true) 2500 else 700); hint = null } }
    /** Whether the player can move in what it plays. A server that can't send a file from the middle makes that impossible. */
    fun fixed() = (x != null && item?.live == false && p.ready && !x.isCurrentMediaItemSeekable).also { if (it) hint = "This server doesn't allow skipping" }
    fun jump(ms: Long) { if (fixed()) { touched++; return }; x?.let { it.seekTo((it.currentPosition + ms).coerceIn(0, if (length > 0) length else Long.MAX_VALUE)); at = it.currentPosition; touched++ } }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        // A new player gets a new surface: one that the app's own decoder has drawn on is no use to the phone's.
        key(x) {
            AndroidView({ c -> (android.view.LayoutInflater.from(c).inflate(R.layout.player, null) as PlayerView).apply { useController = false; keepScreenOn = true; subtitleView?.setApplyEmbeddedFontSizes(false) } }, Modifier.fillMaxSize(),
                update = { v -> if (v.player !== x) v.player = x; v.resizeMode = if (fill && !small) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT }, onRelease = { it.player = null })
        }
        if (small) return@Box
        Box(Modifier.fillMaxSize().pointerInput(item?.live) {
            detectTapGestures(onDoubleTap = { o -> if (item?.live == false) { if (o.x < size.width / 2) { hint = "10 seconds back"; jump(-10_000) } else { hint = "10 seconds ahead"; jump(10_000) } } }) { shown = !shown; touched++ }
        })
        if (p.waiting && p.problem == null && Ahead.words == null) CircularProgressIndicator(Modifier.align(Alignment.Center).size(if (shown) 86.dp else 52.dp), color = Lark, strokeWidth = 4.dp)
        if (p.waiting && p.problem == null && Ahead.words != null) AheadCard(Modifier.align(Alignment.Center)) { Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) { TextButton(leave) { Text("Close", color = Color.White) }; TextButton({ Ahead.playNow() }) { Text("Play now", color = Lark, fontWeight = FontWeight.SemiBold) } } }
        else if (p.waiting && p.problem == null) p.note?.let { Text(it, Modifier.align(Alignment.Center).padding(top = 150.dp), color = Color.White.copy(alpha = .85f)) }
        hint?.let { Text(it, Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = .6f), CircleShape).padding(18.dp, 10.dp), fontWeight = FontWeight.SemiBold) }
        AnimatedVisibility(shown && p.problem == null && !(p.waiting && Ahead.words != null), Modifier.fillMaxSize(), enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize()) {
                Box(Modifier.fillMaxWidth().height(120.dp).background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = .75f), Color.Transparent))))
                Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(150.dp).background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = .85f)))))
                Row(Modifier.align(Alignment.Center), Arrangement.spacedBy(30.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                    val live = item?.live == true; val zap = live && p.channels.size > 1
                    if (zap) Key(Icons.Rounded.SkipPrevious, "Previous channel", 34) { p.zap(-1); touched++ } else if (!live) Key(Icons.Rounded.Replay10, "10 seconds back", 38) { jump(-10_000) }
                    val run = x?.playWhenReady == true && (p.playing || p.waiting)
                    Box(Modifier.size(72.dp).clip(CircleShape).background(Lark).clickable(onClickLabel = if (run) "Pause" else "Play") {
                        x?.let { if (run) it.pause() else { if (live) it.seekToDefaultPosition(); it.play() } }; touched++
                    }, contentAlignment = Alignment.Center) { Icon(if (run) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, if (run) "Pause" else "Play", Modifier.size(42.dp), tint = Night) }
                    if (zap) Key(Icons.Rounded.SkipNext, "Next channel", 34) { p.zap(1); touched++ } else if (!live) Key(Icons.Rounded.Forward10, "10 seconds ahead", 38) { jump(10_000) }
                }
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.displayCutout).padding(horizontal = 14.dp, vertical = 8.dp), verticalArrangement = Arrangement.SpaceBetween) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Key(Icons.Rounded.Close, "Close", onClick = leave)
                        Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                            Text(item?.title ?: "", fontSize = 18.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            val line = if (item?.live == true) AppModel.guide.now(item.entry, minute())?.title else item?.subtitle?.ifEmpty { null }
                            if (line != null) Small(line, lines = 1)
                        }
                        if (item?.live == true && AppModel.before(item.entry) != null) Key(Icons.Rounded.History, "Last channel") { p.last(); touched++ }
                        Key(if (fill) Icons.Rounded.FitScreen else Icons.Rounded.ZoomOutMap, if (fill) "Show the whole picture" else "Fill the screen") { fill = !fill; touched++ }
                        Key(Icons.Rounded.Cast, "Play on a TV") { sheet = Sheet.TV }
                        Key(Icons.Rounded.Subtitles, "Subtitles and sound") { sheet = Sheet.TRACKS }
                    }
                    if (item?.live == true) Row(Modifier.padding(start = 8.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(9.dp).background(Beak, CircleShape)); Text("Live", Modifier.padding(start = 8.dp), fontWeight = FontWeight.SemiBold)
                    } else Column {
                        if (p.queue.isNotEmpty()) TextButton({ p.next(); touched++ }, Modifier.align(Alignment.End)) { Icon(Icons.Rounded.SkipNext, null); Text("Next episode", Modifier.padding(start = 6.dp), fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            val here = drag?.let { (it * length).toLong() } ?: at
                            Text(timer(here / 1000.0), Modifier.widthIn(min = 56.dp), fontSize = 14.sp, textAlign = TextAlign.Center)
                            TimeBar(if (length > 0) here.toFloat() / length else 0f, if (length > 0) loaded.toFloat() / length else 0f, length > 0, Modifier.weight(1f).padding(horizontal = 6.dp), { drag = it }) { f -> if (!fixed()) { x?.seekTo((f * length).toLong()); at = (f * length).toLong() }; drag = null; touched++ }
                            Text(if (length > 0) "-" + timer(maxOf(0, length - here) / 1000.0) else "", Modifier.widthIn(min = 56.dp), fontSize = 14.sp, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        }
        p.problem?.let { why ->
            Column(Modifier.align(Alignment.Center).padding(24.dp).widthIn(max = 460.dp).background(Panel, RoundedCornerShape(18.dp)).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(item?.title ?: "", fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text(why, color = Quiet, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) { LarkButton("Close", strong = false, modifier = Modifier.weight(1f), onClick = leave); LarkButton("Try again", modifier = Modifier.weight(1f)) { p.tryAgain() } }
            }
        }
        if (sheet == Sheet.TV) {
            androidx.activity.compose.BackHandler { sheet = Sheet.NONE }
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .5f)).pointerInput(Unit) { detectTapGestures { sheet = Sheet.NONE } })
            Box(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(360.dp).background(Panel).pointerInput(Unit) { detectTapGestures { } }.windowInsetsPadding(WindowInsets.displayCutout)) { PickTV { sheet = Sheet.NONE; p.toTV(it) } }
        }
        val told = Cast.note
        if (told != null) Column(Modifier.align(Alignment.Center).padding(24.dp).widthIn(max = 420.dp).background(Panel, RoundedCornerShape(18.dp)).padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(told, textAlign = TextAlign.Center); if (!p.handing) TextButton(Cast::read) { Text("OK") }
        }
        if (sheet == Sheet.TRACKS) Tracks { sheet = Sheet.NONE; touched++ }
    }
}

@Composable private fun Key(icon: ImageVector, name: String, size: Int = 26, onClick: () -> Unit) = IconButton(onClick, Modifier.size(56.dp)) { Icon(icon, name, Modifier.size(size.dp), tint = Color.White) }

@Composable internal fun BoxScope.Tracks(close: () -> Unit) {
    val p = Playback; val n = p.tracks
    val texts = remember(n) { p.list(C.TRACK_TYPE_TEXT) }; val sounds = remember(n) { p.list(C.TRACK_TYPE_AUDIO) }
    androidx.activity.compose.BackHandler(onBack = close)
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .5f)).pointerInput(Unit) { detectTapGestures { close() } })
    Row(Modifier.align(Alignment.CenterEnd).fillMaxHeight().widthIn(max = 560.dp).fillMaxWidth(.75f).background(Panel).pointerInput(Unit) { detectTapGestures { } }.windowInsetsPadding(WindowInsets.displayCutout).padding(12.dp)) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            Head("Subtitles")
            Choice("Off", texts.none { it.on }) { p.pick(C.TRACK_TYPE_TEXT, null); close() }
            for (t in texts) Choice(t.name, t.on) { p.pick(C.TRACK_TYPE_TEXT, t); close() }
            if (texts.isEmpty()) Small("There are none in this ${if (p.item?.live == true) "channel" else "video"}.", modifier = Modifier.padding(12.dp, 4.dp))
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            Head("Sound")
            for (t in sounds) Choice(t.name, t.on) { p.pick(C.TRACK_TYPE_AUDIO, t); close() }
            if (sounds.isEmpty()) Small("No sound that this $device can play.", modifier = Modifier.padding(12.dp, 4.dp))
            if (p.item?.live == false) {
                Head("Speed")
                for (s in listOf(0.75f, 1f, 1.25f, 1.5f, 2f)) Choice(if (s == 1f) "Normal" else "$s ×", p.player?.playbackParameters?.speed == s) { p.player?.setPlaybackSpeed(s); close() }
            }
        }
    }
}
@Composable private fun Head(t: String) = Text(t, Modifier.padding(12.dp).semantics { heading() }, fontSize = 18.sp, fontWeight = FontWeight.Bold)
@Composable private fun Choice(name: String, on: Boolean, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(onClick = tap).heightIn(min = 48.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
    Icon(Icons.Rounded.Check, null, Modifier.size(20.dp), tint = if (on) Lark else Color.Transparent)
    Text(name, Modifier.padding(start = 10.dp), color = if (on) Lark else Color.White, fontSize = 16.sp)
}

/** Why a film doesn't run yet, and how long it will be. */
@Composable internal fun AheadCard(modifier: Modifier = Modifier, end: @Composable () -> Unit) {
    val w = Ahead.words ?: return
    Column(modifier.widthIn(max = 360.dp).padding(horizontal = 24.dp).background(Color.Black.copy(alpha = .8f), RoundedCornerShape(14.dp)).padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(w, fontSize = 13.sp, lineHeight = 17.sp, textAlign = TextAlign.Center, color = Color.White)
        Text("Loading ahead so it stops less often…", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
        LinearProgressIndicator({ Ahead.part }, Modifier.fillMaxWidth(), color = Lark, trackColor = Color.White.copy(alpha = .25f), drawStopIndicator = {})
        end()
    }
}
