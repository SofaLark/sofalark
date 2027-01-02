package com.sofalark.app

import android.content.Intent
import android.graphics.Color.TRANSPARENT
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import com.sofalark.core.Entry
import com.sofalark.core.Kind

class MainActivity : ComponentActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        enableEdgeToEdge(SystemBarStyle.dark(TRANSPARENT), SystemBarStyle.dark(TRANSPARENT))
        setContent { SofalarkTheme { Root() } }
    }
    override fun onResume() { super.onResume(); Pro.lookAgain(); AppModel.lookAgain(); AppModel.renewPlatforms(); Updater.check(); AppModel.startSync() }
}

/** What can lie over the tabs. */
sealed interface Spot {
    data class Title(val entry: Entry) : Spot
    data class Day(val entry: Entry) : Spot
    data object Add : Spot
    data object Settings : Spot
    data class OneSource(val id: String) : Spot
    data class Offer(val reason: String? = null) : Spot
    data object Devices : Spot
    data object SignIn : Spot
    data object Screens : Spot
    data object Lock : Spot
    data object Groups : Spot
    data object Profiles : Spot
    data object About : Spot
    data object Licences : Spot
    data object Remote : Spot
}

object Go {
    val stack = mutableStateListOf<Spot>()
    fun to(p: Spot) { if (stack.lastOrNull() != p) stack.add(p) }
    fun back() { stack.removeLastOrNull() }
    /** For a page that goes by itself: something else may have opened over it meanwhile. */
    fun close(p: Spot) { stack.remove(p) }
}

private enum class Tab(val word: String, val icon: ImageVector) {
    HOME("Home", Icons.Rounded.Home), LIVE("Live", Icons.Rounded.LiveTv), MOVIES("Movies", Icons.Rounded.Movie), SERIES("Series", Icons.Rounded.VideoLibrary), SEARCH("Search", Icons.Rounded.Search)
}

@Composable fun Root() {
    if (Updater.need == Updater.Need.REQUIRED) { UpdateRequired(); return } // covers phone and TV
    if (com.sofalark.app.tv.onTV) { com.sofalark.app.tv.TvRoot { Over(it) }; return }
    val kept = rememberSaveableStateHolder()
    var tab by remember { mutableStateOf(Tab.HOME) }
    var skipWho by remember { mutableStateOf(false) } // dismissed the launch "Who's watching?" until next launch
    AppModel.offer?.let { r -> LaunchedEffect(r) { Go.to(Spot.Offer(r)); AppModel.offer = null } }
    BackHandler(Go.stack.isEmpty() && tab != Tab.HOME && AppModel.sources.isNotEmpty()) { tab = Tab.HOME }
    BackHandler(Go.stack.isNotEmpty()) { Go.back() }

    val top = Go.stack.lastOrNull()
    if (top != null) {
        val key = "${Go.stack.size} $top"
        kept.SaveableStateProvider(key) { Over(top) }
        DisposableEffect(key) { val n = Go.stack.size; onDispose { if (Go.stack.size < n) kept.removeState(key) } }
        return
    }
    if (AppModel.sources.isEmpty()) { Welcome(); return }
    if (Pro.canSync && Pro.profile == null && !skipWho) { ProfilesView(launch = true, onSkip = { skipWho = true }); return }
    com.sofalark.app.cast.Cast.note?.takeIf { com.sofalark.app.cast.Cast.tv == null }?.let { AlertDialog(com.sofalark.app.cast.Cast::read, { TextButton(com.sofalark.app.cast.Cast::read) { Text("OK") } }, containerColor = Panel, text = { Text(it, color = androidx.compose.ui.graphics.Color.White) }) }
    Scaffold(containerColor = Night, contentWindowInsets = WindowInsets.safeDrawing, bottomBar = {
        Column { com.sofalark.app.cast.OnTV(); NavigationBar(containerColor = Panel) {
            for (t in Tab.entries) NavigationBarItem(tab == t, { tab = t }, { Icon(t.icon, null) }, label = { Text(t.word) },
                colors = NavigationBarItemDefaults.colors(selectedIconColor = Night, indicatorColor = Lark, selectedTextColor = Lark, unselectedIconColor = Quiet, unselectedTextColor = Quiet))
        } }
    }) { p ->
        Box(Modifier.padding(p).consumeWindowInsets(p)) {
            Column(Modifier.fillMaxSize()) {
                if (Updater.need == Updater.Need.SUGGESTED) UpdateBanner()
                Box(Modifier.weight(1f)) {
                    kept.SaveableStateProvider(tab.name) {
                        when (tab) {
                            Tab.HOME -> HomeView()
                            Tab.LIVE -> LiveView()
                            Tab.MOVIES -> PosterView(Kind.MOVIE)
                            Tab.SERIES -> PosterView(Kind.SERIES)
                            Tab.SEARCH -> SearchView()
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun Over(p: Spot) = when (p) {
    is Spot.Title -> DetailView(p.entry)
    is Spot.Day -> DayGuide(p.entry)
    Spot.Add -> AddSource()
    Spot.Settings -> SettingsView()
    is Spot.OneSource -> SourceView(p.id)
    is Spot.Offer -> if (Pro.askDevices) DevicesView() else ProOffer(p.reason)
    Spot.Devices -> DevicesView()
    Spot.SignIn -> SignInView()
    Spot.Screens -> ScreensView()
    Spot.Lock -> LockView()
    Spot.Groups -> GroupsView()
    Spot.Profiles -> ProfilesView()
    Spot.About -> AboutView()
    Spot.Licences -> LicencesView()
    Spot.Remote -> com.sofalark.app.cast.RemoteView()
}
