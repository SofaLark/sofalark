package com.sofalark.app.tv

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.*
import com.sofalark.core.*
import kotlinx.coroutines.delay
import java.util.Locale

/** One line of the list of groups. Holding OK pins it. */
@OptIn(ExperimentalFoundationApi::class)
@Composable private fun GroupLine(name: String, on: Boolean, modifier: Modifier = Modifier, icon: ImageVector? = null, inset: Boolean = false, hold: (() -> Unit)? = null, tap: () -> Unit) =
    Row(modifier.fillMaxWidth().padding(start = if (inset) 12.dp else 0.dp).clip(RoundedCornerShape(9.dp)).background(if (on) Velvet else Color.Transparent).combinedClickable(onLongClick = hold, onClick = tap).semantics { selected = on }.heightIn(min = 36.dp).padding(horizontal = 11.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.padding(end = 8.dp).size(17.dp), tint = Lark)
        Text(name, fontSize = 14.sp, lineHeight = 17.sp, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium, color = if (on) Lark else Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }

/**
 * The groups of a source at the left: what is pinned, the platforms, then its own groups by country. The remote always comes in at the
 * chosen one. [head]: lines of the screen's own above them.
 */
@Composable fun TvGroups(kind: Kind, chosen: String, enter: FocusRequester, modifier: Modifier = Modifier, head: LazyListScope.(line: @Composable (String, String, ImageVector?) -> Unit) -> Unit = {}, foot: LazyListScope.() -> Unit = {}, choose: (String) -> Unit) {
    val s = AppModel.shelves; val platforms = s.platforms[kind] ?: emptyList(); val groups = s.groups[kind] ?: emptyList(); val pinned = AppModel.pinned(kind)
    val regions = remember(groups) { if (groups.size < 12) emptyList() else Regions.of(groups) }
    val (now, part) = Shelves.parts(chosen)
    var open by remember(regions) { mutableStateOf(regions.filter { r -> r.groups.any { it.id == now } }.map { it.name }.toSet()) }
    val state = rememberLazyListState()
    // The chosen line can be far down and not there yet: then the column itself is entered, at what is in sight.
    var here by remember { mutableStateOf(false) }
    val mine = remember { FocusRequester() }
    @Composable fun line(id: String, name: String, icon: ImageVector? = null, g: Group? = null, inset: Boolean = false) {
        val on = id == chosen || id == now && part == null
        if (on) DisposableEffect(id) { here = true; onDispose { here = false } }
        GroupLine(name, on, if (on) Modifier.focusRequester(mine) else Modifier, icon, inset, g?.let { x -> { AppModel.togglePin(x); say(if (AppModel.isPinned(x)) "${x.name} is pinned to the top" else "${x.name} is no longer pinned") } }) { choose(id) }
    }
    LazyColumn(modifier.fillMaxHeight().focusRequester(enter).focusProperties { onEnter = { if (here) mine.requestFocus() } }.focusGroup(), state, contentPadding = PaddingValues(start = 12.dp, end = 8.dp, top = 6.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        head { id, name, icon -> line(id, name, icon) }
        fun title(t: String) = item("title $t") { Text(t, Modifier.padding(start = 11.dp, top = 12.dp, bottom = 3.dp).semantics { heading() }, color = Quiet, fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
        @Composable fun inside(g: Group) { if (g.id == now) for (x in s.inside[g.id]?.takeIf { it.size > 1 } ?: emptyList()) line(g.id + "|" + x.id, x.name, inset = true) }
        if (pinned.isNotEmpty()) { title("Pinned"); items(pinned, { "pin " + it.id }) { g -> Column { line(g.id, g.name, Icons.Rounded.PushPin, g); inside(g) } } }
        val rest = platforms.filter { it !in pinned }
        if (rest.isNotEmpty()) { title("Platforms"); items(rest, { it.id }) { g -> Column(verticalArrangement = Arrangement.spacedBy(2.dp)) { line(g.id, g.name, g = g); inside(g) } } }
        if (groups.isNotEmpty()) title("Groups")
        if (regions.isEmpty()) items(groups.filter { it !in pinned }, { it.id }) { g -> line(g.id, g.name, g = g) }
        else for (r in regions) {
            val wide = r.name in open
            item("region " + r.name) { GroupLine("${r.name}  (${r.groups.size})", false, icon = if (wide) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore) { open = if (wide) open - r.name else open + r.name } }
            if (wide) items(r.groups, { it.id }) { g -> line(g.id, g.name, g = g, inset = true) }
        }
        foot()
    }
}
@Composable fun FootLine(name: String, icon: ImageVector, tap: () -> Unit) = GroupLine(name, false, icon = icon, tap = tap)

fun say(t: String) = android.widget.Toast.makeText(app, t, android.widget.Toast.LENGTH_SHORT).show()

@Composable fun TvPosters(kind: Kind) {
    val s = AppModel.shelves; val movies = kind == Kind.MOVIE; val all = if (movies) "All movies" else "All series"
    var group by keptChoice("group.${kind.word}", ""); var order by keptChoice("order.${kind.word}", "source")
    var year by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(group) { year = null }
    val onPlatform = (s.platforms[kind] ?: emptyList()).any { it.id == Shelves.parts(group).first }
    val years = remember(s, group, onPlatform) {
        if (!onPlatform) emptyList() else (s.titles(group) ?: emptyList()).mapNotNull { it.year?.take(4)?.toIntOrNull() }.toSet().let { have -> RecentYears.list().filter { it in have } }
    }
    val titles = sorted(kind, group, order, year); val side = remember { FocusRequester() }; val grid = rememberLazyGridState()
    if (s.groups[kind].isNullOrEmpty()) { if (AppModel.loading) Waiting() else EmptyPlace(if (movies) "No movies" else "No series", AppModel.problem ?: "This source has no ${if (movies) "movies" else "series"}."); return }
    val first = remember { FocusRequester() }; var jump by remember { mutableIntStateOf(0) }
    LaunchedEffect(jump, titles) { if (jump > 0) { grid.scrollToItem(0) } }
    Row(Modifier.fillMaxSize()) {
        TvGroups(kind, group, side, Modifier.width(212.dp), head = { line ->
            item("order") { val i = orders.indexOfFirst { it.first == order }.coerceAtLeast(0); FootLine(orders[i].second, Icons.AutoMirrored.Rounded.Sort) { order = orders[(i + 1) % orders.size].first; jump++ } }
            if (onPlatform && years.isNotEmpty()) item("year") {
                val opts = listOf<Int?>(null) + years; val i = opts.indexOf(year).coerceAtLeast(0)
                FootLine("Year: " + (year?.toString() ?: "All"), Icons.Rounded.DateRange) { year = opts[(i + 1) % opts.size]; jump++ }
            }
            item("all") { line("", all, null) }
        }) { group = it; jump++ }
        Column(Modifier.weight(1f)) {
            val (g, part) = Shelves.parts(group)
            val name = ((s.platforms[kind] ?: emptyList()) + (s.groups[kind] ?: emptyList())).firstOrNull { it.id == g }?.name ?: all
            Row(Modifier.padding(start = 10.dp, bottom = 6.dp), verticalAlignment = Alignment.Bottom) {
                Text(name + (part?.let { p -> s.groups[kind]?.firstOrNull { it.id == p }?.let { ": " + it.name } } ?: ""), fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Small("${titles.size}", modifier = Modifier.padding(start = 10.dp, bottom = 3.dp))
            }
            Entered(kind.word, ready = titles.isNotEmpty()) {
                LazyVerticalGrid(GridCells.Adaptive(108.dp), Modifier.fillMaxSize().focusRequester(first).focusProperties { onExit = { if (requestedFocusDirection == androidx.compose.ui.focus.FocusDirection.Left) side.requestFocus() } }.focusGroup(), grid,
                    contentPadding = PaddingValues(start = 4.dp, end = 18.dp, top = 6.dp, bottom = 30.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(titles, { it.id }) { Poster(it, Modifier.padding(horizontal = 6.dp)) }
                }
            }
        }
    }
}

@Composable internal fun TvButton(text: String, icon: ImageVector, strong: Boolean = false, modifier: Modifier = Modifier, tap: () -> Unit) =
    Row(modifier.clip(CircleShape).background(if (strong) Lark else Velvet).clickable(onClick = tap).heightIn(min = 44.dp).padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.padding(end = 7.dp).size(21.dp), tint = if (strong) Night else Color.White)
        Text(text, color = if (strong) Night else Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }

@Composable fun TvDetail(e: Entry) {
    val m = AppModel; val id = m.current?.id ?: ""
    var details by remember { mutableStateOf<Details?>(null) }; var silent by remember { mutableStateOf(false) }; var tries by remember { mutableIntStateOf(0) }; var season by rememberSaveable { mutableIntStateOf(-1) }
    LaunchedEffect(e, tries) { silent = false; val d = m.details(e); details = d; silent = d == null; if (d != null && season < 0) season = lastEpisode(e, d)?.season ?: d.seasons.firstOrNull() ?: 1 }
    val d = details; val series = e.kind == Kind.SERIES; val on = m.isFavourite(e)
    Row(Modifier.fillMaxSize().padding(start = 40.dp, end = 30.dp, top = 30.dp), horizontalArrangement = Arrangement.spacedBy(26.dp)) {
        Picture(e.art, e.title, Modifier.width(if (series) 150.dp else 230.dp).aspectRatio(2 / 3f), corner = 12.dp)
        LazyColumn(Modifier.weight(1f).fillMaxHeight(), contentPadding = PaddingValues(start = 6.dp, end = 6.dp, top = 6.dp, bottom = 30.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item("title") { Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(e.title, fontSize = 30.sp, lineHeight = 35.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val facts = listOfNotNull(e.year ?: d?.year, d?.seconds?.let(::length), (e.rating ?: d?.rating)?.let { "rated " + String.format(Locale.ENGLISH, "%.1f", it) }, d?.genre)
                if (facts.isNotEmpty()) Text(facts.joinToString(", "), color = Quiet, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } }
            item("buttons") { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val known = if (series && d == null) m.midway(e) else null; val ep = if (series) d?.let { lastEpisode(e, it) ?: it.episodes.firstOrNull() } ?: known?.episode else null
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    if (!series) {
                        val at = m.history.place(id, e.id); val may = m.mayWatch(e)
                        TvButton(if (!may) "Watch with Pro" else if (at > 0) "Continue from ${timer(at)}" else "Play", if (may) Icons.Rounded.PlayArrow else Icons.Rounded.Lock, true) { m.play(e) }
                        if (at > 0 && may) TvButton("From the beginning", Icons.Rounded.Replay) { m.play(e, fromStart = true) }
                    } else if (ep != null) { val may = m.mayWatch(e, ep)
                        TvButton(if (!may) "Watch with Pro" else "${if (m.history.place(id, ep.id) > 0) "Continue" else "Play"} S${ep.season} E${ep.number}", if (may) Icons.Rounded.PlayArrow else Icons.Rounded.Lock, true) { if (d != null) m.play(e, ep, d) else known?.let(m::resume) }
                    }
                    if (!series || d != null) TvButton(if (on) "In favourites" else "Favourite", if (on) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder) { m.toggleFavourite(e) }
                }
                m.freeNote(e, ep)?.let { Small(it) }
            } }
            d?.plot?.let { item("plot") { Text(it, fontSize = 15.sp, lineHeight = 21.sp, maxLines = if (series) 3 else 8, overflow = TextOverflow.Ellipsis) } }
            for ((n, t) in listOf("With" to d?.cast, "By" to d?.director)) if (t != null) item(n) { Text("$n $t", color = Quiet, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            if (series) {
                if (d == null) item("wait") { if (silent) NoAnswer { tries++ } else Waiting() }
                else {
                    if (d.episodes.isEmpty()) item("none") { Text("No episodes were found for this series.", color = Quiet) }
                    if (d.seasons.size > 1) item("seasons") { LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(6.dp)) { items(d.seasons) { n -> Jump(if (n == 0) "Specials" else "Season $n", n == season) { season = n } } } }
                    items(d.season(season), { "e" + it.id }) { x -> EpisodeLine(x, m.history.place(id, x.id), m.history.isDone(id, x.id), m.mayWatch(e, x)) { m.play(e, x, d) } }
                }
            }
        }
    }
}
@Composable private fun EpisodeLine(e: Episode, place: Double, done: Boolean, open: Boolean, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Panel).clickable(onClick = tap).padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
    Text("${e.number}", Modifier.width(26.dp), color = Lark, fontSize = 17.sp, fontWeight = FontWeight.Bold)
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(e.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        e.plot?.let { Small(it, lines = 2) }
        val s = e.seconds
        if (place > 0 && s != null) LinearProgressIndicator({ (place / s).toFloat().coerceIn(0f, 1f) }, Modifier.fillMaxWidth().height(3.dp).clip(CircleShape), color = Lark, trackColor = Night, gapSize = 0.dp, drawStopIndicator = {})
    }
    Icon(if (!open) Icons.Rounded.Lock else if (done) Icons.Rounded.CheckCircle else Icons.Rounded.PlayArrow, if (!open) "Needs Pro" else if (done) "Seen" else null, tint = if (done || !open) Quiet else Lark)
}
