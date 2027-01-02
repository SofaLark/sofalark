package com.sofalark.app

import com.sofalark.app.tv.byRemote
import com.sofalark.app.tv.readable
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.AccountState
import com.sofalark.core.FreeTitles
import com.sofalark.core.Kind
import com.sofalark.core.Login

object Links {
    const val PRIVACY = "https://sofalark.com/privacy"
    const val SUPPORT = "https://sofalark.com/support"
    fun open(a: String) { if (com.sofalark.app.tv.onTV) { com.sofalark.app.tv.say(a.removePrefix("https://")); return }; try { app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(a)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (e: android.content.ActivityNotFoundException) { } }
}

@Composable internal fun Section(title: String? = null, note: String? = null, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
    if (title != null) Text(title, Modifier.padding(start = 4.dp, bottom = 6.dp).semantics { heading() }, color = Quiet, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Panel), content = content)
    if (note != null) Small(note, modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 6.dp))
}
@Composable internal fun Line(text: String, icon: ImageVector? = null, end: String? = null, color: Color = Color.White, arrow: Boolean = false, tap: (() -> Unit)? = null) =
    Row(Modifier.fillMaxWidth().then(if (tap != null) Modifier.clickable(onClick = tap) else Modifier).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.padding(end = 14.dp), tint = Lark)
        Text(text, Modifier.weight(1f), fontSize = 16.sp, color = color)
        if (end != null) Small(end)
        if (arrow) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Quiet)
    }

@Composable fun SettingsView() {
    var ask by remember { mutableStateOf(false) }
    val m = AppModel
    Page("Settings", Go::back) { p ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p)) {
            Section("Sources") {
                for (s in m.sources) Line(s.name, end = if (s.id == m.current?.id) "In use" else null, arrow = true) { Go.to(Spot.OneSource(s.id)) }
                Line("Add a source", Icons.Rounded.Add) { if (Pro.owned || m.sources.all { it.place == com.sofalark.core.Place.Demo }) Go.to(Spot.Add) else Go.to(Spot.Offer()) }
            }
            Section {
                val s = Pro.signIn
                if (s != null) Line(if (!Pro.owned) "Pro isn't on for this device" else if (s.standing == AccountState.Standing.NOPRO) "Pro is on" else if (s.plan != null) "Pro, shared with you" else "Pro, on ${s.used} of ${s.limit} devices",
                    if (Pro.owned) Icons.Rounded.Favorite else Icons.Rounded.Warning, arrow = true) { Go.to(Spot.Devices) }
                else if (Pro.canShare) Line("Pro is on", Icons.Rounded.Favorite, end = "Share", arrow = true) { Go.to(Spot.Devices) }
                else if (Pro.owned) Line("Pro is on", Icons.Rounded.Favorite)
                if (Pro.mayAddScreens) Line("Add additional screens", Icons.Rounded.AddToQueue, arrow = true) { Go.to(Spot.Screens) }
                if (!Pro.owned && !Pro.askDevices) Line("Get Sofalark Pro", Icons.Rounded.AutoAwesome) { Go.to(Spot.Offer()) }
            }
            if (BuildConfig.TRIAL) Section(note = "This switch is only in the test app.") {
                Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) { Text("Try Pro", Modifier.weight(1f), fontSize = 16.sp); Switch(Pro.bought, Pro::tryOut) }
            }
            Section(note = "How much of a video is ready ahead. A bigger buffer helps when playback keeps stopping, but takes a little longer to start. It counts from the next thing you play.") {
                Box {
                    var open by remember { mutableStateOf(false) }
                    Line("Buffer size", Icons.Rounded.Speed, end = com.sofalark.app.player.Buffer.chosen.word) { open = true }
                    DropdownMenu(open, { open = false }, containerColor = Velvet) {
                        for (b in com.sofalark.app.player.Buffer.entries) DropdownMenuItem({ Text(b.word) }, { com.sofalark.app.player.Buffer.chosen = b; open = false }, trailingIcon = { if (b == com.sofalark.app.player.Buffer.chosen) Icon(Icons.Rounded.Check, "Chosen", tint = Lark) })
                    }
                }
            }
            Section(note = "The sound that plays first when a video has more than one.") {
                Box {
                    var open by remember { mutableStateOf(false) }
                    Line("Sound", Icons.Rounded.RecordVoiceOver, end = com.sofalark.app.player.Sound.chosen.word) { open = true }
                    DropdownMenu(open, { open = false }, containerColor = Velvet) {
                        for (b in com.sofalark.app.player.Sound.entries) DropdownMenuItem({ Text(b.word) }, { com.sofalark.app.player.Sound.chosen = b; open = false }, trailingIcon = { if (b == com.sofalark.app.player.Sound.chosen) Icon(Icons.Rounded.Check, "Chosen", tint = Lark) })
                    }
                }
            }
            if (com.sofalark.app.tv.onTV) Section { var open by remember { mutableStateOf(false) }; val size = com.sofalark.app.tv.Scale.chosen
                Box { Line("Size of text and pictures", Icons.Rounded.FormatSize, end = size.word) { open = true }
                    DropdownMenu(open, { open = false }, containerColor = Velvet) { for (z in com.sofalark.app.tv.Scale.entries) DropdownMenuItem({ Text(z.word) }, { com.sofalark.app.tv.Scale.chosen = z; open = false }, trailingIcon = { if (z == size) Icon(Icons.Rounded.Check, "Chosen", tint = Lark) }) } } }
            if (com.sofalark.app.tv.onTV) m.current?.let { Section { Line(if (m.loading) "Loading…" else "Load channels and movies again", Icons.Rounded.Refresh) { if (!m.loading) m.refresh() } } }
            if (Pro.canSync) Section(note = "Each profile keeps its own favourites and continue-watching, synced across your devices.") {
                Line(if (Pro.profile == null) "Choose who's watching" else "Profiles", Icons.Rounded.People, arrow = true) { Go.to(Spot.Profiles) }
            }
            Section { Line("Show or hide groups", Icons.Rounded.Checklist, arrow = true) { Go.to(Spot.Groups) } }
            Section(note = "Locked groups disappear from lists, search and Home until the code is typed in.") {
                Line("Lock groups with a code", Icons.Rounded.Lock) { if (Pro.owned || m.hasLocks) Go.to(Spot.Lock) else Go.to(Spot.Offer()) }
                if (m.hasLocks) Line(if (m.unlocked) "Hide locked groups again" else "Show locked groups", if (m.unlocked) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility) { if (m.unlocked) m.showLocked(false) else ask = true }
            }
            Section {
                Line("Help and contact") { Links.open(Links.SUPPORT) }
                Line("Privacy") { Links.open(Links.PRIVACY) }
                Line("About", arrow = true) { Go.to(Spot.About) }
            }
        }
    }
    if (ask) AlertDialog({ ask = false }, {}, containerColor = Panel, text = { CodeField("Type your code") { c -> (c == Secrets.get("lock")).also { if (it) { m.showLocked(true); ask = false } } } })
}

@Composable fun SourceView(id: String) {
    val s = AppModel.sources.firstOrNull { it.id == id }
    if (s == null) { LaunchedEffect(Unit) { Go.close(Spot.OneSource(id)) }; return }
    var name by remember { mutableStateOf(s.name) }; var guide by remember { mutableStateOf(s.guide ?: "") }; var backup by remember { mutableStateOf(s.backup ?: "") }; var sure by remember { mutableStateOf(false) }
    val save by rememberUpdatedState {
        AppModel.sources.firstOrNull { it.id == id }?.let { now -> // else: removed
            val n = name.trim(); val g = guide.trim()
            if (n.isNotEmpty() && n != now.name) AppModel.rename(now, n)
            val b = Login.base(backup)
            if (now.place is com.sofalark.core.Place.Service && b != now.backup && (b != null || backup.isBlank())) AppModel.setBackup(now, b)
            if (g != (now.guide ?: "") && (g.isEmpty() || Login.host(g) != null)) AppModel.setGuide(now, g.ifEmpty { null })
        }
    }
    DisposableEffect(Unit) { onDispose { save() } }
    Page(s.name, Go::back) { p ->
        Column(Modifier.fillMaxSize().padding(p).consumeWindowInsets(p).imePadding().verticalScroll(rememberScrollState())) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Field("Name", name, { name = it })
                Field("Link to a TV guide (optional)", guide, { guide = it }, KeyboardType.Uri)
                Small("An XMLTV link, for sources that come without a guide.")
                if (s.place is com.sofalark.core.Place.Service) {
                    Field("Backup server (optional)", backup, { backup = it }, KeyboardType.Uri)
                    Small("A second address for the same account. Sofalark moves to it when the first one doesn't answer or a video stands still, and goes on from the same place.")
                }
            }
            Section {
                if (AppModel.current?.id != id) Line("Use this source", Icons.Rounded.Check) { AppModel.select(s); Go.back() }
                else Line(if (AppModel.loading) "Loading…" else "Load again", Icons.Rounded.Refresh) { save(); if (!AppModel.loading) AppModel.refresh() }
            }
            Section { Line("Remove this source", color = Beak) { sure = true } }
        }
    }
    if (sure) AlertDialog({ sure = false }, { TextButton({ sure = false; AppModel.remove(s); if (AppModel.sources.isEmpty()) Go.stack.clear() }) { Text("Remove", color = Beak) } }, containerColor = Panel,
        dismissButton = { TextButton({ sure = false }) { Text("Cancel") } }, title = { Text("Remove ${s.name}?") }, text = { Text("Its favourites and places in films go too.") })
}

// MARK: lock

@Composable fun CodeField(title: String, done: (String) -> Boolean) {
    var typed by remember(title) { mutableStateOf("") }; var wrong by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(title) { focus.requestFocus() }
    Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        OutlinedTextField(typed, { t ->
            typed = t.filter { it in '0'..'9' }.take(4)
            if (typed.length == 4) { val c = typed; typed = ""; wrong = !done(c) } else if (typed.isNotEmpty()) wrong = false
        }, Modifier.byRemote().width(180.dp).focusRequester(focus), label = { Text("4 digits") }, singleLine = true, textStyle = TextStyle(fontSize = 26.sp, textAlign = TextAlign.Center, letterSpacing = 6.sp),
            visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
        Small(if (wrong) "That's not the code." else " ", color = Beak)
    }
}

@Composable fun LockView() {
    var first by remember { mutableStateOf<String?>(null) }; var open by remember { mutableStateOf(false) }; var typed by remember { mutableStateOf("") }
    Page("Locked groups", Go::back) { p ->
        Column(Modifier.fillMaxSize().padding(p)) {
            if (open) {
                OutlinedTextField(typed, { typed = it }, Modifier.byRemote().fillMaxWidth().padding(16.dp, 4.dp), placeholder = { Text("Find a group") }, singleLine = true, shape = CircleShape)
                LazyColumn(Modifier.weight(1f)) { items(AppModel.allGroups.filter { it.name.contains(typed, true) }, { it.id }) { g ->
                    val on = AppModel.isLocked(g)
                    Row(Modifier.fillMaxWidth().clickable { AppModel.toggleLock(g) }.padding(horizontal = 20.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) { Text(g.name, fontSize = 16.sp); Small(when (g.kind) { Kind.LIVE -> "Live"; Kind.MOVIE -> "Movies"; Kind.SERIES -> "Series" }) }
                        Icon(if (on) Icons.Rounded.Lock else Icons.Rounded.LockOpen, if (on) "Locked" else "Open", tint = if (on) Lark else Quiet)
                    }
                } }
            } else if (remember { Secrets.get("lock") } != null) CodeField("Type your code") { c -> (c == Secrets.get("lock")).also { open = it } }
            else if (first == null) CodeField("Choose a 4-digit code. If you forget it, remove the source and add it again.") { first = it; true }
            else CodeField("Type it once more") { c -> if (c != first) { first = null; false } else Secrets.set("lock", c).also { open = it } }
        }
    }
}

// MARK: Pro, about

private val parts = listOf(
    Triple(Icons.Rounded.Movie, "Every movie and series", "Without Pro: ${FreeTitles.MOVIES} movies and ${FreeTitles.EPISODES} episodes. Live channels are always free."),
    Triple(Icons.Rounded.Layers, "As many sources as you like", "Home, cabin, family: switch between them any time."),
    Triple(Icons.Rounded.CalendarMonth, "The whole TV guide", "All channels side by side, for the next two days."),
    Triple(Icons.Rounded.PictureInPictureAlt, "Small window", "Keep watching while you use other apps."),
    Triple(Icons.Rounded.Lock, "Locked groups", "Hide what isn't for everyone behind a code."))

@Composable fun ProOffer(reason: String?) {
    val a = LocalActivity.current
    // A TV stick without a store that sells it: Pro comes from signing in there.
    val shop = !com.sofalark.app.tv.onTV || Pro.price != null
    LaunchedEffect(Unit) { Pro.message = null; Pro.load() }
    // Nobody is sent here with Pro on. It can come on meanwhile, also from the list of devices that takes this page's place.
    LaunchedEffect(Pro.owned) { if (Pro.owned) Go.close(Spot.Offer(reason)) }
    val tv = com.sofalark.app.tv.onTV
    Page("", Go::back, cross = true, bottom = { if (!tv) Box(Modifier.background(Night).navigationBarsPadding().padding(horizontal = 24.dp, vertical = 12.dp)) { LarkButton(Pro.price?.let { "Get Pro for $it" } ?: "Get Pro", busy = Pro.busy) { a?.let(Pro::buy) } } }) { p ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p).padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(if (tv) 14.dp else 18.dp)) {
            if (!tv) Image(painterResource(R.drawable.lark), null, Modifier.size(140.dp).align(Alignment.CenterHorizontally))
            Text("Sofalark Pro", fontSize = 32.sp, fontWeight = FontWeight.ExtraBold)
            Text(if (shop) "Pay once and keep it. No subscription. Use it on up to 5 devices at a time, Android and iPhone, and add more later if you need them." else "Have Pro on a phone, or does somebody share it with you? Sign in here with the same email. This device takes one of the 5 places.", color = Quiet, fontSize = 16.sp)
            // On a TV everything that can be pressed comes first and in one row: what lies below a bar at the bottom can't be reached with a remote.
            if (tv) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (shop) com.sofalark.app.tv.TvButton(if (Pro.busy) "One moment…" else "Get Pro for ${Pro.price}", Icons.Rounded.AutoAwesome, true) { a?.let(Pro::buy) }
                    if (Pro.signIn == null) com.sofalark.app.tv.TvButton("I have Pro: sign in", Icons.Rounded.Person, !shop) { Pro.toSignIn() }
                    if (shop) com.sofalark.app.tv.TvButton("Restore", Icons.Rounded.Refresh) { if (!Pro.busy) { Pro.message = null; Pro.refresh(loud = true) } }
                }
                if (shop && Pro.signIn == null) Small("Sign in when someone shares Pro with you, or when you bought it on a phone or tablet.")
            }
            reason?.let { Text(it, color = Lark, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }
            for ((i, t, s) in if (tv) parts.map { if (it.second == "Small window") Triple(Icons.Rounded.VerticalSplit, "Dual screen", "Two channels, movies or episodes at once.") else it } else parts) Row(Modifier.readable().semantics(mergeDescendants = true) {}) {
                Icon(i, null, Modifier.padding(end = 16.dp, top = 2.dp), tint = Lark)
                Column { Text(t, fontSize = 17.sp, fontWeight = FontWeight.SemiBold); Text(s, color = Quiet, fontSize = 15.sp) }
            }
            val i = Pro.signIn
            if (i?.invite != null) Invited(i.invite!!)
            else if (i?.standing == AccountState.Standing.NOPRO) Text("You're signed in as ${i.email}, and there is no Pro with this email yet. You can get it here, or ask someone who has it to add your email.", color = Lark, fontSize = 15.sp)
            Pro.message?.let { Text(it, color = Lark, fontSize = 15.sp) }
            if (!tv) TextButton({ Pro.message = null; Pro.refresh(loud = true) }, Modifier.align(Alignment.CenterHorizontally), enabled = !Pro.busy) { Text("Restore purchase", fontSize = 16.sp) }
            if (!tv && Pro.signIn == null) Column(Modifier.align(Alignment.CenterHorizontally), horizontalAlignment = Alignment.CenterHorizontally) {
                TextButton({ Pro.toSignIn() }) { Text("Sign in to use Pro", fontSize = 16.sp) }
                Small("When someone shares it with you, or you bought it on another device.", align = androidx.compose.ui.text.style.TextAlign.Center)
            }
            if (!tv) TextButton({ Links.open(Links.PRIVACY) }, Modifier.align(Alignment.CenterHorizontally)) { Text("Privacy", color = Quiet) }
        }
    }
}

@Composable fun AboutView() = Page("About", Go::back) { p ->
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p)) {
        Section { Line("Version", end = "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})") }
        for ((t, s) in listOf(
            "What Sofalark is" to "Sofalark plays channels and videos from sources you add yourself. It comes with no channels, playlists or subscriptions.",
            "Platforms and actors" to "Which platform a title was made for, and who is in it, comes from Wikidata (wikidata.org) and from your source. Sofalark isn't connected to these platforms and plays only what your source has.",
            "Free films" to "Big Buck Bunny, Sintel, Tears of Steel and Elephants Dream are open films by the Blender Foundation (blender.org), shared under the Creative Commons Attribution licence."))
            Section(t) { Text(s, Modifier.readable().padding(16.dp), fontSize = 15.sp, lineHeight = 21.sp) }
        Section("Open source") { Line("Licences", arrow = true) { Go.to(Spot.Licences) } }
    }
}

@Composable fun LicencesView() = Page("Licences", Go::back) { p ->
    val text = remember { app.assets.open("licences.txt").bufferedReader().use { it.readText() } }.split("\n\n")
    LazyColumn(Modifier.fillMaxSize(), contentPadding = p) { items(text) { Small(it, modifier = Modifier.readable().padding(horizontal = 20.dp, vertical = 5.dp)) } }
}
