package com.sofalark.app.tv

import android.app.UiModeManager
import android.content.res.Configuration
import android.graphics.Rect
import android.provider.Settings
import android.view.KeyEvent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.*
import com.sofalark.app.R
import com.sofalark.core.Kind
import kotlinx.coroutines.delay

/** On a TV, a stick or a box: a remote instead of fingers. The same app with other screens for browsing and playing. */
val onTV: Boolean by lazy {
    val p = app.packageManager
    app.getSystemService(UiModeManager::class.java)?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
        p.hasSystemFeature("amazon.hardware.fire_tv") || p.hasSystemFeature("android.software.leanback") ||
        BuildConfig.TRIAL && Settings.Global.getInt(app.contentResolver, "sofalark_tv", 0) == 1 // to try it on an ordinary emulator
}
/** What the device is called in sentences. */
val device get() = if (onTV) "device" else "phone"

/** How large things are, for those who sit far away or see badly. */
enum class Scale(val word: String, val factor: Float) { NORMAL("Normal", 1f), LARGE("Large", 1.15f), XLARGE("Extra large", 1.3f);
    companion object {
        private var kept: Scale by mutableStateOf(entries.firstOrNull { it.name == prefs.getString("size", null) } ?: NORMAL)
        var chosen: Scale get() = kept; set(s) { kept = s; prefs.edit().putString("size", s.name).apply() }
    }
}

/** Text on a page that is longer than the screen: the remote stops at it, and so the page moves. */
fun Modifier.readable(): Modifier = if (onTV) focusable() else this

/** For a field to type in: up and down go on to the next thing instead of moving the cursor, OK opens the keyboard again. */
fun Modifier.byRemote(): Modifier = if (!onTV) this else composed {
    val focus = LocalFocusManager.current; val keyboard = LocalSoftwareKeyboardController.current
    onPreviewKeyEvent { k ->
        val n = k.nativeKeyEvent; val down = n.action == KeyEvent.ACTION_DOWN
        when (n.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> { if (down) focus.moveFocus(FocusDirection.Up); true }
            KeyEvent.KEYCODE_DPAD_DOWN -> { if (down) focus.moveFocus(FocusDirection.Down); true }
            KeyEvent.KEYCODE_DPAD_CENTER -> { if (down) keyboard?.show(); true }
            else -> false
        }
    }
}

/** Where the remote stands: a gold ring around whatever has the focus, drawn over everything, so that nothing has to draw its own. */
object Ring { var off by mutableStateOf(false) }

@Composable fun WithRing(content: @Composable BoxScope.() -> Unit) {
    val view = LocalView.current; var at by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
    DisposableEffect(view) {
        val r = Rect()
        // Before each frame: whatever moved the focused thing also drew a frame.
        val l = android.view.ViewTreeObserver.OnPreDrawListener {
            view.getFocusedRect(r)
            val all = r.isEmpty || r.left <= 0 && r.top <= 0 && r.width() >= view.width && r.height() >= view.height
            val now = if (all || !view.hasFocus()) null else androidx.compose.ui.geometry.Rect(r.left.toFloat(), r.top.toFloat(), r.right.toFloat(), r.bottom.toFloat())
            if (now != at) at = now
            true
        }
        view.viewTreeObserver.addOnPreDrawListener(l)
        onDispose { view.viewTreeObserver.removeOnPreDrawListener(l) }
    }
    Box(Modifier.fillMaxSize().drawWithContent {
        drawContent()
        val r = at; if (r != null && !Ring.off) {
            val out = 4.dp.toPx(); val a = Offset(maxOf(r.left - out, 2f), maxOf(r.top - out, 2f)); val b = Offset(minOf(r.right + out, size.width - 2), minOf(r.bottom + out, size.height - 2))
            if (b.x > a.x && b.y > a.y) drawRoundRect(Lark, a, Size(b.x - a.x, b.y - a.y), CornerRadius(12.dp.toPx()), Stroke(3.dp.toPx()))
        }
    }, content = content)
}

/** Remembers which thing had the focus, to give it back when somebody returns to the screen. */
class Place { var id: String? = null; var wants by mutableStateOf(true) }
val LocalPlace = staticCompositionLocalOf<Place?> { null }
/** The row a card is in: the same film can be in several. */
val LocalRow = staticCompositionLocalOf { "" }
private val places = HashMap<String, Place>()

/** A card that can get the focus back. */
fun Modifier.spot(id: String): Modifier = if (!onTV) this else composed {
    val place = LocalPlace.current ?: return@composed Modifier; val me = LocalRow.current + "/" + id; val f = remember { FocusRequester() }
    LaunchedEffect(place.wants) { if (place.wants && place.id == me) { place.wants = false; repeat(10) { if (try { f.requestFocus() } catch (e: IllegalStateException) { false }) return@LaunchedEffect; delay(30) } } }
    Modifier.focusRequester(f).onFocusChanged { if (it.hasFocus) { place.id = me; place.wants = false } }
}

/** A part of the screen that is entered where somebody left it, or at its first thing. [name]: null for pages that come and go. */
@Composable fun Entered(name: String?, modifier: Modifier = Modifier, ready: Boolean = true, content: @Composable BoxScope.() -> Unit) {
    val place = if (name == null) remember { Place() } else places.getOrPut(name) { Place() }
    val f = remember { FocusRequester() }; var inside by remember { mutableStateOf(false) }
    remember { place.wants = true; true }
    CompositionLocalProvider(LocalPlace provides place) { Box(modifier.onFocusChanged { inside = it.hasFocus }.focusRequester(f).focusGroup(), content = content) }
    LaunchedEffect(ready) {
        if (!ready) return@LaunchedEffect
        delay(if (place.id == null) 60 else 400) // what had the focus comes first, if it is still there
        repeat(40) { if (inside) return@LaunchedEffect; try { f.requestFocus() } catch (e: IllegalStateException) { }; place.wants = false; delay(100) }
        if (!inside && name != null) try { TvGo.menu.requestFocus() } catch (e: IllegalStateException) { } // nothing there to choose
    }
}

enum class TvTab(val word: String, val icon: ImageVector) {
    HOME("Home", Icons.Rounded.Home), LIVE("Live", Icons.Rounded.LiveTv), MOVIES("Movies", Icons.Rounded.Movie), SERIES("Series", Icons.Rounded.VideoLibrary), SEARCH("Search", Icons.Rounded.Search), DUAL("Dual screen", Icons.Rounded.VerticalSplit), SETTINGS("Settings", Icons.Rounded.Settings)
}
object TvGo { var tab by mutableStateOf(TvTab.HOME); val menu = FocusRequester(); var menuOn by mutableStateOf(false) }

/** The menu at the left and the chosen part beside it; pages lie over both. */
@Composable fun TvRoot(over: @Composable (Spot) -> Unit) = WithRing {
    val kept = rememberSaveableStateHolder(); val go = TvGo
    var skipWho by remember { mutableStateOf(false) } // dismissed the launch "Who's watching?" until next launch
    AppModel.offer?.let { r -> LaunchedEffect(r) { Go.to(Spot.Offer(r)); AppModel.offer = null } }
    val top = Go.stack.lastOrNull()
    BackHandler(top == null && AppModel.sources.isNotEmpty() && !(go.menuOn && go.tab == TvTab.HOME)) { if (go.menuOn) { go.tab = TvTab.HOME } else try { go.menu.requestFocus() } catch (e: IllegalStateException) { } }
    BackHandler(top != null) { Go.back() }
    if (top != null) {
        val key = "${Go.stack.size} $top"
        kept.SaveableStateProvider(key) { key(key) { Entered(null, Modifier.fillMaxSize()) { over(top) } } }
        DisposableEffect(key) { val n = Go.stack.size; onDispose { if (Go.stack.size < n) kept.removeState(key) } }
        Choosing(); return@WithRing
    }
    if (AppModel.sources.isEmpty()) { Entered(null, Modifier.fillMaxSize()) { Welcome() }; return@WithRing }
    if (Pro.canSync && Pro.profile == null && !skipWho) { Entered(null, Modifier.fillMaxSize()) { ProfilesView(launch = true, onSkip = { skipWho = true }) }; return@WithRing }
    Row(Modifier.fillMaxSize()) {
        Menu()
        Box(Modifier.weight(1f).fillMaxHeight().padding(top = 14.dp)) {
            kept.SaveableStateProvider(go.tab.name) { key(go.tab) {
                when (go.tab) {
                    TvTab.HOME -> Entered("home", ready = !AppModel.shelves.isEmpty) { HomeView() }
                    TvTab.LIVE -> TvLive()
                    TvTab.MOVIES -> TvPosters(Kind.MOVIE)
                    TvTab.SERIES -> TvPosters(Kind.SERIES)
                    TvTab.SEARCH -> Entered("search") { SearchView() }
                    TvTab.DUAL -> TvDualPick()
                    TvTab.SETTINGS -> Entered("settings") { SettingsView() }
                }
            } }
        }
    }
    Choosing()
}

/** However large somebody has the rest: all of the menu has to fit. */
@Composable private fun Menu() = BoxWithConstraints(Modifier.fillMaxHeight()) {
    val d = LocalDensity.current; val fits = minOf(1f, maxHeight / 566.dp)
    CompositionLocalProvider(LocalDensity provides Density(d.density * fits, d.fontScale)) { Lines() }
}
@Composable private fun Lines() {
    val go = TvGo
    Column(Modifier.width(86.dp).fillMaxHeight().background(Color(0xFF061512)).onFocusChanged { go.menuOn = it.hasFocus }
        .focusProperties { onEnter = { go.menu.requestFocus() } }.focusGroup().padding(vertical = 14.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Image(painterResource(R.drawable.lark), null, Modifier.size(54.dp).padding(bottom = 4.dp))
        for (t in TvTab.entries) {
            val on = t == go.tab
            if (t == TvTab.SETTINGS) Spacer(Modifier.weight(1f))
            Column((if (on) Modifier.focusRequester(go.menu) else Modifier).width(76.dp).clip(RoundedCornerShape(12.dp)).background(if (on) Velvet else Color.Transparent).clickable { go.tab = t }.semantics { selected = on }.padding(vertical = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(t.icon, null, Modifier.size(24.dp), tint = if (on) Lark else Quiet)
                Text(t.word, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = if (on) Color.White else Quiet, maxLines = 1)
            }
        }
    }
}
