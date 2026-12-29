package com.sofalark.app

import android.app.Activity
import android.os.Build
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.android.billingclient.api.*
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.sofalark.core.Account
import com.sofalark.core.AccountError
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
 * Sofalark Pro: bought once at Google Play, no subscription, and on every phone with the buyer's Google account. Or bought on another
 * phone, an iPhone say, and used here with a sign-in ([Account]): then this phone has one of the buyer's five places.
 * A purchase made here can be shared the same way: the server asks Google Play about it.
 */
object Pro {
    private const val ID = "pro"
    /** Bought with this phone's Google account. In the test app: the switch in Settings. */
    var bought by mutableStateOf(prefs.getBoolean("pro", false)); private set
    /** Pro is on, one way or the other. */
    val owned get() = if (signIn == null) bought else allowed
    /** Google Play's name for the purchase on this phone. Only the server can do something with it, by asking Google. */
    private var token: String? = null
    /** Only a real purchase can be shared, so not in the test app. */
    private val pretend = BuildConfig.TRIAL && BuildConfig.SIGN_IN.startsWith("http://127.0.0.1")
    val canShare get() = bought && (!BuildConfig.TRIAL || pretend)
    /** Signed in with an email that has Pro, but it isn't on here: there is no place left, or this phone was taken off the list. */
    val askDevices get() = !owned && signIn.let { it != null && it.standing != AccountState.Standing.NOPRO }
    var price by mutableStateOf<String?>(null); private set
    var busy by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)
    private var product: ProductDetails? = null
    private var looked = 0L
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val scope = MainScope()

    // MARK: sign-in

    private val account by lazy { Account(BuildConfig.SIGN_IN, deviceID(), deviceName(), Vault, SignInWire) }
    /** How the sign-in stands. null: not signed in. */
    var signIn by mutableStateOf(account.state); private set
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
    suspend fun signIn(email: String, code: String) = run { it.signIn(email, code, proof()) }.also { if (it == null) sent = null }
    fun otherEmail() { sent = null }
    private fun proof() = if (pretend && bought) "good." + deviceID() else token
    fun moveHere() = proof()?.let { t -> change { it.move(t) } }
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

    // MARK: Google Play

    private val client: BillingClient by lazy {
        BillingClient.newBuilder(app).enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build()).enableAutoServiceReconnection()
            .setListener { r, list -> main.post {
                busy = false
                when (r.responseCode) {
                    BillingResponseCode.OK -> take(list ?: emptyList(), false)
                    BillingResponseCode.USER_CANCELED -> {}
                    BillingResponseCode.ITEM_ALREADY_OWNED -> refresh()
                    else -> message = "Google Play couldn't finish the purchase. Try again in a moment."
                }
            } }.build()
    }

    /** With Google Play ready: does [work]; else says so when somebody is waiting for it. */
    private fun ready(loud: Boolean, work: () -> Unit) {
        if (client.isReady) return work()
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(r: BillingResult) { main.post { if (r.responseCode == BillingResponseCode.OK) work() else if (loud) noShop() } }
            override fun onBillingServiceDisconnected() {}
        })
    }
    private fun noShop() { busy = false; message = "Google Play didn't answer. Check your connection and that you're signed in to the Play Store." }

    /** A phone keeps an app for days: looks again when Sofalark is opened, at most once an hour. */
    fun lookAgain() { val n = System.currentTimeMillis(); if (n - looked > 3600_000) { looked = n; refresh(); lookAtSignIn() } }

    fun refresh(loud: Boolean = false) {
        if (BuildConfig.TRIAL) { if (loud) message = "This is the test app. Pro is switched on and off in Settings."; return }
        if (loud) busy = true
        ready(loud) {
            client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.INAPP).build()) { r, list -> main.post {
                busy = false
                if (r.responseCode == BillingResponseCode.OK) { take(list, true); if (loud && !bought && message == null) message = "This Google account hasn't bought Sofalark Pro." } else if (loud) noShop()
            } }
        }
    }
    /** [all]: this is everything the account has, so nothing in it means that Pro was refunded. */
    private fun take(list: List<Purchase>, all: Boolean) {
        val mine = list.filter { ID in it.products }
        val done = mine.firstOrNull { it.purchaseState == Purchase.PurchaseState.PURCHASED }
        if (done != null) {
            token = done.purchaseToken
            set(true)
            if (signIn?.bought == false) lookAtSignIn() // signed in before it was bought, or before the server knew Google Play
            // Google gives the money back after three days when an app doesn't say it got the purchase.
            if (!done.isAcknowledged) client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(done.purchaseToken).build()) {}
        } else {
            if (mine.any { it.purchaseState == Purchase.PurchaseState.PENDING }) message = "Your payment is on its way. Pro turns on by itself once it's there."
            if (all) { token = null; set(false) }
        }
    }
    private fun set(v: Boolean) { bought = v; prefs.edit().putBoolean("pro", v).apply(); show() }

    fun load(then: (() -> Unit)? = null) {
        if (BuildConfig.TRIAL) return
        if (product != null) { then?.invoke(); return }
        ready(then != null) {
            val q = QueryProductDetailsParams.newBuilder().setProductList(listOf(QueryProductDetailsParams.Product.newBuilder().setProductId(ID).setProductType(ProductType.INAPP).build())).build()
            client.queryProductDetailsAsync(q) { r, found -> main.post {
                product = found.productDetailsList.firstOrNull().takeIf { r.responseCode == BillingResponseCode.OK }
                price = product?.oneTimePurchaseOfferDetails?.formattedPrice
                if (product != null) then?.invoke() else if (then != null) noShop()
            } }
        }
    }
    fun buy(a: Activity) {
        if (busy) return
        message = null
        if (BuildConfig.TRIAL) { message = "This is the test app, so nothing can be bought here. Switch Pro on in Settings to try it."; return }
        busy = true
        load {
            val p = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(product!!).build()
            val r = client.launchBillingFlow(a, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(p)).build())
            if (r.responseCode != BillingResponseCode.OK) { busy = false; if (r.responseCode == BillingResponseCode.ITEM_ALREADY_OWNED) refresh() else noShop() }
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
