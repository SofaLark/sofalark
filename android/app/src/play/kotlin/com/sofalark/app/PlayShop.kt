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

    private val client: BillingClient by lazy {
        BillingClient.newBuilder(app).enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build()).enableAutoServiceReconnection()
            .setListener { r, list -> main.post {
                val w = waiting; waiting = null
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
    private fun take(list: List<Purchase>): Shop.Bought {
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
    override fun buy(a: Activity, done: (Shop.End) -> Unit) = price {
        val x = product ?: return@price done(Shop.End(failed = true))
        waiting = done
        val r = client.launchBillingFlow(a, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(x).build())).build())
        if (r.responseCode != BillingResponseCode.OK) { waiting = null; done(if (r.responseCode == BillingResponseCode.ITEM_ALREADY_OWNED) Shop.End(owned = true) else Shop.End(failed = true)) }
    }
}
