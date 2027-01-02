package com.sofalark.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.JsonReader
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * On launch the app asks the server (GET /v1/version) for the lowest and newest build for this store. Below the lowest it shows
 * a screen there is no getting past; below the newest, a banner it can wave away. It always fails open: on any error nothing shows,
 * so a server hiccup never locks anybody out.
 */
object Updater {
    enum class Need { NONE, SUGGESTED, REQUIRED }
    var need by mutableStateOf(Need.NONE); private set

    private var storeUrl: String? = null
    private var seenLatest = 0
    private var checking = false
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private val prefs by lazy { app.getSharedPreferences("sofalark.update", Context.MODE_PRIVATE) }

    /** Google Play build vs Amazon's Fire TV build: the server keeps a lowest and newest for each. */
    private val platform get() = if (Pro.shop.id == "amazon") "amazon" else "android"

    /** This build's versionCode. An odd read counts as newest, so nobody is ever locked out by mistake. */
    private val build: Int
        get() = try {
            val i = app.packageManager.getPackageInfo(app.packageName, 0)
            if (Build.VERSION.SDK_INT >= 28) i.longVersionCode.toInt() else @Suppress("DEPRECATION") i.versionCode
        } catch (e: Exception) { Int.MAX_VALUE }

    fun check() {
        if (checking) return
        checking = true
        scope.launch {
            try {
                val o = withContext(Dispatchers.IO) {
                    Net.open("${BuildConfig.SIGN_IN}/v1/version?platform=$platform").use { JsonReader(it).value() as? Map<*, *> }
                } ?: return@launch
                val min = (o["min"] as? Long)?.toInt() ?: return@launch
                val latest = (o["latest"] as? Long)?.toInt() ?: return@launch
                storeUrl = o["url"] as? String
                seenLatest = latest
                val b = build
                need = when {
                    b < min -> Need.REQUIRED
                    need == Need.REQUIRED -> Need.REQUIRED // once blocked this run, stay blocked
                    b < latest && prefs.getInt("dismissed", 0) < latest -> Need.SUGGESTED
                    else -> Need.NONE
                }
            } catch (e: Exception) {
                // fail open: leave need as it is (NONE unless already required)
            } finally { checking = false }
        }
    }

    /** A nudge the person waved away: don't raise it again until a newer build ships. */
    fun dismissSuggested() {
        if (seenLatest > 0) prefs.edit().putInt("dismissed", seenLatest).apply()
        need = Need.NONE
    }

    fun openStore() {
        val raw = storeUrl ?: return
        val targets = buildList {
            // On a Fire TV the Appstore's own link opens the store app; fall back to the web page.
            if (platform == "amazon") Regex("/dp/([A-Z0-9]+)").find(raw)?.groupValues?.get(1)?.let { add("amzn://apps/android?asin=$it") }
            add(raw)
        }
        for (u in targets) {
            try { app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); return } catch (e: Exception) { /* try the next */ }
        }
    }
}

/** The full-screen block for a build below the lowest allowed. The only way on is the store. */
@Composable fun UpdateRequired() {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Night), contentAlignment = Alignment.Center) {
        Column(Modifier.widthIn(max = 360.dp).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Image(painterResource(R.drawable.lark), null, Modifier.size(120.dp))
            Text("Time to update Sofalark", fontSize = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Text("This version is out of date and a few things have stopped working. Update to the latest Sofalark to keep watching.",
                color = Quiet, fontSize = 15.sp, textAlign = TextAlign.Center)
            LarkButton("Update now", modifier = Modifier.focusRequester(focus)) { Updater.openStore() }
        }
    }
}

/** The gentle nudge for a build below the newest: a card that can be waved away. */
@Composable fun UpdateBanner(modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().padding(12.dp).background(Velvet, RoundedCornerShape(16.dp)).padding(start = 16.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text("A new version is available", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Small("Update for the latest fixes")
        }
        TextButton({ Updater.openStore() }) { Text("Update", color = Lark, fontWeight = FontWeight.SemiBold) }
        IconButton({ Updater.dismissSuggested() }) { Icon(Icons.Rounded.Close, "Dismiss", tint = Quiet) }
    }
}
