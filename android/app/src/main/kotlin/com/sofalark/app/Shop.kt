package com.sofalark.app

import android.app.Activity

/**
 * Where Sofalark Pro is sold: Google Play, or Amazon on a Fire TV. Each app has one of them inside (src/play, src/amazon: `theShop`).
 * Everything is called and answered on the main thread.
 */
interface Shop {
    /** How the sign-in server calls it. */
    val id: String
    val name: String
    /** "This Google account" */
    val account: String
    /** What to say when it doesn't answer. */
    val silent: String

    /** What this account has bought. [proof]: what the server can ask the shop about, also when the money went back. */
    class Bought(val pro: Boolean, val proof: String? = null, val pending: Boolean = false)
    /** How buying ended. [bought] is null when it didn't. */
    class End(val bought: Bought? = null, val owned: Boolean = false, val failed: Boolean = false)

    /** Something was bought while nobody waited for it, as when a payment goes through later. */
    var news: (Bought) -> Unit
    /** null: the shop didn't answer. */
    fun look(done: (Bought?) -> Unit)
    /** The price as the shop writes it, or null. */
    fun price(done: (String?) -> Unit)
    fun buy(a: Activity, done: (End) -> Unit)

    /**
     * Extra screens that are paid for and not delivered yet. They come here after buying and with every [look], until [delivered] is called:
     * the shop then forgets about them, so only once the server has them. Money for what is never delivered goes back by itself.
     */
    class Screens(val proof: String, val delivered: () -> Unit)
    enum class Paid { YES, LATER, NO, FAILED }
    var paid: (Screens) -> Unit
    /** What one, two, three… screens cost, as the shop writes it. Empty: it didn't answer, or doesn't sell them. */
    fun screenPrices(done: (Map<Int, String>) -> Unit)
    fun buyScreens(a: Activity, count: Int, done: (Paid) -> Unit)
}

/** The most that can be bought in one go: each number is a product of its own at the shops. */
const val SCREENS_AT_ONCE = 5
