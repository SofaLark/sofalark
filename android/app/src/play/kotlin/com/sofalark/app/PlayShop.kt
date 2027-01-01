package com.sofalark.app

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.android.billingclient.api.*
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType

val theShop: Shop by lazy { PlayShop() }

private class PlayShop : Shop {
    override val id = "google"; override val name = "Google Play"; override val account = "This Google account"
    override val silent = "Google Play didn't answer. Check your connection and that you're signed in to the Play Store."
    override var news: (Shop.Bought) -> Unit = {}
    private val ID = "pro"
    private val main = Handler(Looper.getMainLooper())
    private var product: ProductDetails? = null
    private var waiting: ((Shop.End) -> Unit)? = null
    override var paid: (Shop.Screens) -> Unit = {}
    private val SCREENS = "screens_"
    private var packs = emptyMap<Int, ProductDetails>()
    private var waitingForScreens: ((Shop.Paid) -> Unit)? = null

    private val client: BillingClient by lazy {
        BillingClient.newBuilder(app).enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build()).enableAutoServiceReconnection()
            .setListener { r, list -> main.post {
                val w = waiting; waiting = null
                waitingForScreens?.let { s ->
                    waitingForScreens = null
                    val b = take(list ?: emptyList()); if (b.pro) news(b) // what was bought is delivered from there
                    val mine = list.orEmpty().filter(::isScreens)
                    when (r.responseCode) {
                        BillingResponseCode.OK -> s(if (mine.any { it.purchaseState == Purchase.PurchaseState.PURCHASED }) Shop.Paid.YES else if (mine.isNotEmpty()) Shop.Paid.LATER else Shop.Paid.NO)
                        BillingResponseCode.USER_CANCELED -> s(Shop.Paid.NO)
                        BillingResponseCode.ITEM_ALREADY_OWNED -> { look {}; s(Shop.Paid.YES) } // paid before and never delivered: now
                        else -> s(Shop.Paid.FAILED)
                    }
                    return@post
                }
                when (r.responseCode) {
                    BillingResponseCode.OK -> { val b = take(list ?: emptyList()); if (w != null) w(Shop.End(b)) else if (b.pro) news(b) }
                    BillingResponseCode.USER_CANCELED -> w?.invoke(Shop.End())
                    BillingResponseCode.ITEM_ALREADY_OWNED -> w?.invoke(Shop.End(owned = true))
                    else -> w?.invoke(Shop.End(failed = true))
                }
            } }.build()
    }
    private fun ready(then: (Boolean) -> Unit) {
        if (client.isReady) return then(true)
        client.startConnection(object : BillingClientStateListener {
            private var told = false // a connection can come back later: only the first time counts
            override fun onBillingSetupFinished(r: BillingResult) { main.post { if (!told) { told = true; then(r.responseCode == BillingResponseCode.OK) } } }
            override fun onBillingServiceDisconnected() {}
        })
    }
    private fun isScreens(p: Purchase) = p.products.any { it.startsWith(SCREENS) }
    private fun take(list: List<Purchase>): Shop.Bought {
        for (p in list) if (isScreens(p) && p.purchaseState == Purchase.PurchaseState.PURCHASED) paid(Shop.Screens(p.purchaseToken) {
            client.consumeAsync(ConsumeParams.newBuilder().setPurchaseToken(p.purchaseToken).build()) { _, _ -> }
        })
        val mine = list.filter { ID in it.products }
        val done = mine.firstOrNull { it.purchaseState == Purchase.PurchaseState.PURCHASED } ?: return Shop.Bought(false, pending = mine.any { it.purchaseState == Purchase.PurchaseState.PENDING })
        // Google gives the money back after three days when an app doesn't say it got the purchase.
        if (!done.isAcknowledged) client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(done.purchaseToken).build()) {}
        return Shop.Bought(true, done.purchaseToken)
    }
    override fun look(done: (Shop.Bought?) -> Unit) = ready { ok ->
        if (!ok) done(null) else client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.INAPP).build()) { r, list -> main.post { done(if (r.responseCode == BillingResponseCode.OK) take(list) else null) } }
    }
    override fun price(done: (String?) -> Unit) {
        product?.let { return done(it.oneTimePurchaseOfferDetails?.formattedPrice) }
        ready { ok ->
            if (!ok) return@ready done(null)
            val q = QueryProductDetailsParams.newBuilder().setProductList(listOf(QueryProductDetailsParams.Product.newBuilder().setProductId(ID).setProductType(ProductType.INAPP).build())).build()
            client.queryProductDetailsAsync(q) { r, found -> main.post { product = found.productDetailsList.firstOrNull().takeIf { r.responseCode == BillingResponseCode.OK }; done(product?.oneTimePurchaseOfferDetails?.formattedPrice) } }
        }
    }
    override fun screenPrices(done: (Map<Int, String>) -> Unit) {
        fun tell() = done(packs.mapNotNull { (n, p) -> p.oneTimePurchaseOfferDetails?.formattedPrice?.let { n to it } }.toMap())
        if (packs.isNotEmpty()) return tell()
        ready { ok ->
            if (!ok) return@ready done(emptyMap())
            val all = (1..SCREENS_AT_ONCE).map { QueryProductDetailsParams.Product.newBuilder().setProductId("$SCREENS$it").setProductType(ProductType.INAPP).build() }
            client.queryProductDetailsAsync(QueryProductDetailsParams.newBuilder().setProductList(all).build()) { r, found -> main.post {
                if (r.responseCode == BillingResponseCode.OK) packs = found.productDetailsList.mapNotNull { p -> p.productId.removePrefix(SCREENS).toIntOrNull()?.let { it to p } }.toMap()
                tell()
            } }
        }
    }
    override fun buyScreens(a: Activity, count: Int, done: (Shop.Paid) -> Unit) = screenPrices {
        val x = packs[count] ?: return@screenPrices done(Shop.Paid.FAILED)
        waitingForScreens = done
        val r = client.launchBillingFlow(a, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(x).build())).build())
        if (r.responseCode != BillingResponseCode.OK) { // it may have told the listener already
            waitingForScreens?.let { w -> waitingForScreens = null; if (r.responseCode == BillingResponseCode.ITEM_ALREADY_OWNED) { look {}; w(Shop.Paid.YES) } else w(Shop.Paid.FAILED) }
        }
    }
    override fun buy(a: Activity, done: (Shop.End) -> Unit) = price {
        val x = product ?: return@price done(Shop.End(failed = true))
        waiting = done
        val r = client.launchBillingFlow(a, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(x).build())).build())
        if (r.responseCode != BillingResponseCode.OK) { waiting = null; done(if (r.responseCode == BillingResponseCode.ITEM_ALREADY_OWNED) Shop.End(owned = true) else Shop.End(failed = true)) }
    }
}
