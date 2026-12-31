package com.sofalark.app

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.amazon.device.iap.PurchasingListener
import com.amazon.device.iap.PurchasingService
import com.amazon.device.iap.model.*

val theShop: Shop by lazy { AmazonShop() }

/** Amazon's Appstore on a Fire TV. Its public key for this app is in assets/AppstoreAuthenticationKey.pem. */
private class AmazonShop : Shop, PurchasingListener {
    override val id = "amazon"; override val name = "Amazon"; override val account = "This Amazon account"
    override val silent = "Amazon's store didn't answer. Check your connection and that this device is signed in to your Amazon account."
    override var news: (Shop.Bought) -> Unit = {}
    private val sku = "sofalark_pro"
    private val main = Handler(Looper.getMainLooper())
    private var cost: String? = null
    private val looking = ArrayList<(Shop.Bought?) -> Unit>(); private val asking = ArrayList<(String?) -> Unit>(); private var buying: ((Shop.End) -> Unit)? = null
    private val found = ArrayList<Receipt>()

    init { PurchasingService.registerListener(app.applicationContext, this); PurchasingService.enablePendingPurchases() }

    /** Outside of its store (installed by hand) Amazon may never answer: nobody waits for ever. */
    private fun <T> patient(l: ArrayList<(T?) -> Unit>, done: (T?) -> Unit, ask: () -> Unit) {
        lateinit var f: (T?) -> Unit
        f = { x -> done(x) }
        l.add(f); if (l.size == 1) ask()
        main.postDelayed({ if (l.remove(f)) f(null) }, 15_000)
    }
    private fun <T> tell(l: ArrayList<(T?) -> Unit>, x: T?) { val all = l.toList(); l.clear(); all.forEach { it(x) } }

    override fun look(done: (Shop.Bought?) -> Unit) = patient(looking, done) { found.clear(); PurchasingService.getPurchaseUpdates(true) }
    override fun price(done: (String?) -> Unit) { cost?.let { return done(it) }; patient(asking, done) { PurchasingService.getProductData(setOf(sku)) } }
    override fun buy(a: Activity, done: (Shop.End) -> Unit) { buying = done; PurchasingService.purchase(sku) }

    private fun take(list: List<Receipt>, who: UserData?): Shop.Bought {
        val mine = list.filter { it.sku == sku }; val good = mine.firstOrNull { !it.isCanceled }
        fun proof(r: Receipt) = who?.userId?.let { "$it|${r.receiptId}" }
        if (good == null) return Shop.Bought(false, mine.firstOrNull()?.let(::proof))
        PurchasingService.notifyFulfillment(good.receiptId, FulfillmentResult.FULFILLED) // or Amazon gives the money back
        return Shop.Bought(true, proof(good))
    }
    override fun onUserDataResponse(r: UserDataResponse) {}
    override fun onProductDataResponse(r: ProductDataResponse) { main.post { if (r.requestStatus == ProductDataResponse.RequestStatus.SUCCESSFUL) cost = r.productData[sku]?.price?.ifEmpty { null }; tell(asking, cost) } }
    override fun onPurchaseUpdatesResponse(r: PurchaseUpdatesResponse) { main.post {
        if (r.requestStatus != PurchaseUpdatesResponse.RequestStatus.SUCCESSFUL) return@post tell(looking, null)
        found += r.receipts
        if (r.hasMore()) PurchasingService.getPurchaseUpdates(false) else tell(looking, take(found, r.userData))
    } }
    override fun onPurchaseResponse(r: PurchaseResponse) { main.post {
        val w = buying; buying = null
        when (r.requestStatus) {
            PurchaseResponse.RequestStatus.SUCCESSFUL -> { val b = take(listOfNotNull(r.receipt), r.userData); if (w != null) w(Shop.End(b)) else news(b) }
            PurchaseResponse.RequestStatus.ALREADY_PURCHASED -> w?.invoke(Shop.End(owned = true))
            PurchaseResponse.RequestStatus.PENDING -> w?.invoke(Shop.End(Shop.Bought(false, pending = true)))
            PurchaseResponse.RequestStatus.FAILED -> w?.invoke(Shop.End()) // also when somebody changed their mind
            else -> w?.invoke(Shop.End(failed = true))
        }
    } }
}
