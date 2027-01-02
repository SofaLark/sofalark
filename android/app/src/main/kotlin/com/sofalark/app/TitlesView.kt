package com.sofalark.app

import com.sofalark.app.tv.byRemote
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.tv.onTV
import com.sofalark.app.tv.spot
import com.sofalark.core.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.text.Collator
import java.util.Locale

internal val orders = listOf("source" to "As in the source", "new" to "Newest first", "name" to "A to Z", "rating" to "Best rated")
private fun LazyGridScope.wide(key: String, content: @Composable () -> Unit) = item(key, { GridItemSpan(maxLineSpan) }) { content() }
private val cells = GridCells.Adaptive(104.dp)

private fun yearOf(e: Entry): Int? = e.year?.take(4)?.toIntOrNull()

/** The release-year buckets offered when browsing a platform. Raise [floor] over time to drop old years;
 *  new years appear on their own as the clock moves forward. */
object RecentYears {
    const val floor = 2020
    fun list(now: Int = java.util.Calendar.getInstance().get(java.util.Calendar.YEAR)): List<Int> =
        if (now < floor) emptyList() else (now downTo floor).toList()
}

/** A row of release years (newest first) with an "All" reset, shown while a platform is chosen. */
@Composable private fun YearPick(year: Int?, years: List<Int>, choose: (Int?) -> Unit) {
    LazyRow(contentPadding = PaddingValues(horizontal = 12.dp)) {
        item { YearWord("All", year == null) { choose(null) } }
        items(years, { it }) { y -> YearWord(y.toString(), year == y) { choose(if (year == y) null else y) } }
    }
}
@Composable private fun YearWord(name: String, on: Boolean, tap: () -> Unit) = TextButton(tap, Modifier.semantics { selected = on }, contentPadding = PaddingValues(horizontal = 9.dp)) {
    Text(name, color = if (on) Lark else Quiet, fontSize = 15.sp, fontWeight = if (on) FontWeight.Bold else FontWeight.Normal, maxLines = 1)
}

/** Sorting tens of thousands of names takes a moment: the old list stays until the new one is there. */
@Composable internal fun sorted(kind: Kind, group: String, order: String, year: Int?): List<Entry> {
    val s = AppModel.shelves; var titles by remember { mutableStateOf<List<Entry>>(emptyList()) }
    LaunchedEffect(s, group, order, year) {
        titles = withContext(Dispatchers.Default) {
            val all = s.titles(group) ?: s.all(kind)
            val l = if (year == null) all else all.filter { yearOf(it) == year }
            when (order) {
                "name" -> Collator.getInstance().let { c -> l.map { it to c.getCollationKey(it.title) }.sortedBy { it.second }.map { it.first } }
                "new" -> l.sortedByDescending { it.added ?: 0 }
                "rating" -> l.sortedByDescending { it.rating ?: 0.0 }
                else -> l
            }.distinctBy { it.id }
        }
    }
    return titles
}

@Composable fun PosterView(kind: Kind) {
    val s = AppModel.shelves; val movies = kind == Kind.MOVIE
    var group by keptChoice("group.${kind.word}", ""); var order by keptChoice("order.${kind.word}", "source")
    var year by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(group) { year = null }
    val onPlatform = (s.platforms[kind] ?: emptyList()).any { it.id == Shelves.parts(group).first }
    val years = remember(s, group, onPlatform) {
        if (!onPlatform) emptyList() else (s.titles(group) ?: emptyList()).mapNotNull { yearOf(it) }.toSet().let { have -> RecentYears.list().filter { it in have } }
    }
    val titles = sorted(kind, group, order, year)
    Column {
        Header(if (movies) "Movies" else "Series")
        Refreshable {
            if (s.groups[kind].isNullOrEmpty()) LazyColumn(Modifier.fillMaxSize()) {
                item { if (AppModel.loading) Waiting() else EmptyPlace(if (movies) "No movies" else "No series", AppModel.problem ?: "This source has no ${if (movies) "movies" else "series"}.") }
            } else LazyVerticalGrid(cells, Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                wide("pick") { Column(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                        GroupPick(kind, if (movies) "All movies" else "All series", group) { group = it }
                        Box {
                            var open by remember { mutableStateOf(false) }
                            IconButton({ open = true }) { Icon(Icons.AutoMirrored.Rounded.Sort, "Order", tint = Lark) }
                            DropdownMenu(open, { open = false }, containerColor = Panel) {
                                for ((id, name) in orders) DropdownMenuItem({ Text(name) }, { order = id; open = false }, trailingIcon = { if (id == order) Icon(Icons.Rounded.Check, "Chosen", tint = Lark) })
                            }
                        }
                    }
                    QuickGroups(kind, group) { group = it }
                    InsidePlatform(group) { group = it }
                    if (onPlatform && years.isNotEmpty()) YearPick(year, years) { year = it }
                } }
                items(titles, { it.id }) { Poster(it, Modifier.padding(horizontal = 6.dp)) }
            }
        }
    }
}

@Composable fun SearchView() {
    var typed by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf<List<Entry>?>(null) }
    var people by remember { mutableStateOf<List<Person>>(emptyList()) }
    var chosen by rememberSaveable { mutableStateOf<String?>(null) } // the name of a person
    val s = AppModel.shelves; val now = minute()
    LaunchedEffect(typed, s) {
        if (typed.isBlank()) { found = null; people = emptyList(); return@LaunchedEffect }
        if (found != null) delay(200)
        val t = typed
        val (f, p) = withContext(Dispatchers.Default) { s.search.find(t, 90) to s.people.find(t, PeopleFile.kept(t)) }
        found = f; people = p
        // The names of who is in the films come from the website, a small piece at a time.
        if (s.people.hasNumbers && PeopleFile.wanted(t)) { delay(300); people = withContext(Dispatchers.IO) { PeopleFile.fetch(t)?.let { s.people.find(t, it) } } ?: p }
    }
    Column {
        Header("Search")
        OutlinedTextField(typed, { typed = it; chosen = null }, Modifier.byRemote().fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp), placeholder = { Text("Titles, channels, actors") }, singleLine = true, shape = CircleShape,
            leadingIcon = { Icon(Icons.Rounded.Search, null) }, trailingIcon = { if (typed.isNotEmpty()) IconButton({ typed = ""; chosen = null }) { Icon(Icons.Rounded.Close, "Clear") } })
        val f = found
        LazyVerticalGrid(cells, Modifier.fillMaxSize().imePadding(), contentPadding = PaddingValues(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            if (f == null) wide("empty") { if (typed.isBlank()) EmptyPlace("Looking for something?", "Search channels, movies and series by any word in the title, or by who is in them.") }
            else {
                // Nothing is called that: then it is the person that was meant.
                val person = people.firstOrNull { it.name == chosen } ?: if (f.isEmpty()) people.firstOrNull() else null
                if (people.isNotEmpty()) wide("people") { Shelf("Actors") { items(people, { it.name }) { p -> PersonChip(p, p === person) { chosen = if (p === person) null else p.name } } } }
                if (person != null) {
                    wide("with") { Text("With ${person.name}", Modifier.padding(horizontal = 16.dp).semantics { heading() }, fontSize = 20.sp, fontWeight = FontWeight.Bold) }
                    items(person.entries, { it.id }) { Poster(it, Modifier.padding(horizontal = 6.dp)) }
                } else {
                    val live = f.filter { it.kind == Kind.LIVE }; val rest = f.filter { it.kind != Kind.LIVE }
                    if (f.isEmpty()) wide("nothing") { EmptyPlace("Nothing found", "No title or actor in ${AppModel.current?.name ?: "this source"} has “$typed” in it.") }
                    if (live.isNotEmpty()) wide("live") { Shelf("Channels") { items(live, { it.id }) { ChannelCard(it, now, live) } } }
                    items(rest, { it.id }) { Poster(it, Modifier.padding(horizontal = 6.dp)) }
                }
            }
        }
    }
}
@Composable private fun PersonChip(p: Person, on: Boolean, tap: () -> Unit) =
    Row(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(if (on) Lark else Panel).clickable(onClick = tap).padding(horizontal = 15.dp).semantics(mergeDescendants = true) { selected = on },
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(p.name, color = if (on) Night else androidx.compose.ui.graphics.Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        Text("${p.entries.size}", color = if (on) Night else Quiet, fontSize = 13.sp)
    }

internal fun length(s: Double): String { val m = (s / 60).toInt(); return if (m >= 60) "${m / 60} h ${m % 60} min" else "$m min" }
fun timer(s: Double): String { val t = s.toLong(); return if (t >= 3600) String.format(Locale.ENGLISH, "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) else String.format(Locale.ENGLISH, "%d:%02d", t / 60, t % 60) }

/** Where somebody is in a series: the episode they were in, or the one after it. */
internal fun lastEpisode(e: Entry, d: Details): Episode? {
    val m = AppModel; val w = m.history.watched.firstOrNull { it.source == m.current?.id && it.entry.id == e.id }; val here = d.episodes.firstOrNull { it.id == w?.episode?.id } ?: return null
    return if (w!!.share >= 0.95) d.after(here).firstOrNull() ?: here else here
}

@Composable fun DetailView(e: Entry) {
    if (onTV) { com.sofalark.app.tv.TvDetail(e); return }
    val m = AppModel; val id = m.current?.id ?: ""
    var details by remember { mutableStateOf<Details?>(null) }; var silent by remember { mutableStateOf(false) }; var tries by remember { mutableIntStateOf(0) }
    var season by rememberSaveable { mutableIntStateOf(-1) }
    fun last(d: Details) = lastEpisode(e, d)
    LaunchedEffect(e, tries) { silent = false; val d = m.details(e); details = d; silent = d == null; if (d != null && season < 0) season = last(d)?.season ?: d.seasons.firstOrNull() ?: 1 }
    val d = details; val on = m.isFavourite(e)
    Page("", Go::back, actions = { IconButton({ m.toggleFavourite(e) }) { Icon(if (on) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder, if (on) "Remove from favourites" else "Add to favourites") } }, bottom = { com.sofalark.app.cast.OnTV(low = true) }) { p ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = p.calculateTopPadding(), bottom = p.calculateBottomPadding() + 20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item("top") { Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Picture(e.art, e.title, Modifier.size(124.dp, 186.dp), corner = 10.dp)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(e.title, fontSize = 23.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold)
                    val facts = listOfNotNull(e.year ?: d?.year, d?.seconds?.let(::length), (e.rating ?: d?.rating)?.let { "rated " + String.format(Locale.ENGLISH, "%.1f", it) })
                    if (facts.isNotEmpty()) Text(facts.joinToString(", "), color = Quiet, fontSize = 15.sp)
                    d?.genre?.let { Small(it) }
                }
            } }
            item("buttons") { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (e.kind == Kind.MOVIE) {
                    val at = m.history.place(id, e.id); val may = m.mayWatch(e)
                    LarkButton(if (!may) "Watch with Pro" else if (at > 0) "Continue from ${timer(at)}" else "Play", if (may) Icons.Rounded.PlayArrow else Icons.Rounded.Lock) { m.play(e) }
                    m.freeNote(e)?.let { Small(it, modifier = Modifier.fillMaxWidth(), align = TextAlign.Center) }
                    if (at > 0 && may) LarkButton("Start from the beginning", Icons.Rounded.Replay, strong = false) { m.play(e, fromStart = true) }
                } else if (d == null) m.midway(e)?.let { w -> val ep = w.episode!!; if (m.mayWatch(e, ep)) LarkButton("Continue season ${ep.season}, episode ${ep.number}", Icons.Rounded.PlayArrow) { m.resume(w) } }
                else (last(d) ?: d.episodes.firstOrNull())?.let { ep ->
                    if (m.mayWatch(e, ep)) LarkButton("${if (m.history.place(id, ep.id) > 0) "Continue" else "Play"} season ${ep.season}, episode ${ep.number}", Icons.Rounded.PlayArrow) { m.play(e, ep, d) }
                    else LarkButton("Watch with Pro", Icons.Rounded.Lock) { m.play(e, ep, d) }
                    m.freeNote(e, ep)?.let { Small(it, modifier = Modifier.fillMaxWidth(), align = TextAlign.Center) }
                }
            } }
            d?.plot?.let { item("plot") { Text(it, fontSize = 16.sp, lineHeight = 23.sp) } }
            for ((n, t) in listOf("Cast" to d?.cast, "Director" to d?.director)) if (t != null) item(n) { Column { Small(n); Text(t, fontSize = 15.sp) } }
            if (e.kind == Kind.SERIES) {
                if (d == null) item("wait") { if (silent) NoAnswer { tries++ } else Waiting() }
                else {
                    if (d.episodes.isEmpty()) item("none") { Text("No episodes were found for this series.", color = Quiet) }
                    if (d.seasons.size > 1) item("season") { Box {
                        var open by remember { mutableStateOf(false) }
                        fun name(n: Int) = if (n == 0) "Specials" else "Season $n"
                        Row(Modifier.heightIn(min = 46.dp).clip(CircleShape).background(Velvet).clickable { open = true }.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(name(season), fontSize = 15.sp, fontWeight = FontWeight.SemiBold); Icon(Icons.Rounded.KeyboardArrowDown, "Choose a season", Modifier.padding(start = 6.dp).size(20.dp))
                        }
                        DropdownMenu(open, { open = false }, containerColor = Panel) { for (n in d.seasons) DropdownMenuItem({ Text(name(n)) }, { season = n; open = false }, trailingIcon = { if (n == season) Icon(Icons.Rounded.Check, "Chosen", tint = Lark) }) }
                    } }
                    items(d.season(season), { "e" + it.id }) { EpisodeRow(it, m.history.place(id, it.id), m.history.isDone(id, it.id), m.mayWatch(e, it)) { m.play(e, it, d) } }
                }
            }
        }
    }
}

@Composable internal fun NoAnswer(again: () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
    Text("The episodes didn't come through. Your service may be busy.", color = Quiet, fontSize = 15.sp)
    if (onTV) com.sofalark.app.tv.TvButton("Try again", Icons.Rounded.Refresh, tap = again) else LarkButton("Try again", Icons.Rounded.Refresh, strong = false, onClick = again)
}

@Composable private fun EpisodeRow(e: Episode, place: Double, done: Boolean, open: Boolean, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clickable(onClick = tap).padding(vertical = 6.dp).heightIn(min = 44.dp), Arrangement.spacedBy(12.dp)) {
    Text("${e.number}", Modifier.width(30.dp), color = Quiet, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(e.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        val s = e.seconds
        if (place > 0 && s != null) LinearProgressIndicator({ (place / s).toFloat().coerceIn(0f, 1f) }, Modifier.fillMaxWidth().height(3.dp).clip(CircleShape), color = Lark, trackColor = Panel, gapSize = 0.dp, drawStopIndicator = {})
        e.plot?.let { Small(it, lines = 3) }
    }
    Icon(if (!open) Icons.Rounded.Lock else if (done) Icons.Rounded.CheckCircle else Icons.Outlined.PlayCircle, if (!open) "Needs Pro" else if (done) "Seen" else null, tint = if (done || !open) Quiet else Lark)
}
