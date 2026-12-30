package com.sofalark.app

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.sofalark.core.Entry
import com.sofalark.core.Programme
import java.util.Calendar
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private val NAMES = 92.dp
private val ROW = 64.dp
private val MINUTE = 3.5.dp
private const val HALF = 1800L

/** What the grid shows of time: the second at its left edge. Until somebody moves it, it goes along with the clock. */
internal class Window(private val perSecond: Float) {
    var from by mutableLongStateOf(0); var width by mutableIntStateOf(0)
    private var moved by mutableStateOf<Double?>(null)
    val left get() = (moved ?: from.toDouble()).coerceIn(from.toDouble(), maxOf(from.toDouble(), from + 48 * 3600 - span))
    val span get() = width / perSecond.toDouble()
    val home get() = left - from < 60
    fun x(t: Long) = ((t - left) * perSecond).toFloat()
    fun go(t: Long?) { moved = t?.toDouble() }
    val scroll = ScrollableState { d -> val a = left; moved = a - d / perSecond; (-(left - a) * perSecond).toFloat() }
}

/** The list or the grid. The grid is Pro. */
@Composable fun ListOrGuide(grid: Boolean, choose: (Boolean) -> Unit) = Row(Modifier.padding(end = 12.dp).clip(CircleShape).background(Panel).padding(3.dp)) {
    for (g in listOf(false, true)) {
        val on = g == grid
        Row(Modifier.heightIn(min = 40.dp).clip(CircleShape).background(if (on) Lark else Color.Transparent).clickable { choose(g) }.padding(horizontal = 14.dp).semantics { selected = on }, verticalAlignment = Alignment.CenterVertically) {
            if (g && !Pro.owned) Icon(Icons.Rounded.Lock, "With Pro", Modifier.padding(end = 5.dp).size(14.dp), tint = Lark)
            Text(if (g) "Guide" else "List", color = if (on) Night else Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/** Channels down, time across, as satellite receivers show it. A finger moves all rows through the next two days. */
@OptIn(ExperimentalFoundationApi::class)
@Composable fun GuideGrid(all: List<Entry>, now: Long, group: String, head: @Composable () -> Unit) {
    val perSecond = with(LocalDensity.current) { MINUTE.toPx() } / 60
    val w = remember(perSecond) { Window(perSecond) }
    var chosen by remember { mutableStateOf<Pair<Entry, Programme>?>(null) }
    var only by keptChoice("guide.only", ""); val g = AppModel.guide
    // Only channels with a guide. A group where most have none, sports say, is shown whole all the same: it would be nearly empty.
    var channels by remember { mutableStateOf(all) }; var whole by remember { mutableStateOf(false) }
    LaunchedEffect(all, only, g, if (only.isEmpty()) 0 else AppModel.filled) {
        if (only.isEmpty() || g.isEmpty) { channels = all; whole = false; return@LaunchedEffect }
        val told = AppModel.asked.filterValues { it.isNotEmpty() }.keys.toSet(); val some = withContext(Dispatchers.Default) { all.filter { it.id in told || g.list(it).isNotEmpty() } }
        whole = group.isNotEmpty() && some.size * 2 < all.size; channels = if (whole) all else some
    }
    val place = rememberLazyListState(); val life = LocalLifecycleOwner.current; val shown by rememberUpdatedState(channels)
    LaunchedEffect(all, group) { life.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { AppModel.fill(all, group.isEmpty()) {
        // Before the channels come the buttons and the hours.
        val i = maxOf(0, place.firstVisibleItemIndex - 2); if (shown === all) i else shown.getOrNull(i)?.let { e -> all.indexOfFirst { it.id == e.id } } ?: 0
    } } }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val lane = constraints.maxWidth - with(LocalDensity.current) { NAMES.roundToPx() }
        remember(now / HALF, lane) { w.from = now - now % HALF; w.width = lane; lane }
        LazyColumn(Modifier.fillMaxSize(), place, contentPadding = PaddingValues(bottom = 16.dp)) {
            item("pick") { head() }
            stickyHeader("times") { Times(w, now, only.isNotEmpty()) { only = if (only.isEmpty()) "yes" else "" } }
            if (whole) item("whole") { Small("Most channels in this group have no guide, so all of them show.", modifier = Modifier.padding(16.dp, 8.dp)) }
            if (channels.isEmpty() && all.isNotEmpty()) item("none") { Text("No channel here has a guide.", Modifier.padding(20.dp), color = Quiet) }
            items(channels, { it.id }) { e -> GridRow(e, w, now, channels) { chosen = e to it } }
        }
    }
    chosen?.let { (e, p) -> About(e, p, now, channels) { chosen = null } }
}

@Composable private fun Times(w: Window, now: Long, only: Boolean, filter: () -> Unit) = Column(Modifier.fillMaxWidth().background(Night)) {
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        fun at(days: Int, hour: Int) = Calendar.getInstance().run { timeInMillis = now * 1000; add(Calendar.DAY_OF_YEAR, days); set(Calendar.HOUR_OF_DAY, hour); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); timeInMillis / 1000 }
        val tonight = at(0, 20); val tomorrow = at(1, 8)
        val on by remember(w, tonight, tomorrow) { derivedStateOf { if (w.home) 0 else when (w.left.toLong()) { tonight -> 1; tomorrow -> 2; else -> 3 } } }
        Jump("Now", on == 0) { w.go(null) }
        if (tonight > now) Jump("Tonight", on == 1) { w.go(tonight) }
        Jump("Tomorrow", on == 2) { w.go(tomorrow) }
        Jump("Only with a guide", only, filter)
    }
    Row(Modifier.height(30.dp), verticalAlignment = Alignment.CenterVertically) {
        val day by remember(w, now) { derivedStateOf { dayName(w.left.toLong(), now) } }
        Text(day, Modifier.width(NAMES).padding(start = 12.dp), color = Lark, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        val ticks by remember(w) { derivedStateOf { val a = w.left.toLong() / HALF * HALF; (0..(w.span / HALF).toInt() + 1).map { a + it * HALF } } }
        Layout({ for (t in ticks) key(t) { Text(clock(t), color = Quiet, fontSize = 13.sp, maxLines = 1, softWrap = false) } }, Modifier.weight(1f).fillMaxHeight().clipToBounds().scrollable(w.scroll, Orientation.Horizontal)) { m, c ->
            val shown = ticks.toList(); val all = m.map { it.measure(Constraints()) }
            layout(c.maxWidth, c.maxHeight) { all.forEachIndexed { i, p -> shown.getOrNull(i)?.let { t -> p.place(w.x(t).roundToInt() + 6.dp.roundToPx(), (c.maxHeight - p.height) / 2) } } }
        }
    }
}
@Composable internal fun Jump(name: String, on: Boolean, tap: () -> Unit) = Box(Modifier.heightIn(min = 38.dp).clip(CircleShape).background(if (on) Velvet else Panel).clickable(onClick = tap).padding(horizontal = 14.dp).semantics { selected = on }, contentAlignment = Alignment.Center) {
    Text(name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = if (on) Lark else Color.White)
}
internal fun dayName(t: Long, now: Long): String {
    fun day(x: Long) = Calendar.getInstance().run { timeInMillis = x * 1000; get(Calendar.DAY_OF_YEAR) }
    return when (day(t)) { day(now) -> "Today"; day(now + 86_400) -> "Tomorrow"; else -> android.text.format.DateFormat.format("EEEE", java.util.Date(t * 1000)).toString() }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable private fun GridRow(e: Entry, w: Window, now: Long, among: List<Entry>, choose: (Programme) -> Unit) {
    val g = AppModel.guide; val list = AppModel.asked[e.id].let { a -> remember(g, e, a) { AppModel.listed(e) } }
    // A channel the guide knows little about is asked for alone, once somebody stays on it.
    LaunchedEffect(e.id, g, AppModel.loading, AppModel.readingGuide) { if (!AppModel.loading && !AppModel.readingGuide) { delay(600); AppModel.ask(e) } }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().height(ROW).padding(bottom = 2.dp)) {
        Column(Modifier.width(NAMES).fillMaxHeight().combinedClickable(onClickLabel = "Watch", onLongClickLabel = "Favourite", onLongClick = { menu = true }) { AppModel.play(e, among = among) }.padding(horizontal = 8.dp, vertical = 4.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Box { Picture(e.art, e.number?.toString() ?: e.title.take(2), Modifier.size(52.dp, 32.dp), fill = false, pad = 3.dp, corner = 6.dp)
                if (AppModel.isFavourite(e)) Icon(Icons.Rounded.Favorite, "Favourite", Modifier.align(Alignment.TopEnd).size(11.dp), tint = Lark)
                FavouriteMenu(e, menu) { menu = false } }
            Text(e.title, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        val shown by remember(list, w) { derivedStateOf { val a = w.left; val b = a + w.span; list.filter { it.end > a && it.start < b } } }
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds().scrollable(w.scroll, Orientation.Horizontal)
            .drawWithContent { drawContent(); val line = w.x(now); if (line in 0f..size.width) drawLine(Beak.copy(alpha = .6f), Offset(line, 0f), Offset(line, size.height), 2.dp.toPx()) }) {
            if (shown.isEmpty()) Box(Modifier.fillMaxSize().padding(end = 2.dp).clip(RoundedCornerShape(6.dp)).background(Panel.copy(alpha = .5f)).clickable(onClickLabel = "Watch") { AppModel.play(e, among = among) }.padding(horizontal = 10.dp), contentAlignment = Alignment.CenterStart) {
                // In sports groups the channel's name is the match that is on, and too long for the column of names.
                if (list.isEmpty() && e.title.length > 14) Column { Text(e.title, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis); Small(if (AppModel.loading || AppModel.readingGuide) "Getting the guide…" else "No channel information", lines = 1) }
                else Small(if (list.isEmpty()) (if (AppModel.loading || AppModel.readingGuide) "Getting the guide…" else "No channel information") else "Nothing listed at this time", lines = 1)
            }
            Layout({ for (p in shown) key(p.start) { Block(p, now) { choose(p) } } }, Modifier.fillMaxSize()) { m, c ->
                val all = shown; val gap = 2.dp.roundToPx()
                // What began before the left edge keeps its words in sight.
                val placed = m.mapIndexedNotNull { i, x -> all.getOrNull(i)?.let { p ->
                    val a = maxOf(0, w.x(p.start).roundToInt()); val b = maxOf(a, w.x(p.end).roundToInt() - gap)
                    a to x.measure(Constraints.fixed(b - a, c.maxHeight))
                } }
                layout(c.maxWidth, c.maxHeight) { for ((x, p) in placed) p.place(x, 0) }
            }
        }
    }
}

@Composable private fun Block(p: Programme, now: Long, tap: () -> Unit) {
    val on = p.start <= now && p.end > now
    Column(Modifier.clip(RoundedCornerShape(6.dp)).background(if (on) Velvet else Panel).clickable(onClickLabel = "About this programme", onClick = tap).semantics { contentDescription = "${p.title}, ${clock(p.start)} to ${clock(p.end)}" }.padding(horizontal = 8.dp, vertical = 6.dp), verticalArrangement = Arrangement.Center) {
        Text(p.title, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Text(clock(p.start), color = Quiet, fontSize = 11.sp, lineHeight = 14.sp, maxLines = 1, softWrap = false)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun About(e: Entry, p: Programme, now: Long, among: List<Entry>, close: () -> Unit) = ModalBottomSheet(close, sheetState = rememberModalBottomSheetState(true), containerColor = Panel) {
    val on = p.start <= now && p.end > now
    Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(p.title, fontSize = 21.sp, fontWeight = FontWeight.Bold)
        val time = "${clock(p.start)} to ${clock(p.end)}"
        Small("${e.title}, " + if (on) "on now until ${clock(p.end)}" else dayName(p.start, now).lowercase().replaceFirstChar { if (dayName(p.start, now) in setOf("Today", "Tomorrow")) it else it.uppercaseChar() } + " $time", color = Lark)
        p.text?.let { Text(it, color = Quiet, fontSize = 15.sp) }
        Spacer(Modifier.height(4.dp))
        LarkButton(if (on) "Watch" else "Watch ${e.title} now", Icons.Rounded.PlayArrow, strong = on) { close(); AppModel.play(e, among = among) }
        TextButton({ close(); Go.to(Spot.Day(e)) }, Modifier.align(Alignment.CenterHorizontally)) { Text("Everything on ${e.title}", fontSize = 16.sp) }
    }
}
