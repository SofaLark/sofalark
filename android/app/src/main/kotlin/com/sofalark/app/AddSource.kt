package com.sofalark.app

import com.sofalark.app.tv.byRemote
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.tv.device
import com.sofalark.app.tv.onTV
import com.sofalark.core.Login
import com.sofalark.core.Source
import com.sofalark.core.SourceError
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

@Composable fun Welcome() = Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
    Column(Modifier.widthIn(max = 480.dp).verticalScroll(rememberScrollState()).padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Image(painterResource(R.drawable.logo), "Sofalark", Modifier.padding(top = 36.dp).width(290.dp))
        Text("A player for the channels and videos you already have. Add your playlist or your media service and settle in.", fontSize = 17.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
        Spacer(Modifier.height(4.dp))
        LarkButton("Add your source") { Go.to(Spot.Add) }
        LarkButton("Try it with free films", strong = false) { AppModel.addDemo() }
        Small("Sofalark comes with no channels or subscriptions. Only add sources you have the right to watch.", modifier = Modifier.padding(bottom = 24.dp), align = TextAlign.Center)
    }
}

@Composable fun Field(label: String, value: String, set: (String) -> Unit, type: KeyboardType = KeyboardType.Text, secret: Boolean = false, fills: ContentType? = null) {
    var show by remember { mutableStateOf(false) }
    OutlinedTextField(value, set, Modifier.byRemote().fillMaxWidth().then(if (fills != null) Modifier.semantics { contentType = fills } else Modifier), label = { Text(label) }, singleLine = true,
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = if (secret) KeyboardType.Password else type),
        visualTransformation = if (secret && !show) PasswordVisualTransformation() else VisualTransformation.None,
        trailingIcon = if (!secret) null else ({ IconButton({ show = !show }) { Icon(if (show) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, if (show) "Hide the password" else "Show the password", tint = Quiet) } }))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun AddSource() {
    var way by rememberSaveable { mutableIntStateOf(0) }
    var name by rememberSaveable { mutableStateOf("") }; var server by rememberSaveable { mutableStateOf("") }; var user by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }; var link by rememberSaveable { mutableStateOf("") }; var file by remember { mutableStateOf<Uri?>(null) }
    var busy by remember { mutableStateOf(false) }; var problem by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { if (it != null) { file = it; problem = null } }
    fun named(other: String) = name.trim().ifEmpty { other }

    suspend fun make(): Pair<Source, String?> = when (way) {
        0 -> { // people often paste the whole playlist link into the server field
            val base = Login.base(server) ?: throw SourceError.BadAddress
            Source(named(Login.host(base) ?: "My service"), com.sofalark.core.Place.Service(base, user.trim())) to password
        }
        1 -> {
            val a = link.trim(); val l = Login.inPlaylist(a)
            if (l != null) Source(named(Login.host(l.server) ?: "My service"), com.sofalark.core.Place.Service(l.server, l.user)) to l.password // the same service, better: with posters, details and a guide
            else { val h = Login.host(a) ?: throw SourceError.BadAddress; Source(named(h), com.sofalark.core.Place.Web(a)) to null }
        }
        else -> withContext(Dispatchers.IO) {
            val own = UUID.randomUUID().toString() + ".m3u"
            app.contentResolver.openInputStream(file!!)!!.use { i -> File(Disk.own, own).outputStream().use { i.copyTo(it) } }
            Source(named(fileName(file!!).substringBeforeLast('.')), com.sofalark.core.Place.File(own)) to null
        }
    }
    fun save() {
        problem = null; busy = true
        scope.launch {
            try { val (s, p) = make(); AppModel.add(s, p); Go.stack.clear() }
            catch (e: CancellationException) { throw e } catch (e: Exception) { problem = Net.plain(e).message }
            busy = false
        }
    }

    Page("Add a source", Go::back, cross = true) { p ->
        Column(Modifier.fillMaxSize().padding(p).consumeWindowInsets(p).imePadding().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                (if (onTV) listOf("Login", "Playlist link") else listOf("Login", "Playlist link", "File")).let { all -> all.forEachIndexed { i, t ->
                    SegmentedButton(way == i, { way = i; problem = null }, SegmentedButtonDefaults.itemShape(i, all.size), colors = SegmentedButtonDefaults.colors(activeContainerColor = Velvet, activeContentColor = androidx.compose.ui.graphics.Color.White, inactiveContainerColor = Panel, inactiveContentColor = Quiet)) { Text(t, maxLines = 1) }
                } }
            }
            when (way) {
                0 -> {
                    Field("Server address", server, { server = it }, KeyboardType.Uri)
                    Field("Username", user, { user = it }, fills = ContentType.Username)
                    Field("Password", password, { password = it }, secret = true, fills = ContentType.Password)
                }
                1 -> Field("Link to an M3U playlist", link, { link = it }, KeyboardType.Uri)
                else -> LarkButton(file?.let(::fileName) ?: "Choose an M3U file", strong = false) { pick.launch(arrayOf("*/*")) }
            }
            Field("Name in the app (optional)", name, { name = it })
            Small(when (way) {
                0 -> "For media services that gave you a server address, a username and a password. Your password is saved only on this $device."
                1 -> "The link often ends in .m3u or .m3u8."
                else -> "Sofalark keeps its own copy. Add the file again when it changes."
            })
            problem?.let { Text(it, color = Beak) }
            LarkButton("Add source", busy = busy, enabled = when (way) { 0 -> server.isNotBlank() && user.isNotBlank() && password.isNotEmpty(); 1 -> link.isNotBlank(); else -> file != null }) { save() }
            Small("Only add sources you have the right to watch.", modifier = Modifier.fillMaxWidth(), align = TextAlign.Center)
        }
    }
}
private fun fileName(u: Uri): String = try {
    app.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
} catch (e: Exception) { null } ?: "Playlist"
