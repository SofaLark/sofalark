package com.sofalark.app.tv

import android.view.KeyEvent
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import com.sofalark.app.*
import com.sofalark.app.R
import com.sofalark.app.player.Playback
import com.sofalark.core.Entry
import com.sofalark.core.Guide
import com.sofalark.core.Kind
import com.sofalark.core.Programme
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private val NAMES = 176.dp
private val ROW = 48.dp
private val MINUTE = 5.6.dp
private const val HALF = 1800L
private const val FAVOURITES = "tv:favourites"
private const val RECENT = "tv:recent"

/** Where the remote stands in the guide, for as long as the app runs. */
private object Spot2 { var channel: String? = null; var row by mutableIntStateOf(0); var time by mutableStateOf<Long?>(null) }

/**
 * Live TV as satellite receivers show it: what is chosen at the top with its picture beside it, all channels below. OK shows a channel in
 * the corner, OK once more fills the screen. The groups lie at the left and make room for the guide while it is used.
 */
@Composable fun TvLive() {
    val s = AppModel.shelves; val now = minute(); var group by keptChoice("group.live", ""); var only by keptChoice("guide.only", "")
    if (s.groups[Kind.LIVE].isNullOrEmpty()) { if (AppModel.loading) Waiting() else EmptyPlace("No live channels", AppModel.problem ?: "This source has no live channels."); return }
    val favourites = AppModel.favourites(Kind.LIVE)
    val all = when (group) { FAVOURITES -> favourites; RECENT -> remember(s) { AppModel.recentChannels }; else -> remember(s, group) { s.byGroup[group] ?: s.all(Kind.LIVE) } }
    val channels = withGuide(all, group, only.isNotEmpty())
    LaunchedEffect(group, AppModel.loading, AppModel.readingGuide) { while (true) { AppModel.renew(group); delay(60_000) } }
    val side = remember { FocusRequester() }; val grid = remember { FocusRequester() }
    var inGuide by remember { mutableStateOf(false) }; var groupsOpen by remember { mutableStateOf(true) }; var goIn by remember { mutableIntStateOf(0) }; var goOut by remember { mutableIntStateOf(0) }
    val place = Spot2
    // The same channel stays chosen when the list changes, or when the player went on to another one.
    val life = LocalLifecycleOwner.current
    LaunchedEffect(channels) { place.row = channels.indexOfFirst { it.id == place.channel }.coerceAtLeast(0) }
    LaunchedEffect(Unit) { life.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
        if (Playback.cameFrom != null) { Playback.cameFrom?.let { c -> channels.indexOfFirst { it.id == c }.let { if (it >= 0) { place.row = it; place.channel = c; place.time = null } } }; Playback.cameFrom = null; goIn++ }
    } }
    DisposableEffect(Unit) { onDispose { Playback.endCorner() } }
    LaunchedEffect(life) { life.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { try { kotlinx.coroutines.awaitCancellation() } finally { Playback.endCorner() } } }
    LaunchedEffect(goIn) { if (goIn > 0) repeat(20) { try { grid.requestFocus() } catch (e: IllegalStateException) { }; if (inGuide) return@LaunchedEffect; delay(50) } }
    LaunchedEffect(Unit) { delay(80); if (goIn == 0) try { (if (place.channel == null) side else grid).requestFocus() } catch (e: IllegalStateException) { } }
    // The groups have to be there again before they can have the focus.
    LaunchedEffect(goOut) { if (goOut > 0) repeat(20) { try { side.requestFocus() } catch (e: IllegalStateException) { }; if (!inGuide) return@LaunchedEffect; delay(40) } }
    BackHandler(inGuide) { groupsOpen = true; goOut++ }

    val name = when (group) { FAVOURITES -> "Favourites"; RECENT -> "Last watched"; "" -> "All channels"; else -> s.groups[Kind.LIVE]?.firstOrNull { it.id == group }?.name ?: "All channels" }
    Row(Modifier.fillMaxSize()) {
        if (groupsOpen || !inGuide) TvGroups(Kind.LIVE, group, side, Modifier.width(206.dp), head = { line ->
            if (favourites.isNotEmpty() || group == FAVOURITES) item(FAVOURITES) { line(FAVOURITES, "Favourites", Icons.Rounded.Favorite) }
            if (AppModel.recentChannels.isNotEmpty()) item(RECENT) { line(RECENT, "Last watched", Icons.Rounded.History) }
            item("all") { line("", "All channels", null) }
        }, foot = { item("only") { FootLine(if (only.isEmpty()) "Only with a guide: off" else "Only with a guide: on", Icons.Rounded.FilterList) { only = if (only.isEmpty()) "yes" else "" } } }) {
            if (it != group) { group = it; place.row = 0; place.channel = null; place.time = null }
            goIn++
        }
        Column(Modifier.weight(1f).fillMaxHeight()) {
            val e = channels.getOrNull(place.row)
            Top(e, name, now)
            if (channels.isEmpty()) Text(if (group == FAVOURITES) "Hold OK on a channel to add it here." else "There is no channel here.", Modifier.padding(20.dp), color = Quiet)
            else Grid(channels, all, group, now, Modifier.focusRequester(grid).onFocusChanged { inGuide = it.hasFocus; Ring.off = it.hasFocus; if (it.hasFocus) groupsOpen = false }) { groupsOpen = true; goOut++ }
        }
    }
    DisposableEffect(Unit) { onDispose { Ring.off = false } }
}

/** Only channels with a guide, if that is chosen. A group where most have none is shown whole all the same. */
@Composable private fun withGuide(all: List<Entry>, group: String, only: Boolean): List<Entry> {
    val g = AppModel.guide; var shown by remember { mutableStateOf(all) }
    LaunchedEffect(all, only, g, if (only) AppModel.filled else 0) {
        if (!only || g.isEmpty) { shown = all; return@LaunchedEffect }
        val told = AppModel.asked.filterValues { it.isNotEmpty() }.keys.toSet(); val some = withContext(Dispatchers.Default) { all.filter { it.id in told || g.list(it).isNotEmpty() } }
        shown = if (group.isNotEmpty() && some.size * 2 < all.size) all else some
    }
    return if (only) shown else all
}

@Composable private fun programmes(e: Entry): List<Programme> { val g = AppModel.guide; return AppModel.asked[e.id].let { a -> remember(g, e, a) { AppModel.listed(e) } } }

@OptIn(UnstableApi::class)
@Composable private fun Top(e: Entry?, group: String, now: Long) = Row(Modifier.fillMaxWidth().height(176.dp).padding(start = 8.dp, end = 18.dp, bottom = 8.dp)) {
    Column(Modifier.weight(1f).padding(end = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(group, color = Lark, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        if (e != null) {
            val t = Spot2.time ?: now; val l = programmes(e); val p = remember(l, t) { Guide.now(l, t) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Picture(e.art, e.number?.toString() ?: e.title.take(2), Modifier.size(58.dp, 38.dp), fill = false, pad = 4.dp)
                Text(e.title, Modifier.padding(start = 12.dp).weight(1f, false), fontSize = 21.sp, lineHeight = 25.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (AppModel.isFavourite(e)) Icon(Icons.Rounded.Favorite, "Favourite", Modifier.padding(start = 8.dp).size(17.dp), tint = Lark)
            }
            if (p != null) {
                Text(p.title, fontSize = 17.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Small((if (p.start <= now && p.end > now) "On now, until ${clock(p.end)}" else dayName(p.start, now) + ", ${clock(p.start)} to ${clock(p.end)}"), color = Lark, lines = 1)
                p.text?.let { Text(it, color = Quiet, fontSize = 13.sp, lineHeight = 17.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
            } else Small(if (AppModel.loading || AppModel.readingGuide) "Getting the guide…" else "No channel information")
        }
    }
    Box(Modifier.fillMaxHeight().aspectRatio(16 / 9f).clip(RoundedCornerShape(12.dp)).background(Color(0xFF030D0C)), contentAlignment = Alignment.Center) {
        val x = Playback.player
        if (Playback.corner && x != null) {
            key(x) { AndroidView({ c -> (android.view.LayoutInflater.from(c).inflate(R.layout.corner, null) as PlayerView).apply { useController = false; isFocusable = false; descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS } }, Modifier.fillMaxSize(), update = { if (it.player !== x) it.player = x }, onRelease = { it.player = null }) }
            if (Playback.problem != null) Small(Playback.problem!!.substringBefore("\n"), modifier = Modifier.background(Night.copy(alpha = .8f)).padding(12.dp), align = androidx.compose.ui.text.style.TextAlign.Center)
            else if (Playback.waiting) CircularProgressIndicator(Modifier.size(34.dp), color = Lark, strokeWidth = 3.dp)
            else Small("OK again fills the screen", color = Color.White, modifier = Modifier.align(Alignment.BottomCenter).padding(8.dp).background(Color.Black.copy(alpha = .55f), CircleShape).padding(horizontal = 10.dp, vertical = 3.dp))
        } else Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) { Icon(Icons.Rounded.LiveTv, null, Modifier.size(34.dp), tint = Velvet); Small("OK shows the channel here") }
    }
}

/** All rows are one thing to the remote: it moves a mark through them, which stays quick with thousands of channels. */
@Composable private fun Grid(channels: List<Entry>, all: List<Entry>, group: String, now: Long, modifier: Modifier, out: () -> Unit) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val place = Spot2; val d = LocalDensity.current; val perSecond = with(d) { MINUTE.toPx() } / 60
    val w = remember(perSecond) { Window(perSecond) }; val lane = constraints.maxWidth - with(d) { (NAMES + 18.dp).roundToPx() }
    LaunchedEffect(place.time == null) { if (place.time == null) w.go(null) }
    remember(now / HALF, lane) { w.from = now - now % HALF; w.width = lane; lane }
    val state = rememberLazyListState(place.row); var on by remember { mutableStateOf(false) }; val pro = Pro.owned
    val rows = with(d) { ((maxHeight - 30.dp) / ROW).toInt() }.coerceAtLeast(1)
    val shown by rememberUpdatedState(channels); val life = LocalLifecycleOwner.current
    LaunchedEffect(all, group) { life.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { AppModel.fill(all, group.isEmpty()) { shown.getOrNull(place.row)?.let { e -> if (shown === all) place.row else all.indexOfFirst { it.id == e.id } } ?: 0 } } }
    LaunchedEffect(place.row, channels) {
        val i = place.row; val first = state.firstVisibleItemIndex
        if (i < first) state.scrollToItem(i) else if (i > first + rows - 1) state.scrollToItem(i - rows + 1) else if (i == first) state.scrollToItem(i)
    }
    // Who stays on a channel is told what comes on it.
    LaunchedEffect(place.row, channels, AppModel.loading, AppModel.readingGuide) { if (!AppModel.loading && !AppModel.readingGuide) { delay(600); channels.getOrNull(place.row)?.let { AppModel.ask(it) } } }

    fun listed() = channels.getOrNull(place.row)?.let { AppModel.listed(it) } ?: emptyList()
    fun look(t: Long) { // brings a time into sight
        if (t <= now) w.go(null) else if (t < w.left) w.go((t - t % HALF).coerceAtLeast(w.from)) else if (t > w.left + w.span - HALF) w.go(t - t % HALF - HALF)
    }
    fun step(n: Int) { place.row = (place.row + n).coerceIn(0, channels.size - 1); place.channel = channels[place.row].id }
    fun right() {
        if (!pro) { AppModel.offer = "The guide for the next two days comes with Pro."; return }
        val t = place.time ?: now; val p = Guide.now(listed(), t); val next = p?.end ?: listed().firstOrNull { it.start > t }?.start?.coerceAtMost(t + HALF) ?: (t - t % HALF + HALF)
        if (next < now + 47 * 3600) { place.time = next; look(next) }
    }
    fun left() {
        val t = place.time; if (t == null || t <= now) { out(); return }
        val l = listed(); val p = Guide.now(l, t); val start = p?.start ?: (t - t % HALF)
        val to = if (start < t && p == null) start else Guide.now(l, start - 1)?.start ?: (start - HALF)
        if (to <= now) { place.time = null; w.go(null) } else { place.time = to; look(to) }
    }
    var held by remember { mutableStateOf(false) }
    fun ok() { val e = channels.getOrNull(place.row) ?: return; place.channel = e.id; if (Playback.corner && Playback.item?.entry?.id == e.id && Playback.problem == null) Playback.fill() else AppModel.corner(e, channels) }
    fun hold() { channels.getOrNull(place.row)?.let { AppModel.toggleFavourite(it); say(if (AppModel.isFavourite(it)) "${it.title} is a favourite now" else "${it.title} is no favourite any more") } }

    Column(modifier.fillMaxSize().onFocusChanged { on = it.isFocused; if (it.isFocused) place.channel = channels.getOrNull(place.row)?.id }.onKeyEvent { k ->
        val n = k.nativeKeyEvent; val down = n.action == KeyEvent.ACTION_DOWN
        when (n.keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> { if (down) { if (n.repeatCount == 0) held = false else if (!held && (n.isLongPress || n.eventTime - n.downTime > 550)) { held = true; hold() } } else if (!held) ok(); true }
            KeyEvent.KEYCODE_DPAD_UP -> { if (down) step(-1); true }
            KeyEvent.KEYCODE_DPAD_DOWN -> { if (down) step(1); true }
            KeyEvent.KEYCODE_DPAD_LEFT -> { if (down) { if (n.repeatCount == 0 || (place.time ?: 0) > now) left() }; true }
            KeyEvent.KEYCODE_DPAD_RIGHT -> { if (down) right(); true }
            KeyEvent.KEYCODE_CHANNEL_UP, KeyEvent.KEYCODE_PAGE_UP, KeyEvent.KEYCODE_MEDIA_REWIND -> { if (down) step(-rows); true }
            KeyEvent.KEYCODE_CHANNEL_DOWN, KeyEvent.KEYCODE_PAGE_DOWN, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { if (down) step(rows); true }
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY -> { if (!down) ok(); true }
            else -> false
        }
    }.focusable().semantics { contentDescription = "Guide" }.padding(end = 18.dp)) {
        Row(Modifier.height(30.dp), verticalAlignment = Alignment.CenterVertically) {
            val day by remember(w, now) { derivedStateOf { dayName(w.left.toLong(), now) } }
            Text(day, Modifier.width(NAMES).padding(start = 10.dp), color = Lark, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            if (!pro) { Text("On now", Modifier.weight(1.4f).padding(start = 8.dp), color = Quiet, fontSize = 13.sp); Text("Next", Modifier.weight(1f).padding(start = 8.dp), color = Quiet, fontSize = 13.sp); return@Row }
            val ticks by remember(w) { derivedStateOf { val a = w.left.toLong() / HALF * HALF; (0..(w.span / HALF).toInt() + 1).map { a + it * HALF } } }
            Layout({ for (t in ticks) key(t) { Text(clock(t), color = Quiet, fontSize = 13.sp, maxLines = 1, softWrap = false) } }, Modifier.weight(1f).fillMaxHeight().clipToBounds()) { m, c ->
                val list = ticks.toList(); val made = m.map { it.measure(Constraints()) }
                layout(c.maxWidth, c.maxHeight) { made.forEachIndexed { i, p -> list.getOrNull(i)?.let { t -> p.place(w.x(t).roundToInt() + 6.dp.roundToPx(), (c.maxHeight - p.height) / 2) } } }
            }
        }
        LazyColumn(Modifier.fillMaxSize(), state, userScrollEnabled = false) {
            itemsIndexed(channels, { _, e -> e.id }) { i, e ->
                val here by remember(i) { derivedStateOf { place.row == i } }
                GuideRow(e, w, now, here && on, here, pro)
            }
        }
    }
}

@Composable private fun GuideRow(e: Entry, w: Window, now: Long, marked: Boolean, here: Boolean, pro: Boolean) {
    val list = programmes(e); val playing = Playback.corner && Playback.item?.entry?.id == e.id
    val t = if (here) Spot2.time ?: now else now
    Row(Modifier.fillMaxWidth().height(ROW).padding(bottom = 2.dp)) {
        Row(Modifier.width(NAMES).fillMaxHeight().padding(end = 4.dp).clip(RoundedCornerShape(7.dp)).background(if (marked) Velvet else Color.Transparent).padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Picture(e.art, e.number?.toString() ?: e.title.take(2), Modifier.size(46.dp, 32.dp), fill = false, pad = 3.dp, corner = 6.dp)
            Text(e.title, Modifier.padding(start = 8.dp).weight(1f), fontSize = 13.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold, color = if (playing) Lark else Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (AppModel.isFavourite(e)) Icon(Icons.Rounded.Favorite, "Favourite", Modifier.size(11.dp), tint = Lark)
        }
        if (!pro) { // now and next are free
            val p = remember(list, now) { Guide.now(list, now) }; val next = remember(list, now) { list.firstOrNull { it.start > now } }
            for ((x, part) in listOf(p to 1.4f, next to 1f)) Box(Modifier.weight(part).fillMaxHeight().padding(end = 2.dp)) { Block(x?.title ?: if (part > 1) "No channel information" else "", x?.let { clock(it.start) }, part > 1 && p != null, marked && part > 1) }
            return@Row
        }
        val shown by remember(list, w) { derivedStateOf { val a = w.left; val b = a + w.span; list.filter { it.end > a && it.start < b } } }
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds().drawWithContent { drawContent(); val line = w.x(now); if (line in 0f..size.width) drawLine(Beak.copy(alpha = .7f), Offset(line, 0f), Offset(line, size.height), 2.dp.toPx()) }) {
            if (shown.isEmpty()) Block(if (list.isEmpty()) (if (AppModel.loading || AppModel.readingGuide) "Getting the guide…" else if (e.title.length > 24) e.title else "No channel information") else "Nothing listed at this time", null, false, marked)
            else Layout({ for (p in shown) key(p.start) { Block(p.title, clock(p.start), p.start <= now && p.end > now, marked && p.start <= t && p.end > t) } }, Modifier.fillMaxSize()) { m, c ->
                val all = shown; val gap = 2.dp.roundToPx()
                val placed = m.mapIndexedNotNull { i, x -> all.getOrNull(i)?.let { p -> val a = maxOf(0, w.x(p.start).roundToInt()); val b = maxOf(a, minOf(c.maxWidth, w.x(p.end).roundToInt() - gap)); a to x.measure(Constraints.fixed(b - a, c.maxHeight)) } }
                layout(c.maxWidth, c.maxHeight) { for ((x, p) in placed) p.place(x, 0) }
            }
        }
    }
}
@Composable private fun Block(title: String, time: String?, now: Boolean, marked: Boolean) =
    Column(Modifier.fillMaxSize().clip(RoundedCornerShape(7.dp)).background(if (marked) Lark else if (now) Velvet else Panel).padding(horizontal = 8.dp, vertical = 4.dp), verticalArrangement = Arrangement.Center) {
        Text(title, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, color = if (marked) Night else if (time == null) Quiet else Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (time != null) Text(time, color = if (marked) Night else Quiet, fontSize = 11.sp, lineHeight = 13.sp, maxLines = 1, softWrap = false)
    }
