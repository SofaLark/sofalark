package com.sofalark.app

import com.sofalark.app.tv.byRemote
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddToQueue
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.PersonAdd
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.AccountState
import com.sofalark.core.AccountState.Standing
import java.util.Date
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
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
            Body("We sent a 6-digit code to $typed.")
            SixDigits(wrong) { c ->
                wrong = Pro.signIn(typed, c)
                // With Pro on, the offer underneath has done its job too.
                if (wrong == null) Go.stack.removeAll { it == Spot.SignIn || it is Spot.Offer && Pro.owned }
            }
            TextButton({ send() }, enabled = !Pro.busy) { Text("Send a new code", fontSize = 16.sp) }
            TextButton({ sent = false; wrong = null; Pro.otherEmail() }, enabled = !Pro.busy) { Text("Use another email", fontSize = 16.sp) }
        } else {
            Big("Sign in")
            if (Pro.bought) Body("Use your own email. Your Pro is then tied to it: sign in with it on your other devices, Android or iPhone, and add the people you share with. No password: you get a code each time.")
            else {
                Body("Use your own email. If someone shares Pro with you, use the one they added. No password: you get a code each time.")
                Body("Bought it on another device? First open Settings in Sofalark there, tap the Pro line, then \"Share with family\". Then use the same email here.")
            }
            OutlinedTextField(email, { email = it }, Modifier.byRemote().fillMaxWidth(), label = { Text("Email") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Send, autoCorrectEnabled = false), keyboardActions = KeyboardActions(onSend = { send() }))
            wrong?.let { Text(it, color = Beak, fontSize = 15.sp) }
            LarkButton("Send the code", enabled = typed.isNotEmpty() && !Pro.busy, busy = Pro.busy) { send() }
            Small("We keep the email address, the purchase, the list of devices and the people you share with, and nothing about what you watch. You can delete it in the app at any time.")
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
    }, Modifier.byRemote().fillMaxWidth().focusRequester(focus), label = { Text("6 digits") }, singleLine = true, textStyle = TextStyle(fontSize = 26.sp, textAlign = TextAlign.Center, letterSpacing = 6.sp),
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

/** Somebody added this email to their Pro while this phone was signed in with it. */
@Composable internal fun Invited(by: String) = Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
    Text("$by shares Sofalark Pro with you.", color = Lark, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    LarkButton("Turn Pro on here", enabled = !Pro.busy, busy = Pro.busy) { Pro.join() }
    Small("They will see your email and the name of your device, not what you watch.")
}

private fun message(email: String) = "I'm sharing my Sofalark Pro with you. Get the app at https://sofalark.com, open Settings, tap Get Sofalark Pro, then Sign in to use Pro, and sign in with $email. You'll get a code by email."
private fun tell(c: android.content.Context, email: String) = c.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, message(email)), null))

/** An email that may use this Pro, then a message for that person: we send none ourselves. */
@Composable private fun AddPerson(limit: Int, close: () -> Unit) {
    val scope = rememberCoroutineScope(); val context = LocalContext.current
    var email by remember { mutableStateOf("") }; var added by remember { mutableStateOf<String?>(null) }; var wrong by remember { mutableStateOf<String?>(null) }
    val typed = email.trim().lowercase()
    val go = { if (typed.isNotEmpty() && !Pro.busy) scope.launch { wrong = Pro.addMember(typed); if (wrong == null) added = typed } }
    BackHandler(onBack = close)
    Page("", close, cross = true) { p -> Form(p) {
        val a = added
        if (a != null) {
            Big("Now let them know")
            Body("$a can use your Pro. Sofalark doesn't email them, so send them how it works:")
            Text(message(a), Modifier.clip(RoundedCornerShape(12.dp)).background(Panel).padding(14.dp), fontSize = 15.sp, lineHeight = 21.sp)
            LarkButton("Send it") { tell(context, a) }
            TextButton(close, Modifier.align(Alignment.CenterHorizontally)) { Text("Done", fontSize = 16.sp) }
        } else {
            Big("Add someone")
            Body("Type the email of a person you share Pro with. They sign in with it and get their own code. Each of their phones takes one of your $limit devices.")
            OutlinedTextField(email, { email = it; wrong = null }, Modifier.byRemote().fillMaxWidth(), label = { Text("Their email") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Done, autoCorrectEnabled = false), keyboardActions = KeyboardActions(onDone = { go() }))
            wrong?.let { Text(it, color = Beak, fontSize = 15.sp) }
            LarkButton("Add", enabled = typed.isNotEmpty() && !Pro.busy, busy = Pro.busy) { go() }
            Small("Check the spelling: whoever has this email can use your Pro. We keep it until you remove it.")
        }
    } }
}

/** Pro was bought here and nobody is signed in: what a sign-in is good for. */
@Composable private fun ShareView() = Page("Sofalark Pro", Go::back) { p ->
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p)) {
        Section(note = "Sign in with your email first. Then add the emails of the people you share Pro with, or sign in with your own on another phone, Android or iPhone. All phones together share your 5 devices.") {
            Line("Sign in or share with family", Icons.Rounded.PersonAdd) { Go.to(Spot.SignIn) }
        }
        Section(note = "On another device with ${if (Pro.shop.id == "amazon") "this Amazon" else "this Google"} account, Pro turns on by itself. Nothing to type there.") { Line("Bought at ${Pro.shop.name}", Icons.Rounded.Favorite) }
    }
}

/** More devices than the first five: choose how many, see what it costs, pay once. */
@Composable fun ScreensView() {
    val a = androidx.activity.compose.LocalActivity.current; val s = Pro.signIn; val left = s?.screens ?: 0
    var count by remember { mutableIntStateOf(1) }; var before by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(Unit) { Pro.message = null; Pro.loadScreens(); Pro.lookAtSignIn() }
    val added = before?.let { b -> (s?.limit ?: b) - b } ?: 0
    Page("", Go::back, cross = true) { p -> Form(p) {
        if (added > 0) {
            Big(if (added == 1) "1 screen added" else "$added screens added")
            Body("Sofalark Pro now works on up to ${s?.limit} devices at a time. Sign in on the new ones with your email, or add the email of someone you share with.")
            LarkButton("Done", onClick = Go::back)
            return@Form
        }
        Big("Add additional screens")
        Body("Each one lets Sofalark Pro run on one more phone, tablet or TV at a time. You pay once and keep them.")
        when {
            s == null -> { Body("Extra screens are kept with your email, so they work on every kind of device. Sign in first."); LarkButton("Sign in") { Pro.toSignIn() } }
            s.screens == null -> { Body("First show that this is your email: it takes a code."); LarkButton("Continue") { Go.close(Spot.Screens); Go.to(Spot.Devices) } }
            left == 0 -> Text("You have ${s.limit} screens, the most one account can have.", fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Pro.screenPrices.isEmpty() -> Body(if (!Pro.pricesAsked) "Asking ${Pro.shop.name} for the price…" else "${Pro.shop.name} didn't answer with a price. Check your connection, or add screens in Sofalark on your other device with the same email.")
            else -> {
                val most = minOf(left, SCREENS_AT_ONCE); if (count > most) count = most
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { for (n in 1..most) if (n in Pro.screenPrices) Box(
                    Modifier.size(52.dp).clip(androidx.compose.foundation.shape.CircleShape).background(if (n == count) Lark else Velvet).clickable(onClickLabel = "Choose") { count = n }.semantics { contentDescription = if (n == 1) "1 screen" else "$n screens"; selected = n == count },
                    contentAlignment = Alignment.Center) { Text("$n", color = if (n == count) Night else androidx.compose.ui.graphics.Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold) } }
                Column(Modifier.widthIn(max = 420.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    for ((x, y) in listOf("Screens now" to "${s.limit}", "After this" to "${s.limit + count}", (if (count == 1) "1 screen" else "$count screens") + (Pro.screenPrices[1]?.takeIf { count > 1 }?.let { ", $it each" } ?: "") to (Pro.screenPrices[count] ?: "")))
                        Row(Modifier.fillMaxWidth()) { Text(x, Modifier.weight(1f), fontSize = 16.sp); Text(y, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
                }
                LarkButton("Pay ${Pro.screenPrices[count] ?: ""}", busy = Pro.busy) { before = s.limit; a?.let { Pro.buyScreens(it, count) } }
                Small("If you delete your Sofalark sign-in, the extra screens go with it.")
            }
        }
        Pro.message?.let { Text(it, color = Lark, fontSize = 15.sp, lineHeight = 21.sp) }
    } }
}

/** The devices Pro is on, a way to free a place for a new one, and the people it is shared with. */
@Composable fun DevicesView() {
    var going by remember { mutableStateOf<AccountState.Device?>(null) }; var naming by remember { mutableStateOf<AccountState.Device?>(null) }
    var add by remember { mutableStateOf(false) }; var out by remember { mutableStateOf<AccountState.Member?>(null) }; var part by remember { mutableStateOf(false) }
    var leave by remember { mutableStateOf(false) }; var delete by remember { mutableStateOf(false) }; var move by remember { mutableStateOf(false) }
    var prove by remember { mutableStateOf<Pair<String, () -> Unit>?>(null) }
    LaunchedEffect(Unit) { Pro.message = null; Pro.lookAtSignIn() }
    val s = Pro.signIn
    if (s == null && Pro.canShare) { ShareView(); return }
    if (s == null) { LaunchedEffect(Unit) { Go.close(Spot.Devices); Go.stack.removeAll { it is Spot.Offer } }; return } // signed out
    prove?.let { (what, then) -> ProveView(what, { prove = null }, then); return }
    if (add) { AddPerson(s.limit) { add = false }; return }
    val context = LocalContext.current
    val needsCode = { d: AccountState.Device -> !d.me && !s.manage }

    Page(if (s.members != null) "Family and devices" else "Devices", Go::back) { p ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(p)) {
            Pro.message?.let { m -> Section { Text(m, Modifier.padding(16.dp), color = Lark, fontSize = 15.sp) } }
            Pro.elsewhere?.takeIf { it != s.plan }?.let { e -> Section {
                Text("The purchase on this phone is used with $e.", Modifier.padding(16.dp), fontSize = 16.sp, lineHeight = 22.sp)
                Line("Use it with this email instead", color = Lark) { move = true }
            } }
            if (Pro.bought && Pro.elsewhere == null && s.standing == Standing.NOPRO) Section {
                Text(Pro.unshared ?: "Pro is on here. Sofalark is still checking the purchase, so it can't be shared yet.", Modifier.padding(16.dp), fontSize = 16.sp, lineHeight = 22.sp)
                Line("Try again", color = Lark) { if (!Pro.busy) Pro.lookAtSignIn() }
            }
            if (s.invite != null && !Pro.owned) Section { Box(Modifier.padding(16.dp)) { Invited(s.invite!!) } }
            else if (!Pro.owned) Section {
                Text(when {
                    s.standing == Standing.NOPRO -> "There is no Pro with this email yet. Ask the person who has it to add this email: in Sofalark, under Settings, then the Pro line. If you bought it on another phone, sign in there with this same email."
                    s.used >= s.limit && s.plan != null -> if (s.devices.isEmpty()) "All ${s.limit} devices are in use. Ask the person who shares Pro with you to make room, and Pro turns on here."
                        else "All ${s.limit} devices are in use. Remove one of yours that you don't use anymore, or ask the person who shares Pro with you to make room."
                    s.used >= s.limit -> "Pro is already on ${s.limit} devices. Remove one you don't use anymore and Pro turns on here."
                    s.standing == Standing.ACTIVE -> "Sofalark hasn't reached its sign-in for a month. Pro turns on again once it does."
                    else -> "Pro is off on this device. There is room for it."
                }, Modifier.padding(16.dp), fontSize = 16.sp, lineHeight = 22.sp)
                if (s.standing != Standing.NOPRO && s.standing != Standing.ACTIVE && s.used < s.limit) Line("Turn Pro on here", color = Lark) { Pro.useHere() }
            }
            if (s.standing != Standing.NOPRO) Section("${s.used} of ${s.limit} devices", when {
                s.plan != null -> "Your own devices are listed here. The rest are used by the person who shares Pro with you and others they added."
                !s.members.isNullOrEmpty() -> "Removing a device turns Pro off there and makes room for another. Someone you share with can sign in again on it: to stop that, stop sharing with them below."
                else -> "Removing a device turns Pro off there and makes room for another. It can take until Sofalark is opened there again."
            }) {
                for (d in s.devices) Row(Modifier.fillMaxWidth().padding(start = 16.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(d.name, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        d.who?.let { Small(it, color = Lark, lines = 1) }
                        Small(if (d.me) "This device" else "Last used " + android.text.format.DateFormat.getMediumDateFormat(app).format(Date(d.seen)))
                    }
                    if (!needsCode(d)) IconButton({ naming = d }, enabled = !Pro.busy) { Icon(Icons.Rounded.Edit, "Rename ${d.name}", tint = Lark) }
                    IconButton({ going = d }, enabled = !Pro.busy) { Icon(Icons.Rounded.RemoveCircle, "Remove ${d.name}", tint = Beak) }
                }
                if (Pro.mayAddScreens) Line("Add additional screens", Icons.Rounded.AddToQueue, arrow = true) { Go.to(Spot.Screens) }
            }
            s.members?.let { all -> Section("Shared with", "They sign in with their own email and get their own code. Only you can add and remove people.") {
                for (m in all) Row(Modifier.fillMaxWidth().padding(start = 16.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(m.email, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Small(if (!m.joined) "Hasn't signed in yet" else if (m.devices == 0) "No device right now" else if (m.devices == 1) "1 device" else "${m.devices} devices")
                    }
                    if (!m.joined) IconButton({ tell(context, m.email) }) { Icon(Icons.Rounded.Share, "Send instructions to ${m.email}", tint = Lark) }
                    IconButton({ out = m }, enabled = !Pro.busy) { Icon(Icons.Rounded.RemoveCircle, "Stop sharing with ${m.email}", tint = Beak) }
                }
                if (all.size < s.most) Line("Add someone", Icons.Rounded.PersonAdd) { add = true }
            } }
            Section(note = if (s.admin && Pro.owned) "On another phone of your own, tap Settings, then Get Sofalark Pro, then Sign in to use Pro, with this same email." else null) {
                Line("Signed in", end = s.email)
                s.plan?.let { Line("Shared by", end = it); Line("Stop using their Pro") { part = true } }
                // Signed in before with a code that may have been read out: it has to be shown once that this is the buyer.
                if (!s.admin && s.plan == null && s.standing != Standing.NOPRO) Line("This is my email: manage family and devices") { prove = "To manage family and devices" to {} }
                Line("Sign out") { leave = true }
                Line("Delete this sign-in", color = Beak) { delete = true }
            }
        }
    }
    going?.let { d -> Sure(if (d.me) "Turn Pro off on this device?" else "Remove ${d.name}?", null, "Remove", { going = null }) { if (needsCode(d)) prove = "To remove ${d.name}" to { Pro.remove(d) } else Pro.remove(d) } }
    naming?.let { d ->
        var name by remember(d.id) { mutableStateOf(d.name) }
        AlertDialog({ naming = null }, { TextButton({ if (name.isNotBlank()) Pro.rename(d, name.trim()); naming = null }) { Text("Save") } }, containerColor = Panel,
            dismissButton = { TextButton({ naming = null }) { Text("Cancel") } }, title = { Text("Name") }, text = { OutlinedTextField(name, { name = it }, Modifier.byRemote(), singleLine = true) })
    }
    out?.let { m -> Sure("Stop sharing Pro with ${m.email}?", "Pro turns off on all their phones.", "Stop sharing", { out = null }) { Pro.removeMember(m) } }
    if (part) Sure("Stop using the Pro of ${s.plan}?", "It turns off on all your phones.", "Stop using it", { part = false }, Pro::leave)
    if (move) Sure("Use it with this email?", "Pro turns off on the devices that are signed in with ${Pro.elsewhere}.", "Use it here", { move = false }) { Pro.moveHere() }
    if (leave) Sure("Sign out?", if (Pro.bought) null else "Pro turns off on this ${com.sofalark.app.tv.device}.", "Sign out", { leave = false }, Pro::signOut)
    if (delete) Sure("Delete the sign-in?", "The email address and the list of devices are deleted, and Pro turns off for people you share with and on phones that didn't buy it. Pro itself stays with the buyer." + if (s.bought && s.limit > 5) " The ${s.limit - 5} extra screens you bought are lost." else "", "Delete", { delete = false }) {
        if (s.manage) Pro.deleteSignIn() else prove = "To delete the sign-in" to Pro::deleteSignIn
    }
}
@Composable private fun Sure(title: String, text: String?, yes: String, close: () -> Unit, then: () -> Unit) =
    AlertDialog(close, { TextButton({ close(); then() }) { Text(yes, color = Beak) } }, containerColor = Panel, dismissButton = { TextButton(close) { Text("Cancel") } }, title = { Text(title) }, text = text?.let { { Text(it) } })
