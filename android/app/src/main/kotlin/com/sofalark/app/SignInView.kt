package com.sofalark.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.AccountState
import com.sofalark.core.AccountState.Standing
import java.util.Date
import kotlinx.coroutines.launch

@Composable private fun Big(text: String) = Text(text, fontSize = 28.sp, fontWeight = FontWeight.ExtraBold)
@Composable private fun Body(text: String) = Text(text, color = Quiet, fontSize = 16.sp, lineHeight = 22.sp)
@Composable private fun Form(p: PaddingValues, content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.fillMaxSize().padding(p).consumeWindowInsets(p).imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp), content = content)

/** An email address, then the code that was sent to it. */
@Composable fun SignInView() {
    val scope = rememberCoroutineScope()
    var email by remember { mutableStateOf(Pro.waitingFor ?: "") }; var sent by remember { mutableStateOf(Pro.waitingFor != null) }
    var wrong by remember { mutableStateOf<String?>(null) }
    val typed = email.trim()
    val send = { if (typed.isNotEmpty() && !Pro.busy) scope.launch { wrong = Pro.sendCode(typed); if (wrong == null) sent = true } }
    Page("", Go::back, cross = true) { p -> Form(p) {
        if (sent) {
            Big("Check your email")
            Body("We sent a 6-digit code to $typed. If that isn't your own email, ask its owner to read the code to you.")
            SixDigits(wrong) { c ->
                wrong = Pro.signIn(typed, c)
                // With Pro on, the offer underneath has done its job too.
                if (wrong == null) Go.stack.removeAll { it == Spot.SignIn || it is Spot.Offer && Pro.owned }
            }
            TextButton({ send() }, enabled = !Pro.busy) { Text("Send a new code", fontSize = 16.sp) }
            TextButton({ sent = false; wrong = null; Pro.otherEmail() }, enabled = !Pro.busy) { Text("Use another email", fontSize = 16.sp) }
        } else {
            Big("Sign in")
            Body("Use the email of the person who bought Pro. They get a code, and this phone takes one of their 5 places.")
            Body("Bought on an iPhone? First open Settings in Sofalark there, tap the Pro line, then \"Use Pro on another phone\". Then use the same email here.")
            OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), label = { Text("Email") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Send, autoCorrectEnabled = false), keyboardActions = KeyboardActions(onSend = { send() }))
            wrong?.let { Text(it, color = Beak, fontSize = 15.sp) }
            LarkButton("Send the code", enabled = typed.isNotEmpty() && !Pro.busy, busy = Pro.busy) { send() }
            Small("We keep the email address, the purchase and the list of devices, and nothing about what you watch. You can delete it in the app at any time.")
            TextButton({ Links.open(Links.PRIVACY) }) { Text("Privacy", color = Quiet) }
        }
    } }
}

/** Goes on by itself at the sixth digit. */
@Composable private fun SixDigits(wrong: String?, done: suspend (String) -> Unit) {
    val scope = rememberCoroutineScope(); val focus = remember { FocusRequester() }
    var typed by remember { mutableStateOf("") }; var asking by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { focus.requestFocus() }
    OutlinedTextField(typed, { t ->
        if (!asking) {
            typed = t.filter { it in '0'..'9' }.take(6)
            if (typed.length == 6) { asking = true; scope.launch { done(typed); typed = ""; asking = false } }
        }
    }, Modifier.fillMaxWidth().focusRequester(focus), label = { Text("6 digits") }, singleLine = true, textStyle = TextStyle(fontSize = 26.sp, textAlign = TextAlign.Center, letterSpacing = 6.sp),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), trailingIcon = if (asking) ({ CircularProgressIndicator(Modifier.size(22.dp), color = Lark, strokeWidth = 2.dp) }) else null)
    if (wrong != null) Text(wrong, color = Beak, fontSize = 15.sp)
}

/** A code from the buyer's email, before someone else's device is touched. */
@Composable private fun ProveView(what: String, close: () -> Unit, then: () -> Unit) {
    val scope = rememberCoroutineScope(); var wrong by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { wrong = Pro.sendManageCode() }
    BackHandler(onBack = close)
    Page("", close, cross = true) { p -> Form(p) {
        Big("Is it you?")
        Body("$what, type the code we sent to ${Pro.signIn?.email ?: "the buyer's email"}.")
        SixDigits(wrong) { c -> wrong = Pro.manage(c); if (wrong == null) { close(); then() } }
        TextButton({ scope.launch { wrong = Pro.sendManageCode() } }, enabled = !Pro.busy) { Text("Send a new code", fontSize = 16.sp) }
    } }
}

/** The devices Pro is on, and a way to free a place for a new one. */
@Composable fun DevicesView() {
    var going by remember { mutableStateOf<AccountState.Device?>(null) }; var naming by remember { mutableStateOf<AccountState.Device?>(null) }
    var leave by remember { mutableStateOf(false) }; var delete by remember { mutableStateOf(false) }
    var prove by remember { mutableStateOf<Pair<String, () -> Unit>?>(null) }
    LaunchedEffect(Unit) { Pro.message = null; Pro.lookAtSignIn() }
    val s = Pro.signIn
    if (s == null) { LaunchedEffect(Unit) { Go.close(Spot.Devices); Go.stack.removeAll { it is Spot.Offer } }; return } // signed out
    prove?.let { (what, then) -> ProveView(what, { prove = null }, then); return }
    val needsCode = { d: AccountState.Device -> !d.me && !s.manage }

    Page(if (s.owner) "Your devices" else "Devices", Go::back) { p ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p)) {
            Pro.message?.let { m -> Section { Text(m, Modifier.padding(16.dp), color = Lark, fontSize = 15.sp) } }
            if (!Pro.owned) Section {
                Text(when {
                    s.standing == Standing.NOPRO -> "There is no Pro with this email yet. If Pro was bought on another phone, open Settings there, then the Pro line, and sign in with this same email."
                    s.devices.size >= s.limit -> "Pro is already on ${s.limit} devices. Remove one you don't use anymore and Pro turns on here."
                    s.standing == Standing.ACTIVE -> "Sofalark hasn't reached its sign-in for a month. Pro turns on again once it does."
                    else -> "Pro is off on this device. There is room for it."
                }, Modifier.padding(16.dp), fontSize = 16.sp, lineHeight = 22.sp)
                if (s.standing != Standing.NOPRO && s.standing != Standing.ACTIVE && s.devices.size < s.limit) Line("Turn Pro on here", color = Lark) { Pro.useHere() }
            }
            if (s.standing != Standing.NOPRO) Section("${s.devices.size} of ${s.limit} devices", "Removing a device turns Pro off there and makes room for another. It can take until Sofalark is opened there again.") {
                for (d in s.devices) Row(Modifier.fillMaxWidth().padding(start = 16.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(d.name, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        Small(if (d.me) "This device" else "Last used " + android.text.format.DateFormat.getMediumDateFormat(app).format(Date(d.seen)))
                    }
                    if (!needsCode(d)) IconButton({ naming = d }, enabled = !Pro.busy) { Icon(Icons.Rounded.Edit, "Rename ${d.name}", tint = Lark) }
                    IconButton({ going = d }, enabled = !Pro.busy) { Icon(Icons.Rounded.RemoveCircle, "Remove ${d.name}", tint = Beak) }
                }
            }
            Section(note = if (Pro.owned) "To use Pro on another phone, tap Settings there, then Get Sofalark Pro, then Sign in, and use the same email." else null) {
                Line("Signed in", end = s.email)
                Line("Sign out") { leave = true }
                Line("Delete this sign-in", color = Beak) { delete = true }
            }
        }
    }
    going?.let { d -> Sure(if (d.me) "Turn Pro off on this device?" else "Remove ${d.name}?", null, "Remove", { going = null }) { if (needsCode(d)) prove = "To remove ${d.name}" to { Pro.remove(d) } else Pro.remove(d) } }
    naming?.let { d ->
        var name by remember(d.id) { mutableStateOf(d.name) }
        AlertDialog({ naming = null }, { TextButton({ if (name.isNotBlank()) Pro.rename(d, name.trim()); naming = null }) { Text("Save") } }, containerColor = Panel,
            dismissButton = { TextButton({ naming = null }) { Text("Cancel") } }, title = { Text("Name") }, text = { OutlinedTextField(name, { name = it }, singleLine = true) })
    }
    if (leave) Sure("Sign out?", if (Pro.bought) null else "Pro turns off on this phone.", "Sign out", { leave = false }, Pro::signOut)
    if (delete) Sure("Delete the sign-in?", "The email address and the list of devices are deleted, and Pro turns off on phones that didn't buy it. The purchase stays with the buyer.", "Delete", { delete = false }) {
        if (s.manage) Pro.deleteSignIn() else prove = "To delete the sign-in" to Pro::deleteSignIn
    }
}
@Composable private fun Sure(title: String, text: String?, yes: String, close: () -> Unit, then: () -> Unit) =
    AlertDialog(close, { TextButton({ close(); then() }) { Text(yes, color = Beak) } }, containerColor = Panel, dismissButton = { TextButton(close) { Text("Cancel") } }, title = { Text(title) }, text = text?.let { { Text(it) } })
