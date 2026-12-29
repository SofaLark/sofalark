package com.sofalark.app.cast

import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.*

/** The TVs that were found, and what to do when there is none. */
@Composable fun PickTV(choose: (UpnpCast.Renderer) -> Unit) {
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(Unit) { Cast.search() }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(8.dp)) {
        Text("Play on a TV", Modifier.padding(12.dp), fontSize = 18.sp, fontWeight = FontWeight.Bold)
        for (t in Cast.tvs) Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable {
            if (Build.VERSION.SDK_INT >= 33) ask.launch(android.Manifest.permission.POST_NOTIFICATIONS) // for the line that says what plays; it works without
            choose(t)
        }.heightIn(min = 54.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Tv, null, tint = Lark); Text(t.name, Modifier.padding(start = 14.dp), fontSize = 16.sp) }
        if (Cast.searching) Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(20.dp), color = Lark, strokeWidth = 2.dp); Text("Looking for TVs…", Modifier.padding(start = 14.dp), color = Quiet) }
        else {
            if (Cast.tvs.isEmpty()) {
                Text("No TV was found", Modifier.padding(12.dp, 4.dp), fontSize = 16.sp)
                if (Cast.offWifi) Small("This phone isn't on Wi-Fi. Connect it to the same network as the TV.", modifier = Modifier.padding(12.dp, 4.dp))
                else {
                    if (Cast.vpn) Small("A VPN is on, and it can hide the TV. Turn it off, or allow access to the local network in the VPN app, then look again.", color = Lark, modifier = Modifier.padding(12.dp, 4.dp))
                    Small("The TV has to be on, and in the same network as this phone (not a guest Wi-Fi).", modifier = Modifier.padding(12.dp, 4.dp))
                    Small("On a Samsung TV, look in Settings, under Device Connection Manager, whether this phone is blocked.", modifier = Modifier.padding(12.dp, 4.dp))
                }
            }
            TextButton({ Cast.search() }) { Text("Look again") }
            var typing by remember { mutableStateOf(false) }; var typed by remember { mutableStateOf("") }
            if (!typing) TextButton({ typing = true }) { Text("Type the TV's address") }
            else Column(Modifier.padding(12.dp, 4.dp)) {
                val right = Regex("""(\d{1,3}\.){3}\d{1,3}""").matches(typed.trim())
                Small("The TV shows it as IP address in its network settings, for example 192.168.1.25.")
                OutlinedTextField(typed, { typed = it.replace(',', '.') }, Modifier.fillMaxWidth().padding(vertical = 6.dp), label = { Text("IP address") }, singleLine = true, keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal))
                Cast.trouble?.let { Small(it, color = Lark) }
                TextButton({ Cast.search(typed.trim()) }, enabled = right) { Text("Find this TV") }
            }
            if (Cast.tvs.isEmpty() && Cast.details.isNotEmpty()) Small("Details: ${Cast.details}", modifier = Modifier.padding(12.dp, 4.dp))
        }
        Small("Works with most Samsung, LG, Sony, Philips and Panasonic TVs.", modifier = Modifier.padding(12.dp, 8.dp))
    }
}

/** What plays on the TV while the app is used for something else. [low]: at the very bottom of the screen. */
@Composable fun OnTV(low: Boolean = false) {
    val p = Cast.item ?: return
    Row(Modifier.fillMaxWidth().background(Velvet).then(if (low) Modifier.navigationBarsPadding() else Modifier).heightIn(min = 58.dp).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).clickable(onClickLabel = "Open the remote") { Go.to(Spot.Remote) }.padding(vertical = 8.dp)) {
            Text(p.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(if (Cast.busy) Cast.note ?: "" else "Playing on ${Cast.tv?.name ?: "your TV"}", color = Color(0xFFD5EAE3), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (Cast.busy) CircularProgressIndicator(Modifier.padding(12.dp).size(22.dp), color = Lark, strokeWidth = 2.dp)
        else IconButton(Cast::toggle) { Icon(if (Cast.paused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause, if (Cast.paused) "Play" else "Pause") }
        IconButton(Cast::stop) { Icon(Icons.Rounded.Stop, "Stop on the TV") }
    }
}

/** The phone as the TV's remote. */
@Composable fun RemoteView() {
    val p = Cast.item; val live = p?.live == true
    LaunchedEffect(p == null) { if (p == null) Go.close(Spot.Remote) }
    if (p == null) return
    var drag by remember { mutableStateOf<Float?>(null) }
    Page("Playing on ${Cast.tv?.name ?: "your TV"}", Go::back) { pad ->
        Column(Modifier.fillMaxSize().padding(pad).verticalScroll(rememberScrollState()).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Picture(p.episode?.art ?: p.entry.art, p.title, if (live) Modifier.size(220.dp, 124.dp) else Modifier.size(170.dp, 255.dp), fill = !live, corner = 14.dp, pad = if (live) 16.dp else 0.dp)
            Column(horizontalAlignment = Alignment.CenterHorizontally) { Text(p.title, fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center); if (p.subtitle.isNotEmpty()) Small(p.subtitle, align = TextAlign.Center) }
            Cast.note?.let { Small(it, color = Lark, align = TextAlign.Center) }
            if (Cast.busy) CircularProgressIndicator(color = Lark)
            if (!live && Cast.length > 0) Column {
                val at = drag?.let { it * Cast.length } ?: Cast.seconds
                TimeBar((at / Cast.length).toFloat(), 0f, !Cast.busy, Modifier.fillMaxWidth(), { drag = it }) { Cast.seek(it * Cast.length); drag = null }
                Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { Small(timer(at)); Small("-" + timer(maxOf(0.0, Cast.length - at))) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(22.dp), verticalAlignment = Alignment.CenterVertically) {
                if (!live) IconButton({ Cast.seek(Cast.seconds - 30) }, Modifier.size(60.dp)) { Icon(Icons.Rounded.Replay30, "30 seconds back", Modifier.size(38.dp)) }
                FilledIconButton(Cast::toggle, Modifier.size(76.dp), enabled = !Cast.busy) { Icon(if (Cast.paused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause, if (Cast.paused) "Play" else "Pause", Modifier.size(42.dp)) }
                if (!live) IconButton({ Cast.seek(Cast.seconds + 30) }, Modifier.size(60.dp)) { Icon(Icons.Rounded.Forward30, "30 seconds ahead", Modifier.size(38.dp)) }
            }
            if (Cast.queue.isNotEmpty()) LarkButton("Next episode", Icons.Rounded.SkipNext, strong = false) { Cast.next() }
            LarkButton("Stop on the TV", Icons.Rounded.Stop, strong = false) { Cast.stop() }
        }
    }
}
