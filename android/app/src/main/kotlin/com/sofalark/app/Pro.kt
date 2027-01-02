package com.sofalark.app

import android.app.Activity
import android.os.Build
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.sofalark.core.Account
import com.sofalark.core.AccountError
import com.sofalark.core.History
import com.sofalark.core.AccountState
import com.sofalark.core.AccountVault
import com.sofalark.core.Wire
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Sofalark Pro: bought once at the [Shop], no subscription, and on every device with the buyer's account there. Or bought on another
 * phone, an iPhone say, and used here with a sign-in ([Account]): then this phone has one of the buyer's five places.
 * A purchase made here can be shared the same way: the server asks the shop about it.
 */
object Pro {
    /** Bought with this device's account at the shop. In the test app: the switch in Settings. */
    var bought by mutableStateOf(prefs.getBoolean("pro", false)); private set
    /** Pro is on, one way or the other. */
    val owned get() = if (signIn == null) bought else allowed
    /** The shop's name for the purchase on this device. Only the server can do something with it, by asking the shop. */
    private var token: String? = null
    /** Only a real purchase can be shared, so not in the test app. */
    private val pretend = BuildConfig.TRIAL && BuildConfig.SIGN_IN.startsWith("http://127.0.0.1")
    val canShare get() = bought && (!BuildConfig.TRIAL || pretend || asSold)
    /** The test app can look as if it were sold, to try the pages for buying and sharing. */
    private val asSold get() = BuildConfig.TRIAL && Settings.Global.getInt(app.contentResolver, "sofalark_shop", 0) == 1
    /** Signed in with an email that has Pro, but it isn't on here: there is no place left, or this phone was taken off the list. */
    val askDevices get() = !owned && signIn.let { it != null && it.standing != AccountState.Standing.NOPRO }
    var price by mutableStateOf<String?>(null); private set
    var busy by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)
    private var looked = 0L
    private val scope = MainScope()

    // MARK: sign-in

    private val account by lazy { Account(BuildConfig.SIGN_IN, deviceID(), deviceName(), Vault, SignInWire, theShop.id) }
    /** How the sign-in stands. null: not signed in. */
    var signIn by mutableStateOf(account.state); private set
    /** The household's watch profiles, and the one chosen on this device. */
    var profiles by mutableStateOf<List<Account.Profile>>(emptyList()); private set
    var profile by mutableStateOf(prefs.getString("sync.profile", null)); private set
    /** A profile can be picked/synced: Pro is on and this device is signed in. */
    val canSync get() = owned && account.signedIn
    /** The chosen profile's name, once the list is loaded. Used for the "Welcome, …" line on Home. */
    val activeProfileName get() = profile?.let { id -> profiles.firstOrNull { it.id == id }?.name }
    private var allowed by mutableStateOf(account.allows(bought))
    /** The purchase on this phone is used with this other email. */
    var elsewhere by mutableStateOf<String?>(null); private set
    /** Why the purchase on this phone can't be shared, in words. */
    var unshared by mutableStateOf<String?>(null); private set
    /** The email a code went to, and when: whoever leaves to read it finds the right page again. */
    private var sent: Pair<String, Long>? = null
    val waitingFor get() = sent?.takeIf { System.currentTimeMillis() - it.second < 10 * 60_000 }?.first

    private fun show() { signIn = account.state; allowed = account.allows(bought); elsewhere = account.elsewhere; unshared = account.unshared }
    /** Does something with the account and shows how things stand after it. Returns what went wrong, in words. */
    private suspend fun run(work: (Account) -> Unit): String? {
        busy = true
        try { return withContext(Dispatchers.IO) { try { work(account); null } catch (e: AccountError) { e.words } } } finally { busy = false; show() }
    }
    suspend fun sendCode(email: String) = run { it.sendCode(email) }.also { if (it == null) sent = email to System.currentTimeMillis() }
    suspend fun signIn(email: String, code: String) = run { it.signIn(email, code, proof()) }.also { if (it == null) { sent = null; refresh() } } // screens may be waiting for an account
    fun otherEmail() { sent = null }
    private fun proof() = if (pretend && bought) "good." + deviceID() else token
    fun moveHere() = proof()?.let { t -> change { it.move(t) } }

    // MARK: profiles & sync

    suspend fun loadProfiles() {
        if (!canSync) { profiles = emptyList(); return }
        val list = withContext(Dispatchers.IO) { try { account.profiles() } catch (e: Exception) { null } } ?: return
        profiles = list
        if (profile != null && list.none { it.id == profile }) storeProfile(null)
    }
    suspend fun createProfile(name: String) {
        val list = withContext(Dispatchers.IO) { try { account.addProfile(name) } catch (e: Exception) { null } } ?: return
        profiles = list
        if (profile == null) { storeProfile(list.lastOrNull()?.id); AppModel.syncSoon() }
    }
    suspend fun renameProfile(id: String, name: String) { withContext(Dispatchers.IO) { try { account.renameProfile(id, name) } catch (e: Exception) { null } }?.let { profiles = it } }
    suspend fun removeProfile(id: String) {
        val list = withContext(Dispatchers.IO) { try { account.removeProfile(id) } catch (e: Exception) { null } } ?: return
        profiles = list; if (profile == id) storeProfile(null)
    }
    fun choose(id: String) { storeProfile(id); AppModel.syncSoon() }
    private fun storeProfile(id: String?) { profile = id; prefs.edit().apply { if (id == null) remove("sync.profile") else putString("sync.profile", id) }.apply() }
    /** Push one source's changed items and get the profile's recent items back. Watch data only; off the main thread. */
    suspend fun syncSource(fingerprint: String, items: List<History.SyncItem>): Account.SyncReply? {
        val p = profile ?: return null
        return withContext(Dispatchers.IO) { try { account.sync(p, fingerprint, items) } catch (e: Exception) { null } }
    }
    suspend fun sendManageCode() = run { it.sendManageCode() }
    suspend fun manage(code: String) = run { it.manage(code) }
    fun remove(d: AccountState.Device) = change { it.remove(d.id) }
    fun rename(d: AccountState.Device, name: String) = change { it.rename(d.id, name) }
    fun useHere() = change { it.useHere() }
    suspend fun addMember(email: String) = run { it.addMember(email) }
    fun removeMember(m: AccountState.Member) = change { it.removeMember(m.id) }
    fun join() = change { it.join() }
    fun leave() = change { it.leave() }
    fun signOut() = change { it.signOut() }
    fun deleteSignIn() = change { it.delete() }
    private fun change(work: (Account) -> Unit) { if (!busy) scope.launch { message = run(work) } }
    /** Asks the server how things are, when this phone is signed in. Else nothing is sent anywhere. */
    fun lookAtSignIn() { scope.launch { val t = proof(); withContext(Dispatchers.IO) { account.refresh(t) }; show() } }

    /** The same after the app was removed and installed again, and of no use to any other app. */
    @android.annotation.SuppressLint("HardwareIds") private fun deviceID(): String {
        val id = Settings.Secure.getString(app.contentResolver, Settings.Secure.ANDROID_ID)
            ?: prefs.getString("device", null) ?: java.util.UUID.randomUUID().toString().also { prefs.edit().putString("device", it).apply() }
        return java.security.MessageDigest.getInstance("SHA-256").digest("sofalark:$id".toByteArray()).take(16).joinToString("") { "%02x".format(it) }
    }
    private fun deviceName() = Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME)?.trim()?.ifEmpty { null } ?: Build.MODEL ?: "Android phone"

    // MARK: the shop

    val shop: Shop get() = theShop
    init { if (!BuildConfig.TRIAL) { theShop.news = { take(it, false) }; theShop.paid = ::deliver } }
    private fun noShop() { busy = false; message = shop.silent }

    /** A phone keeps an app for days: looks again when Sofalark is opened, at most once an hour. */
    fun lookAgain() { val n = System.currentTimeMillis(); if (n - looked > 3600_000) { looked = n; refresh(); lookAtSignIn() } }

    fun refresh(loud: Boolean = false) {
        if (BuildConfig.TRIAL) { if (loud) message = "This is the test app. Pro is switched on and off in Settings."; return }
        if (loud) busy = true
        shop.look { b ->
            if (loud) busy = false
            if (b != null) { take(b, true); if (loud && !bought && message == null) message = "${shop.account} hasn't bought Sofalark Pro." } else if (loud) noShop()
        }
    }
    /** [all]: this is everything the account has, so nothing in it means that Pro was refunded. */
    private fun take(b: Shop.Bought, all: Boolean) {
        if (b.pro) {
            token = b.proof
            set(true)
            if (signIn?.bought == false) lookAtSignIn() // signed in before it was bought, or before the server knew the shop
        } else {
            if (b.pending) message = "Your payment is on its way. Pro turns on by itself once it's there."
            if (all) {
                token = null; set(false)
                // The money went back: the server hears it from here, if it hasn't yet.
                b.proof?.let { p -> if (signIn?.bought == true) scope.launch { withContext(Dispatchers.IO) { account.gaveBack(p) }; show() } }
            }
        }
    }
    private fun set(v: Boolean) { bought = v; prefs.edit().putBoolean("pro", v).apply(); show() }

    fun load() { if (asSold) price = "US$21.99"; if (!BuildConfig.TRIAL && price == null) shop.price { price = it } }
    /** A purchase whose window was closed without a word must not keep somebody from signing in. */
    fun toSignIn() { if (buying) { buying = false; busy = false }; Go.to(Spot.SignIn) }
    private var buying = false
    fun buy(a: Activity) {
        if (busy) return
        message = null
        if (BuildConfig.TRIAL) { message = "This is the test app, so nothing can be bought here. Switch Pro on in Settings to try it."; return }
        busy = true; buying = true
        shop.buy(a) { e ->
            if (buying) busy = false; buying = false
            if (e.bought != null) take(e.bought, false) else if (e.owned) refresh() else if (e.failed) message = "${shop.name} couldn't finish the purchase. Check your connection and try again in a moment."
        }
    }
    // MARK: extra screens

    /** For the buyer only: whoever Pro is shared with uses the buyer's screens. */
    val mayAddScreens get() = owned && (canShare || signIn?.bought == true) && signIn?.plan == null
    var screenPrices by mutableStateOf<Map<Int, String>>(emptyMap()); private set
    /** The shop was asked and has said what it has to say. */
    var pricesAsked by mutableStateOf(false); private set
    fun loadScreens() {
        if (BuildConfig.TRIAL) { screenPrices = (1..SCREENS_AT_ONCE).associateWith { "CA$%d.00".format(it * 5) }; pricesAsked = true }
        else shop.screenPrices { screenPrices = it; pricesAsked = true }
    }
    private val delivering = HashSet<String>()
    /** Gives the server what was paid for. Until it says yes the shop keeps the purchase open, and it comes here again with the next look. */
    private fun deliver(s: Shop.Screens) {
        if (signIn == null || !delivering.add(s.proof)) return
        busy = true // nobody pays twice while the first screens are on their way
        scope.launch {
            val e = withContext(Dispatchers.IO) { try { account.addScreens(s.proof); null } catch (e: AccountError) { e } }
            delivering.remove(s.proof); busy = false
            if (e == null || e.code == "refunded" || e.code == "linked") s.delivered()
            message = when (e?.code) {
                null -> null
                "refunded" -> "These screens were refunded."
                "linked" -> "These screens are already used with another email."
                else -> "You've paid, but Sofalark's sign-in can't add the screens right now. That happens by itself the next time you open Sofalark with a connection."
            }
            show()
        }
    }
    fun buyScreens(a: Activity, count: Int) {
        if (busy || signIn == null) return
        message = null
        if (BuildConfig.TRIAL) { if (pretend) deliver(Shop.Screens("screens$count." + java.util.UUID.randomUUID().toString().filter { it != '-' }) {}) else message = "This is the test app, so nothing can be bought here."; return }
        busy = true
        shop.buyScreens(a, count) { p ->
            if (delivering.isEmpty()) busy = false
            if (p == Shop.Paid.LATER) message = "Your payment is on its way. The screens are added by themselves once it's there."
            if (p == Shop.Paid.FAILED) message = "${shop.name} couldn't finish the purchase. Check your connection and try again in a moment."
        }
    }

    /** Only in the app called "Sofalark Test". */
    fun tryOut(v: Boolean) { if (BuildConfig.TRIAL) set(v) }
}

/** The sign-in's key goes where the passwords are; how it stood is no secret. */
private object Vault : AccountVault {
    override var token: String?
        get() = Secrets.get("account")
        set(v) { Secrets.set("account", v) }
    override var cache: String?
        get() = prefs.getString("account", null)
        set(v) { prefs.edit().putString("account", v).apply() }
}
private val SignInWire = Wire { method, address, token, body ->
    val c = URL(address).openConnection() as HttpURLConnection
    try {
        c.requestMethod = method; c.connectTimeout = 15_000; c.readTimeout = 15_000; c.instanceFollowRedirects = false; c.useCaches = false
        c.setRequestProperty("User-Agent", Net.agent)
        token?.let { c.setRequestProperty("Authorization", "Bearer $it") }
        body?.let { b -> c.doOutput = true; c.setRequestProperty("Content-Type", "application/json"); c.outputStream.use { it.write(b.toByteArray()) } }
        val status = c.responseCode
        val text = (if (status < 400) c.inputStream else c.errorStream)?.use { it.readBytes().decodeToString() } ?: ""
        text to status
    } finally { c.disconnect() }
}
