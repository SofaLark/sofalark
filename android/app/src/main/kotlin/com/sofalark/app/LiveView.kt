package com.sofalark.app

import android.text.format.DateFormat
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.Entry
import com.sofalark.core.Group
import com.sofalark.core.Kind
import com.sofalark.core.Guide
import com.sofalark.core.Programme
import com.sofalark.core.Regions
import com.sofalark.core.Shelves
import kotlinx.coroutines.delay
import java.util.Calendar
import java.util.Date

/** A choice that is still there next time. */
@Composable fun keptChoice(name: String, first: String): MutableState<String> {
    val s = remember(name) { mutableStateOf(prefs.getString(name, first) ?: first) }
    return remember(name) { object : MutableState<String> {
        override var value: String get() = s.value; set(v) { s.value = v; prefs.edit().putString(name, v).apply() }
        override fun component1() = value
        override fun component2(): (String) -> Unit = { value = it }
    } }
}

/** The group a page shows: what is pinned first, then the platforms, then the source's own groups. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable fun GroupPick(kind: Kind, all: String, chosen: String, choose: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val platforms = AppModel.shelves.platforms[kind] ?: emptyList(); val groups = AppModel.shelves.groups[kind] ?: emptyList()
    val name = (platforms + groups).firstOrNull { it.id == Shelves.parts(chosen).first }?.name ?: all
    Row(Modifier.heightIn(min = 46.dp).widthIn(max = 280.dp).clip(CircleShape).background(Velvet).clickable { open = true }.padding(horizontal = 16.dp).semantics { contentDescription = "Group: $name" }, verticalAlignment = Alignment.CenterVertically) {
        Text(name, Modifier.weight(1f, false), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.padding(start = 6.dp).size(20.dp))
    }
    if (open) ModalBottomSheet({ open = false }, sheetState = rememberModalBottomSheetState(true), containerColor = Panel) {
        var typed by remember { mutableStateOf("") }
        // Many groups: by the country or language they begin with. The one that is chosen lies open.
        val regions = remember(groups) { if (groups.size < 12) emptyList() else Regions.of(groups) }
        var opened by remember(regions) { mutableStateOf(regions.filter { r -> r.groups.any { it.id == Shelves.parts(chosen).first } }.map { it.name }.toSet()) }
        val pinned = AppModel.pinned(kind); val done: (String) -> Unit = { choose(it); open = false }
        Column(Modifier.fillMaxHeight(.88f)) {
            OutlinedTextField(typed, { typed = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), placeholder = { Text("Find a group") }, singleLine = true, shape = CircleShape)
            LazyColumn(Modifier.weight(1f).padding(top = 8.dp)) {
                if (typed.isEmpty()) item { Pick(all, chosen.isEmpty(), null) { done("") } }
                section("Pinned", pinned, typed, chosen, done)
                section("Platforms", platforms.filter { it !in pinned }, typed, chosen, done)
                if (regions.isEmpty() || typed.isNotEmpty()) section(if (platforms.isEmpty() && pinned.isEmpty()) "" else "Groups of this source", groups.filter { it !in pinned }, typed, chosen, done)
                else for (r in regions) {
                    val wide = r.name in opened
                    item("region " + r.name) { Row(Modifier.fillMaxWidth().clickable(onClickLabel = if (wide) "Close" else "Open") { opened = if (wide) opened - r.name else opened + r.name }.heightIn(min = 52.dp).padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(r.name, Modifier.weight(1f), fontSize = 16.sp, fontWeight = FontWeight.SemiBold); Small("${r.groups.size}")
                        Icon(if (wide) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, Modifier.padding(start = 8.dp), tint = Quiet)
                    } }
                    if (wide) items(r.groups, { "in " + it.id }) { g -> Box(Modifier.padding(start = 14.dp)) { Pick(g.name, g.id == chosen, g) { done(g.id) } } }
                }
            }
        }
    }
}
private fun LazyListScope.section(title: String, list: List<Group>, typed: String, chosen: String, done: (String) -> Unit) {
    val shown = list.filter { it.name.contains(typed, true) }
    if (shown.isEmpty()) return
    if (title.isNotEmpty()) item(title) { Text(title, Modifier.padding(start = 20.dp, top = 16.dp, bottom = 4.dp).semantics { heading() }, color = Quiet, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
    items(shown, { title + it.id }) { g -> Pick(g.name, g.id == chosen, g) { done(g.id) } }
}
@Composable private fun Pick(name: String, on: Boolean, g: Group?, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clickable(onClick = tap).heightIn(min = 50.dp).padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    Text(name, Modifier.weight(1f), fontSize = 16.sp, color = if (on) Lark else Color.White)
    if (on) Icon(Icons.Rounded.Check, "Chosen", tint = Lark)
    if (g != null) { val p = AppModel.isPinned(g); IconButton({ AppModel.togglePin(g) }) { Icon(if (p) Icons.Rounded.PushPin else Icons.Outlined.PushPin, if (p) "Unpin $name" else "Pin $name", tint = if (p) Lark else Quiet) } }
}

/** One tap to what is pinned and to the platforms. Not there when a source has neither. */
@OptIn(ExperimentalFoundationApi::class)
@Composable fun QuickGroups(kind: Kind, chosen: String, choose: (String) -> Unit) {
    val first = AppModel.pinned(kind); val list = first + (AppModel.shelves.platforms[kind] ?: emptyList()).filter { it !in first }
    if (list.isEmpty()) return
    LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(list, { it.id }) { g ->
            val on = Shelves.parts(chosen).first == g.id
            var menu by remember { mutableStateOf(false) }
            Box(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(if (on) Lark else Panel).combinedClickable(onLongClickLabel = "Pin", onLongClick = { menu = true }) { choose(if (on) "" else g.id) }
                .padding(horizontal = 15.dp).semantics { selected = on }, contentAlignment = Alignment.Center) {
                Text(g.name, color = if (on) Night else Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                DropdownMenu(menu, { menu = false }, containerColor = Panel) { DropdownMenuItem({ Text(if (AppModel.isPinned(g)) "Unpin" else "Pin") }, { menu = false; AppModel.togglePin(g) }) }
            }
        }
    }
}

/** With a platform chosen: the source's own groups its titles are in ("Action", "Comedy"). */
@Composable fun InsidePlatform(chosen: String, choose: (String) -> Unit) {
    val (group, part) = Shelves.parts(chosen); val list = AppModel.shelves.inside[group] ?: return
    if (list.size < 2) return
    LazyRow(contentPadding = PaddingValues(horizontal = 12.dp)) {
        item { Word("All", part == null) { choose(group) } }
        items(list, { it.id }) { g -> Word(g.name, part == g.id) { choose(group + "|" + g.id) } }
    }
}
@Composable private fun Word(name: String, on: Boolean, tap: () -> Unit) = TextButton(tap, Modifier.semantics { selected = on }, contentPadding = PaddingValues(horizontal = 9.dp)) {
    Text(name, color = if (on) Lark else Quiet, fontSize = 15.sp, fontWeight = if (on) FontWeight.Bold else FontWeight.Normal, maxLines = 1)
}

fun clock(t: Long): String = DateFormat.getTimeFormat(app).format(Date(t * 1000))

@Composable fun LiveView() {
    val s = AppModel.shelves; val now = minute()
    var group by keptChoice("group.live", "")
    val channels = remember(s, group) { s.byGroup[group] ?: s.all(Kind.LIVE) }
    LaunchedEffect(group, AppModel.loading, AppModel.readingGuide) { while (true) { AppModel.renew(group); delay(60_000) } }
    // Nothing chosen yet: the guide, as soon as it is there to be had.
    var view by keptChoice("view.live", ""); val grid = Pro.owned && view != "list"
    val pick = @Composable { Column(Modifier.padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.padding(horizontal = 16.dp)) { GroupPick(Kind.LIVE, "All channels", group) { group = it } }
        QuickGroups(Kind.LIVE, group) { group = it }
    } }
    Column {
        Header("Live") { ListOrGuide(grid) { g -> view = if (g) "" else "list"; if (g && !Pro.owned) Go.to(Spot.Offer("The guide with all channels side by side comes with Pro.")) } }
        Refreshable {
            if (s.groups[Kind.LIVE].isNullOrEmpty()) LazyColumn(Modifier.fillMaxSize()) {
                item { if (AppModel.loading) Waiting() else EmptyPlace("No live channels", AppModel.problem ?: "This source has no live channels.") }
            } else if (grid) GuideGrid(channels, now, group, pick)
            else LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 16.dp)) {
                item("pick") { pick() }
                items(channels, { it.id }) { ChannelRow(it, now, channels) }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable private fun ChannelRow(e: Entry, at: Long, among: List<Entry>) {
    val g = AppModel.guide; val list = AppModel.asked[e.id].let { a -> remember(g, e, a) { AppModel.listed(e) } }
    val now = remember(list, at) { Guide.now(list, at) }; val next = remember(list, at) { list.firstOrNull { it.start > at } }
    if (list.isEmpty()) LaunchedEffect(e.id, g, AppModel.loading, AppModel.readingGuide) { if (!AppModel.loading && !AppModel.readingGuide) { delay(600); AppModel.ask(e) } }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().combinedClickable(onClickLabel = "Play", onLongClickLabel = "Favourite", onLongClick = { menu = true }) { AppModel.play(e, among = among) }.padding(start = 16.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box { Picture(e.art, e.number?.toString() ?: e.title.take(2), Modifier.size(64.dp, 48.dp), fill = false, pad = 5.dp); FavouriteMenu(e, menu) { menu = false } }
        Column(Modifier.weight(1f).padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(e.title, Modifier.weight(1f, false), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (AppModel.isFavourite(e)) Icon(Icons.Rounded.Favorite, "Favourite", Modifier.padding(start = 6.dp).size(13.dp), tint = Lark)
            }
            if (now != null) {
                Small(now.title, lines = 1)
                LinearProgressIndicator({ now.progress(at) }, Modifier.fillMaxWidth().height(3.dp).clip(CircleShape), color = Lark, trackColor = Panel, gapSize = 0.dp, drawStopIndicator = {})
            }
            if (next != null) Text("${clock(next.start)} ${next.title}", color = Quiet, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        IconButton({ Go.to(Spot.Day(e)) }) { Icon(Icons.Rounded.CalendarMonth, "Guide for ${e.title}", tint = Quiet) }
    }
}

/** What a channel shows today and tomorrow. Now and next are free, the rest is Pro. */
@Composable fun DayGuide(e: Entry) {
    var list by remember { mutableStateOf<List<Programme>?>(null) }
    LaunchedEffect(e) { list = AppModel.programmes(e) }
    val now = minute()
    Page(e.title, Go::back, cross = true, actions = { TextButton({ Go.back(); AppModel.play(e) }) { Text("Watch", fontSize = 16.sp, fontWeight = FontWeight.SemiBold) } }) { p ->
        val l = list?.filter { it.end > now }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = p) {
            if (l == null) item { Waiting() }
            else {
                if (l.isEmpty()) item { Text("There is no guide for this channel.", Modifier.padding(20.dp), color = Quiet) }
                items(if (Pro.owned) l else l.take(2)) { ProgrammeRow(it, now) }
                if (!Pro.owned && l.size > 2) item {
                    Row(Modifier.padding(16.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Velvet).clickable { Go.to(Spot.Offer()) }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Lock, null, tint = Lark); Text("See the whole day with Pro", Modifier.padding(start = 12.dp), fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}
@Composable private fun ProgrammeRow(p: Programme, now: Long) {
    val on = p.start <= now
    Column(Modifier.fillMaxWidth().background(if (on) Panel else Color.Transparent).padding(horizontal = 20.dp, vertical = 11.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        fun day(t: Long) = Calendar.getInstance().run { timeInMillis = t * 1000; get(Calendar.DAY_OF_YEAR) }
        val time = "${clock(p.start)} to ${clock(p.end)}"
        Small(if (on) "On now, until ${clock(p.end)}" else if (day(p.start) == day(now)) time else DateFormat.format("EEEE", Date(p.start * 1000)).toString() + ", " + time, color = if (on) Lark else Quiet)
        Text(p.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        p.text?.let { Small(it, lines = 4) }
    }
}
