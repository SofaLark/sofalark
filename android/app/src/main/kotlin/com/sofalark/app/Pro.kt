package com.sofalark.app

import android.app.Activity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.android.billingclient.api.*
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType

/** Sofalark Pro: bought once at Google Play, no subscription. It is on every phone with the buyer's Google account. */
object Pro {
    private const val ID = "pro"
    var owned by mutableStateOf(prefs.getBoolean("pro", false)); private set
    var price by mutableStateOf<String?>(null); private set
    var busy by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)
    private var product: ProductDetails? = null
    private var looked = 0L
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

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
    fun lookAgain() { val n = System.currentTimeMillis(); if (n - looked > 3600_000) { looked = n; refresh() } }

    fun refresh(loud: Boolean = false) {
        if (BuildConfig.TRIAL) { if (loud) message = "This is the test app. Pro is switched on and off in Settings."; return }
        if (loud) busy = true
        ready(loud) {
            client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.INAPP).build()) { r, list -> main.post {
                busy = false
                if (r.responseCode == BillingResponseCode.OK) { take(list, true); if (loud && !owned && message == null) message = "This Google account hasn't bought Sofalark Pro." } else if (loud) noShop()
            } }
        }
    }
    /** [all]: this is everything the account has, so nothing in it means that Pro was refunded. */
    private fun take(list: List<Purchase>, all: Boolean) {
        val mine = list.filter { ID in it.products }
        val done = mine.firstOrNull { it.purchaseState == Purchase.PurchaseState.PURCHASED }
        if (done != null) {
            set(true)
            // Google gives the money back after three days when an app doesn't say it got the purchase.
            if (!done.isAcknowledged) client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(done.purchaseToken).build()) {}
        } else {
            if (mine.any { it.purchaseState == Purchase.PurchaseState.PENDING }) message = "Your payment is on its way. Pro turns on by itself once it's there."
            if (all) set(false)
        }
    }
    private fun set(v: Boolean) { owned = v; prefs.edit().putBoolean("pro", v).apply() }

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
