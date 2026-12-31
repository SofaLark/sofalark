package com.sofalark.app.tv

import android.content.Intent
import android.provider.Settings
import android.view.KeyEvent
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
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
import com.sofalark.app.player.Dual
import com.sofalark.app.player.DualActivity
import com.sofalark.app.player.DualSide
import com.sofalark.app.player.Playback
import kotlinx.coroutines.delay

/** Two big boxes: OK on one, choose something as usual, and it lands there. */
@Composable fun TvDualPick() {
    val d = Dual; val h = d.halves
    LaunchedEffect(Unit) { d.picking = null } // whoever comes here has stopped choosing
    val next = remember { FocusRequester() }; val go = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(80); repeat(20) { try { (if (h[0] != null && h[1] != null) go else next).requestFocus(); return@LaunchedEffect } catch (e: IllegalStateException) { delay(40) } } }
    Column(Modifier.fillMaxSize().padding(start = 18.dp, end = 26.dp, bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column { Text("Dual screen", fontSize = 26.sp, fontWeight = FontWeight.Bold); Text("Watch two things at once. Choose a box, then pick a channel, a movie or an episode for it.", color = Quiet, fontSize = 15.sp) }
        val empty = if (h[0] == null) 0 else 1
        val box: @Composable (Int, Modifier) -> Unit = { i, m -> Box2(i, h[i], if (i == empty) m.focusRequester(next) else m) }
        if (d.stacked) Column(Modifier.weight(1f).fillMaxWidth(.62f), verticalArrangement = Arrangement.spacedBy(14.dp)) { box(0, Modifier.weight(1f)); box(1, Modifier.weight(1f)) }
        else Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(16.dp)) { box(0, Modifier.weight(1f)); box(1, Modifier.weight(1f)) }
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            if (h[0] != null && h[1] != null) TvButton("Start both", Icons.Rounded.PlayArrow, true, Modifier.focusRequester(go)) { d.start() }
            TvButton(if (d.stacked) "One above the other" else "Side by side", if (d.stacked) Icons.Rounded.HorizontalSplit else Icons.Rounded.VerticalSplit) { d.stacked = !d.stacked }
            if (h[0] != null || h[1] != null) TvButton("Clear both", Icons.Rounded.Close) { d.clear() }
        }
        Small("Both streams come from your source at the same time. If your account allows only one, the second is refused.")
    }
}
@Composable private fun Box2(i: Int, h: Dual.Half?, modifier: Modifier) =
    Box(modifier.fillMaxSize().clip(RoundedCornerShape(16.dp)).background(Panel).clickable { Dual.pick(i) }.padding(14.dp), contentAlignment = Alignment.Center) {
        val low = Dual.stacked
        @Composable fun picture() { if (h == null) Icon(Icons.Rounded.Add, null, Modifier.size(if (low) 36.dp else 46.dp), tint = Lark)
            else Picture(h.p.entry.art, h.p.title, if (h.p.live) Modifier.size(120.dp, 76.dp) else if (low) Modifier.size(64.dp, 96.dp) else Modifier.size(84.dp, 126.dp), fill = !h.p.live, pad = if (h.p.live) 6.dp else 0.dp) }
        @Composable fun words() {
            Text(h?.p?.title ?: "Choose what goes on the ${Dual.word(i)}", fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = if (low) TextAlign.Start else TextAlign.Center)
            if (h != null) { if (h.p.subtitle.isNotEmpty()) Small(h.p.subtitle, lines = 1); Small("OK to choose something else") }
        }
        if (low) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) { picture(); Column(verticalArrangement = Arrangement.spacedBy(4.dp)) { words() } }
        else Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) { picture(); words() }
    }

/** Says, wherever somebody is while choosing, what the choice is for. */
@Composable fun BoxScope.Choosing() { val i = Dual.picking ?: return
    Row(Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp).clip(CircleShape).background(Lark).padding(horizontal = 20.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.VerticalSplit, null, Modifier.padding(end = 9.dp).size(20.dp), tint = Night)
        Text("Play something: it goes on the ${Dual.word(i)}", color = Night, fontSize = 15.sp, fontWeight = FontWeight.Bold)
    }
}

/** Both at once. The remote stays on one of them, with a gold frame; OK opens what can be done with it. */
@OptIn(UnstableApi::class)
@Composable fun DualScreen(sides: List<DualSide>, a: DualActivity) = WithRing {
    val d = Dual; var menu by remember { mutableStateOf(false) }; var sound by remember { mutableStateOf(false) }; var names by remember { mutableIntStateOf(0) }; var shown by remember { mutableStateOf(true) }
    val here = remember { FocusRequester() }; val s = sides[d.active]
    LaunchedEffect(d.active, d.muted.toList(), d.speaker.toList()) { sides.forEach { it.voice() }; names++ }
    LaunchedEffect(names, menu) { shown = true; if (!menu) { delay(5000); shown = false } }
    LaunchedEffect(menu) { if (!menu) repeat(20) { try { here.requestFocus(); return@LaunchedEffect } catch (e: IllegalStateException) { delay(30) } } }
    LaunchedEffect(Unit) { while (true) { delay(30_000); sides.forEach { it.report() } } }
    fun choose(i: Int) { d.active = i; names++ }
    BackHandler { if (sound) sound = false else if (menu) menu = false else a.finish() }
    Box(Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { k ->
        val n = k.nativeKeyEvent; val down = n.action == KeyEvent.ACTION_DOWN
        when (n.keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> { if (down && n.repeatCount == 0) { s.toggle(); names++ }; return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { if (down) { s.skip(15_000); names++ }; return@onPreviewKeyEvent true }
            KeyEvent.KEYCODE_MEDIA_REWIND -> { if (down) { s.skip(-15_000); names++ }; return@onPreviewKeyEvent true }
        }
        if (menu) return@onPreviewKeyEvent false
        val (first, second, back, on) = if (d.stacked) listOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT) else listOf(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_UP)
        when (n.keyCode) {
            first -> { if (down) choose(0); true }
            second -> { if (down) choose(1); true }
            back -> { if (down) { s.skip(-15_000); names++ }; true }
            on -> { if (down) { s.skip(15_000); names++ }; true }
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_MENU -> { if (!down) menu = true; true }
            else -> false
        }
    }) {
        Box(Modifier.fillMaxSize().focusRequester(here).focusable())
        val half: @Composable (Int, Modifier) -> Unit = { i, m -> Half(sides[i], i == d.active, shown, m) }
        if (d.stacked) Column(Modifier.fillMaxSize()) { half(0, Modifier.weight(1f)); half(1, Modifier.weight(1f)) } else Row(Modifier.fillMaxSize()) { half(0, Modifier.weight(1f)); half(1, Modifier.weight(1f)) }
        if (menu) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .45f)), contentAlignment = Alignment.Center) { key(sound) { Entered(null) {
            Column(Modifier.width(400.dp).heightIn(max = 480.dp).clip(RoundedCornerShape(18.dp)).background(Panel).verticalScroll(rememberScrollState()).padding(14.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(if (sound) "Sound: ${s.p.title}" else s.p.title, Modifier.padding(start = 12.dp, bottom = 6.dp, top = 4.dp), fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val i = s.index
                if (!sound) {
                    Item(if (s.running) "Pause" else "Play", if (s.running) Icons.Rounded.Pause else Icons.Rounded.PlayArrow) { s.toggle(); menu = false }
                    Item("Sound and Bluetooth", Icons.AutoMirrored.Rounded.VolumeUp) { sound = true }
                    Item("Picture: ${d.fit.word}", Icons.Rounded.AspectRatio) { d.fit = Dual.Fit.entries[(d.fit.ordinal + 1) % Dual.Fit.entries.size] }
                    Item(if (d.stacked) "Put them side by side" else "Put one above the other", if (d.stacked) Icons.Rounded.VerticalSplit else Icons.Rounded.HorizontalSplit) { d.stacked = !d.stacked; menu = false }
                    Item("Only this one, on the whole screen", Icons.Rounded.Fullscreen) { val at = s.place(); a.finish(); Playback.play(s.p, at, emptyList(), emptyList()) }
                    Item("Choose something else here", Icons.Rounded.SwapHoriz) { a.finish(); d.pick(i) }
                    Item("Close both", Icons.Rounded.Close) { a.finish() }
                } else {
                    Item(if (d.muted[i]) "Sound is off: turn it on" else "Sound is on: turn it off", if (d.muted[i]) Icons.AutoMirrored.Rounded.VolumeOff else Icons.AutoMirrored.Rounded.VolumeUp) { d.muted[i] = !d.muted[i] }
                    val all = remember(a.lifecycle.currentState) { d.speakers() }
                    Item("The TV", if (all.none { it.id == d.speaker[i] }) Icons.Rounded.Check else Icons.Rounded.Tv) { d.speaker[i] = null; sound = false }
                    for (x in all) Item(x.productName.toString().ifEmpty { "Headphones" }, if (x.id == d.speaker[i]) Icons.Rounded.Check else Icons.Rounded.Headphones) { d.speaker[i] = x.id; d.muted[i] = false; sound = false }
                    Item("Connect Bluetooth headphones", Icons.Rounded.Bluetooth) {
                        a.pairing = true; say("Pair them, then come back and choose them here.")
                        try { a.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS)) } catch (e: Exception) { a.pairing = false; say("Pair them in the settings of your TV or stick, under Bluetooth.") }
                        menu = false; sound = false
                    }
                    Small("With headphones for one screen, both are heard at once: one there, one on the TV.", modifier = Modifier.padding(12.dp))
                }
            }
        } } }
    }
}
@Composable private fun Item(t: String, icon: ImageVector, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(onClick = tap).heightIn(min = 46.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
    Icon(icon, null, Modifier.padding(end = 14.dp).size(22.dp), tint = Lark); Text(t, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }

@OptIn(UnstableApi::class)
@Composable private fun Half(s: DualSide, on: Boolean, names: Boolean, modifier: Modifier) = Box(modifier.fillMaxSize().border(3.dp, if (on) Lark else Color.Transparent).padding(3.dp)) {
    val x = s.player; val fit = Dual.fit
    key(x) { AndroidView({ c -> (android.view.LayoutInflater.from(c).inflate(R.layout.player, null) as PlayerView).apply { useController = false; isFocusable = false; descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS } }, Modifier.fillMaxSize(),
        update = { v -> if (v.player !== x) v.player = x; v.resizeMode = if (fit == Dual.Fit.WHOLE) AspectRatioFrameLayout.RESIZE_MODE_FIT else AspectRatioFrameLayout.RESIZE_MODE_FILL
            // The edges are cut by the decoder, not by a picture bigger than its half: that one would lie over the other half.
            x?.videoScalingMode = if (fit == Dual.Fit.FILL) C.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING else C.VIDEO_SCALING_MODE_DEFAULT }, onRelease = { it.player = null }) }
    if (names || s.note != null) Row(Modifier.align(Alignment.TopStart).padding(10.dp).clip(CircleShape).background(Color.Black.copy(alpha = .65f)).padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        val heard = !Dual.muted[s.index] && (on || Dual.speaker.any { it != null })
        Icon(if (!heard) Icons.AutoMirrored.Rounded.VolumeOff else if (Dual.speaker[s.index] != null) Icons.Rounded.Headphones else Icons.AutoMirrored.Rounded.VolumeUp, if (heard) "Sound on" else "No sound", Modifier.padding(end = 8.dp).size(18.dp), tint = if (heard) Lark else Quiet)
        Text(s.p.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    val note = s.note ?: if (!s.running) "Paused" else null
    note?.let { Text(it, Modifier.align(Alignment.Center).padding(20.dp).clip(RoundedCornerShape(14.dp)).background(Color.Black.copy(alpha = .7f)).padding(16.dp, 10.dp), fontSize = 15.sp, textAlign = TextAlign.Center) }
}
