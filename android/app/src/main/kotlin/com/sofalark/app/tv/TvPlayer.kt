package com.sofalark.app.tv

import android.view.KeyEvent
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.sofalark.app.*
import com.sofalark.app.R
import com.sofalark.app.player.Ahead
import com.sofalark.app.player.AheadCard
import com.sofalark.app.player.Playback
import com.sofalark.app.player.Tracks
import com.sofalark.core.Guide
import kotlinx.coroutines.delay

/**
 * The player for a remote. With nothing on the picture: left and right skip, up and down change the channel, OK shows the buttons.
 * With the buttons there the remote goes from one to the next.
 */
@OptIn(UnstableApi::class)
@Composable fun TvPlayerScreen(leave: () -> Unit) = WithRing {
    val p = Playback; val x = p.player; val item = p.item; val live = item?.live == true
    var buttons by remember { mutableStateOf(false) }; var bar by remember { mutableStateOf(true) }; var touched by remember { mutableIntStateOf(0) }; var tracks by remember { mutableStateOf(false) }; var fill by remember { mutableStateOf(false) }
    var at by remember { mutableLongStateOf(0) }; var length by remember { mutableLongStateOf(0) }; var loaded by remember { mutableLongStateOf(0) }; var hint by remember { mutableStateOf<String?>(null) }
    /** Where skipping will go once the key is let go of for a moment: a server is asked once, not for every ten seconds. */
    var goal by remember { mutableStateOf<Long?>(null) }
    val screen = remember { FocusRequester() }; val first = remember { FocusRequester() }
    LaunchedEffect(x, item) { var n = 0; while (true) {
        if (x != null) { at = x.currentPosition; length = if (x.duration == C.TIME_UNSET) 0 else x.duration; loaded = x.bufferedPosition }
        if (++n % 60 == 0) p.report()
        delay(500)
    } }
    LaunchedEffect(item) { bar = true; touched++ }
    LaunchedEffect(buttons, bar, touched, p.playing, tracks, goal) { if ((buttons || bar) && !tracks && goal == null && p.playing) { delay(if (buttons) 6000 else 4000); buttons = false; bar = false } }
    LaunchedEffect(hint) { if (hint != null) { delay(2500); hint = null } }
    LaunchedEffect(goal) { val g = goal; if (g != null) { delay(450); x?.seekTo(g); at = g; goal = null } }
    LaunchedEffect(buttons, tracks, p.problem) { if (!tracks && p.problem == null) repeat(20) { try { (if (buttons) first else screen).requestFocus(); return@LaunchedEffect } catch (e: IllegalStateException) { delay(30) } } }

    fun skip(ms: Long) {
        touched++; bar = true
        if (x == null || live) return
        if (p.ready && !x.isCurrentMediaItemSeekable) { hint = "This server doesn't allow skipping"; return }
        goal = ((goal ?: x.currentPosition) + ms).coerceIn(0, if (length > 0) maxOf(0, length - 2000) else Long.MAX_VALUE)
    }
    fun toggle() { touched++; bar = true; x?.let { if (it.playWhenReady && (p.playing || p.waiting)) it.pause() else { if (live) it.seekToDefaultPosition(); it.play() } } }
    fun zap(n: Int) { if (p.channels.size > 1) { p.zap(n); bar = true; touched++ } }
    BackHandler { if (tracks) tracks = false else if (buttons) { buttons = false; bar = false } else leave() }

    var backHeld by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { k ->
        val n = k.nativeKeyEvent; val down = n.action == KeyEvent.ACTION_DOWN; val c = n.keyCode; touched++
        when (c) { // these keys do the same whether the buttons are there or not
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> { if (down && n.repeatCount == 0) toggle(); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_PLAY -> { if (down) x?.play(); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> { if (down) x?.pause(); bar = true; return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { if (down) skip(if (n.repeatCount > 6) 60_000 else 30_000); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_REWIND -> { if (down) skip(if (n.repeatCount > 6) -60_000 else -30_000); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_NEXT -> { if (down) { if (live) zap(1) else p.next() }; return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_CHANNEL_UP -> { if (down) zap(-1); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_CHANNEL_DOWN -> { if (down) zap(1); return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MENU -> { if (down) tracks = !tracks; return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_BACK -> if (live && !buttons && !tracks) { // held: the channel before this one
                if (down && n.repeatCount == 0) backHeld = false
                if (down && n.repeatCount > 0 && !backHeld && (n.isLongPress || n.eventTime - n.downTime > 550)) { backHeld = true; p.last(); bar = true }
                if (backHeld) return@onPreviewKeyEvent true
            }
        }
        if (buttons || tracks || p.problem != null) return@onPreviewKeyEvent false
        val far = when { n.repeatCount > 25 -> 60_000L; n.repeatCount > 8 -> 30_000L; else -> 10_000L }
        when (c) {
            KeyEvent.KEYCODE_DPAD_LEFT -> { if (down) { if (live) { buttons = true; bar = true } else skip(-far) }; true }
            KeyEvent.KEYCODE_DPAD_RIGHT -> { if (down) { if (live) { buttons = true; bar = true } else skip(far) }; true }
            KeyEvent.KEYCODE_DPAD_UP -> { if (down) { if (live && p.channels.size > 1) zap(-1) else { buttons = true; bar = true } }; true }
            KeyEvent.KEYCODE_DPAD_DOWN -> { if (down) { if (live && p.channels.size > 1) zap(1) else { buttons = true; bar = true } }; true }
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> { if (!down && Ahead.words != null) Ahead.playNow() else if (!down) { if (!live) toggle(); buttons = true; bar = true }; true }
            else -> false
        }
    }) {
        key(x) { AndroidView({ c -> (android.view.LayoutInflater.from(c).inflate(R.layout.player, null) as PlayerView).apply { useController = false; keepScreenOn = true; isFocusable = false; descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS; subtitleView?.setApplyEmbeddedFontSizes(false) } }, Modifier.fillMaxSize(),
            update = { v -> if (v.player !== x) v.player = x; v.resizeMode = if (fill) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT }, onRelease = { it.player = null }) }
        // Has the focus while there are no buttons. As small as a dot, so that no ring shows around the picture.
        Box(Modifier.fillMaxSize().focusRequester(screen).focusable())
        if (p.waiting && p.problem == null) Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CircularProgressIndicator(Modifier.size(56.dp), color = Lark, strokeWidth = 4.dp); if (Ahead.words != null) AheadCard { Text("OK: play now", color = Lark, fontWeight = FontWeight.SemiBold) } else p.note?.let { Text(it, color = Color.White.copy(alpha = .9f)) }
        }
        hint?.let { Text(it, Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = .6f), CircleShape).padding(18.dp, 10.dp), fontWeight = FontWeight.SemiBold) }
        AnimatedVisibility((bar || buttons) && p.problem == null, Modifier.align(Alignment.BottomCenter), enter = fadeIn(), exit = fadeOut()) {
            Column(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = .9f)))).padding(start = 48.dp, end = 48.dp, top = 60.dp, bottom = 26.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (live) Picture(item?.entry?.art, item?.entry?.number?.toString() ?: "", Modifier.padding(end = 14.dp).size(72.dp, 48.dp), fill = false, pad = 5.dp)
                    Column(Modifier.weight(1f)) {
                        Text(item?.title ?: "", fontSize = 23.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (live && item != null) { val now = minute(); val l = AppModel.listed(item.entry); val on = Guide.now(l, now); val next = l.firstOrNull { it.start > now }
                            if (on != null) Text("${on.title}, until ${clock(on.end)}", fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (next != null) Small("${clock(next.start)} ${next.title}", lines = 1)
                        } else item?.subtitle?.ifEmpty { null }?.let { Small(it, lines = 1) }
                    }
                    if (live) { Box(Modifier.size(9.dp).background(Beak, CircleShape)); Text("Live", Modifier.padding(start = 8.dp), fontWeight = FontWeight.SemiBold) }
                }
                if (!live) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    val here = goal ?: at
                    Text(timer(here / 1000.0), fontSize = 14.sp, color = if (goal != null) Lark else Color.White)
                    Box(Modifier.weight(1f).height(if (goal != null) 8.dp else 5.dp).clip(CircleShape).background(Color.White.copy(alpha = .25f))) { if (length > 0) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth((loaded.toFloat() / length).coerceIn(0f, 1f)).background(Color.White.copy(alpha = .3f))); Box(Modifier.fillMaxHeight().fillMaxWidth((here.toFloat() / length).coerceIn(0f, 1f)).background(Lark))
                    } }
                    Text(if (length > 0) "-" + timer(maxOf(0, length - here) / 1000.0) else "", fontSize = 14.sp)
                }
                if (buttons) Row(Modifier.focusGroup().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    val run = x?.playWhenReady == true && (p.playing || p.waiting)
                    Key(if (run) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, if (run) "Pause" else "Play", Modifier.focusRequester(first), true) { toggle() }
                    if (live) {
                        if (p.channels.size > 1) { Key(Icons.Rounded.SkipPrevious, "Previous channel") { zap(-1) }; Key(Icons.Rounded.SkipNext, "Next channel") { zap(1) } }
                        if (item != null && AppModel.before(item.entry) != null) Key(Icons.Rounded.History, "Last channel") { p.last() }
                        if (item != null) { val f = AppModel.isFavourite(item.entry); Key(if (f) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder, "Favourite") { AppModel.toggleFavourite(item.entry) } }
                    } else {
                        Key(Icons.Rounded.Replay10, "10 seconds back") { skip(-10_000) }; Key(Icons.Rounded.Forward10, "10 seconds ahead") { skip(10_000) }
                        if (p.queue.isNotEmpty()) Key(Icons.Rounded.SkipNext, "Next episode") { p.next() }
                    }
                    if (item != null) Key(Icons.Rounded.VerticalSplit, "Dual screen") { val at = if (live) 0.0 else (x?.currentPosition ?: 0) / 1000.0; leave(); Playback.endCorner(); com.sofalark.app.player.Dual.with(item, at) }
                    Key(Icons.Rounded.Subtitles, "Subtitles and sound") { tracks = true }
                    Key(if (fill) Icons.Rounded.FitScreen else Icons.Rounded.ZoomOutMap, if (fill) "Whole picture" else "Fill the screen") { fill = !fill }
                }
            }
        }
        p.problem?.let { why -> Entered(null, Modifier.align(Alignment.Center)) {
            Column(Modifier.widthIn(max = 480.dp).background(Panel, RoundedCornerShape(18.dp)).padding(26.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(item?.title ?: "", fontSize = 19.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center); Text(why, color = Quiet, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) { LarkButton("Try again", modifier = Modifier.weight(1f)) { p.tryAgain() }; if (live && p.channels.size > 1) LarkButton("Next channel", strong = false, modifier = Modifier.weight(1f)) { zap(1) } else LarkButton("Close", strong = false, modifier = Modifier.weight(1f), onClick = leave) }
            }
        } }
        if (tracks) Entered(null, Modifier.fillMaxSize()) { Tracks { tracks = false } }
    }
}

@Composable private fun Key(icon: ImageVector, name: String, modifier: Modifier = Modifier, strong: Boolean = false, tap: () -> Unit) =
    Box(modifier.size(50.dp).clip(CircleShape).background(if (strong) Lark else Color.White.copy(alpha = .16f)).clickable(onClickLabel = name, onClick = tap), contentAlignment = Alignment.Center) { Icon(icon, name, Modifier.size(26.dp), tint = if (strong) Night else Color.White) }
