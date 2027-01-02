package com.sofalark.app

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
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.tv.LocalRow
import com.sofalark.app.tv.onTV
import com.sofalark.app.tv.spot
import com.sofalark.core.Entry
import com.sofalark.core.Group
import com.sofalark.core.History
import com.sofalark.core.Kind
import kotlinx.coroutines.delay

/** Seconds since 1970, once a minute: for what is on now. */
@Composable fun minute(): Long {
    var t by remember { mutableLongStateOf(System.currentTimeMillis() / 1000) }
    LaunchedEffect(Unit) { while (true) { delay(60_000 - System.currentTimeMillis() % 60_000); t = System.currentTimeMillis() / 1000 } }
    return t
}

@Composable fun Header(title: String, more: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 6.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).semantics { heading() }, fontSize = 28.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        more()
        // Everything of the source once more: channels, movies, series and the guide.
        if (AppModel.loading || AppModel.readingGuide) Box(Modifier.size(48.dp).semantics { contentDescription = "Loading the list" }, contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(20.dp), color = Lark, strokeWidth = 2.dp) }
        else if (!onTV) IconButton({ AppModel.refresh() }) { Icon(Icons.Rounded.Refresh, "Refresh the list", tint = Lark) }
        if (!onTV) IconButton({ Go.to(Spot.Settings) }) { Icon(Icons.Rounded.Settings, "Settings", tint = Lark) }
    }

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun Refreshable(content: @Composable BoxScope.() -> Unit) {
    var pulled by remember { mutableStateOf(false) }
    LaunchedEffect(AppModel.loading) { if (!AppModel.loading) pulled = false }
    PullToRefreshBox(pulled && AppModel.loading, { pulled = true; AppModel.refresh() }, Modifier.fillMaxSize(), content = content)
}

@Composable fun HomeView() {
    val m = AppModel; val s = m.shelves
    val watching = m.watching
    // What somebody goes on with is likely opened next.
    val soon = watching.take(3).filter { it.episode != null }.map { it.entry }
    LaunchedEffect(m.loading, soon.map { it.id }) { if (!m.loading) for (e in soon) { delay(400); m.expect(e) } }
    val channels = (m.favourites(Kind.LIVE) + m.recentChannels).distinctBy { it.id }
    val favourites = m.favourites(Kind.MOVIE, Kind.SERIES)
    val now = minute()
    Column {
        Header(Pro.activeProfileName?.let { "Welcome, $it" } ?: m.current?.name ?: "Sofalark") { if (m.sources.size > 1 && !onTV) SourcePick() }
        Refreshable {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(26.dp)) {
                m.problem?.let { item { Problem(it) } }
                if (watching.isNotEmpty()) shelf("Continue watching") { items(watching, { it.id }) { WatchingCard(it) } }
                if (channels.isNotEmpty()) shelf("Your channels") { items(channels, { it.id }) { ChannelCard(it, now, channels) } }
                if (favourites.isNotEmpty()) shelf("Favourites") { posters(favourites) }
                for (g in m.pinned(Kind.LIVE)) shelf(g.name) { val l = some(g); items(l, { it.id }) { ChannelCard(it, now, l) } }
                for (g in m.pinned(Kind.MOVIE)) shelf(g.name + ": movies") { posters(some(g)) }
                for (g in m.pinned(Kind.SERIES)) shelf(g.name + ": series") { posters(some(g)) }
                s.newest[Kind.MOVIE]?.takeIf { it.isNotEmpty() }?.let { shelf("New movies") { posters(it) } }
                s.newest[Kind.SERIES]?.takeIf { it.isNotEmpty() }?.let { shelf("New episodes") { posters(it) } }
                if (s.isEmpty) { if (m.loading) item { Waiting("Loading ${m.current?.name ?: ""}…") } }
                else if (watching.isEmpty() && channels.isEmpty() && favourites.isEmpty() && s.newest[Kind.MOVIE].isNullOrEmpty())
                    item { EmptyPlace("Get comfortable", "What you watch and mark as a favourite shows up here. Start with Live, Movies or Series${if (onTV) "" else " below"}.") }
            }
        }
    }
}

@Composable private fun SourcePick() {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton({ open = true }) { Icon(Icons.Rounded.Layers, "Choose a source", tint = Lark) }
        DropdownMenu(open, { open = false }, containerColor = Panel) {
            for (s in AppModel.sources) DropdownMenuItem({ Text(s.name) }, { open = false; AppModel.select(s) }, trailingIcon = { if (s.id == AppModel.current?.id) Icon(Icons.Rounded.Check, "In use", tint = Lark) })
        }
    }
}

private fun some(g: Group) = AppModel.shelves.byGroup[g.id]?.take(30) ?: emptyList()
private fun LazyListScope.shelf(title: String, content: LazyListScope.() -> Unit) = item(title) { Shelf(title, content) }
private fun LazyListScope.posters(l: List<Entry>) = items(l, { it.id }) { Poster(it, Modifier.width(112.dp)) }

@Composable fun Shelf(title: String, content: LazyListScope.() -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
    Text(title, Modifier.padding(horizontal = 16.dp).semantics { heading() }, fontSize = 20.sp, fontWeight = FontWeight.Bold)
    CompositionLocalProvider(LocalRow provides title) { LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(if (onTV) 16.dp else 12.dp), content = content) }
}

@Composable fun Problem(text: String) = Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(16.dp)) {
    Text(text, fontSize = 15.sp)
    TextButton({ AppModel.refresh() }, contentPadding = PaddingValues(0.dp)) { Text("Try again", fontWeight = FontWeight.SemiBold) }
}

/** What a long press offers. */
@Composable fun FavouriteMenu(e: Entry, open: Boolean, close: () -> Unit) = DropdownMenu(open, close, containerColor = Panel) {
    DropdownMenuItem({ Text(if (AppModel.isFavourite(e)) "Remove from favourites" else "Add to favourites") }, { AppModel.toggleFavourite(e); close() })
}

@OptIn(ExperimentalFoundationApi::class)
@Composable fun Poster(e: Entry, modifier: Modifier = Modifier) {
    var menu by remember { mutableStateOf(false) }
    // On a TV somebody rests on a series before opening it: time to ask for its episodes.
    var on by remember { mutableStateOf(false) }
    if (onTV && e.kind == Kind.SERIES) LaunchedEffect(on) { if (on) { delay(500); AppModel.expect(e) } }
    Column(modifier.spot(e.id).onFocusChanged { on = it.hasFocus }.clip(RoundedCornerShape(8.dp)).combinedClickable(onLongClickLabel = "Favourite", onLongClick = { menu = true }) { Go.to(Spot.Title(e)) }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box {
            Picture(e.art, e.title, Modifier.fillMaxWidth().aspectRatio(2 / 3f))
            if (AppModel.isFavourite(e)) Icon(Icons.Rounded.Favorite, "Favourite", Modifier.align(Alignment.TopEnd).padding(5.dp).background(Night.copy(alpha = .8f), CircleShape).padding(5.dp).size(14.dp), tint = Lark)
            FavouriteMenu(e, menu) { menu = false }
        }
        Text(e.title, fontSize = 13.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium, minLines = 2, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable private fun WatchingCard(w: History.Watched) {
    var menu by remember { mutableStateOf(false) }
    Column(Modifier.spot(w.entry.id).width(208.dp).clip(RoundedCornerShape(10.dp)).combinedClickable(onLongClickLabel = "Remove", onLongClick = { menu = true }) { AppModel.resume(w) }, verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(Modifier.fillMaxWidth().height(117.dp).clip(RoundedCornerShape(10.dp))) {
            Picture(w.episode?.art ?: w.entry.art, w.entry.title, Modifier.fillMaxSize(), corner = 10.dp)
            Icon(Icons.Rounded.PlayCircle, null, Modifier.align(Alignment.Center).size(46.dp), tint = Color.White)
            Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(4.dp).background(Color.Black.copy(alpha = .5f))) { Box(Modifier.fillMaxHeight().fillMaxWidth(w.share.toFloat()).background(Lark)) }
            DropdownMenu(menu, { menu = false }, containerColor = Panel) { DropdownMenuItem({ Text("Remove from this list") }, { menu = false; AppModel.forget(w) }) }
        }
        Text(w.entry.title, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        val left = maxOf(1, ((w.length - w.seconds) / 60).toInt()); val e = w.episode
        Small(if (e == null) "$left min left" else if (w.share >= 0.95) "Next after S${e.season} E${e.number}" else "S${e.season} E${e.number}, $left min left", lines = 1)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable fun ChannelCard(e: Entry, now: Long, among: List<Entry>) {
    var menu by remember { mutableStateOf(false) }
    Column(Modifier.spot(e.id).width(132.dp).clip(RoundedCornerShape(10.dp)).combinedClickable(onLongClickLabel = "Favourite", onLongClick = { menu = true }) { AppModel.play(e, among = among) }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box { Picture(e.art, e.title, Modifier.fillMaxWidth().height(74.dp), fill = false, corner = 10.dp, pad = 10.dp); FavouriteMenu(e, menu) { menu = false } }
        Text(e.title, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Small(AppModel.guide.now(e, now)?.title ?: " ", lines = 1)
    }
}
