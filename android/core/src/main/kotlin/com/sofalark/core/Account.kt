package com.sofalark.core

import java.io.ByteArrayInputStream
import java.io.IOException

/** How a sign-in stands: the server's own words, the same ones the iPhone app gets. */
data class AccountState(
    /** Whose sign-in this is. Partly hidden ("o•••n@example.com"). */
    val email: String, val limit: Int,
    /** This phone showed the store's receipt for the purchase. */
    val owner: Boolean,
    /** May change the list right now. */
    val manage: Boolean,
    val standing: Standing, val devices: List<Device>,
    /** Places in use, other people's too: [devices] shows somebody Pro is shared with only their own. */
    val used: Int = devices.size,
    /** This phone may add and remove people. */
    val admin: Boolean = false,
    /** null: not this phone's business. */
    val members: List<Member>? = null, val most: Int = 4,
    /** Who shares Pro with this email, partly hidden. */
    val plan: String? = null,
    /** Somebody added this email to their Pro; it waits for a yes. */
    val invite: String? = null,
    /** This email has a purchase of its own, from either store. */
    val bought: Boolean = false,
    /** How many screens the buyer can still add. null: this phone may not add any. */
    val screens: Int? = null
) {
    enum class Standing { ACTIVE, FULL, REMOVED, NOPRO }
    data class Device(val id: String, val name: String, val added: Long, val seen: Long, val me: Boolean,
        /** The email of whoever uses it. Only the buyer sees this, and only for other people's phones. */
        val who: String? = null)
    /** Somebody the buyer shares Pro with. They sign in with this email of their own. */
    data class Member(val id: String, val email: String, val joined: Boolean, val devices: Int)

    companion object {
        /** null: not a state, which is what the server answers when this phone is signed out. */
        fun of(m: Map<*, *>): AccountState? {
            val s = Standing.entries.firstOrNull { it.name.lowercase() == m["state"] } ?: return null
            val devices = Json.list(m["devices"]).mapNotNull { d -> Device(d["id"] as? String ?: return@mapNotNull null, d["name"] as? String ?: "Device", Json.long(d["added"]) ?: 0, Json.long(d["seen"]) ?: 0, d["me"] == true, d["who"] as? String) }
            return AccountState(m["email"] as? String ?: return null, Json.int(m["limit"]) ?: return null, m["owner"] == true, m["manage"] == true, s, devices,
                Json.int(m["used"]) ?: devices.size, m["admin"] == true,
                if (m["members"] == null) null else Json.list(m["members"]).mapNotNull { x -> Member(x["id"] as? String ?: return@mapNotNull null, x["email"] as? String ?: return@mapNotNull null, x["joined"] == true, Json.int(x["devices"]) ?: 0) },
                Json.int(m["most"]) ?: 4, m["plan"] as? String, m["invite"] as? String, m["bought"] == true, Json.int(m["screens"]))
        }
    }
}

class AccountError(val code: String, val email: String? = null, private val shop: String = "Google Play") : Exception(code) {
    val words: String get() = when (code) {
        "offline" -> "Sofalark's sign-in can't be reached. Check your connection and try again."
        "email" -> "That doesn't look like an email address."
        "code" -> "That's not the code. Look for the newest email from Sofalark."
        "expired" -> "That code no longer works. Ask for a new one."
        "slow" -> "That was a lot of tries. Wait an hour and try again."
        "busy" -> "Too many people are signing in today. Try again tomorrow; Pro stays on where it is."
        "mail" -> "The email couldn't be sent. Check the address and try again."
        "signedout" -> "This phone is no longer signed in."
        "manage" -> "Changing the devices needs a new code from the buyer's email."
        "self" -> "That's your own email. Add the email of someone else."
        "members" -> "You already share Pro with the most people possible. Remove someone first."
        "nopro", "member" -> "Only the person who has Sofalark Pro can do that."
        "gone" -> "That is already off the list."
        "store" -> "$shop can't confirm your purchase right now. Pro stays on here. Try sharing it again later."
        "receipt" -> "$shop doesn't confirm this purchase, so it can't be shared. Write to us if that's wrong."
        "refunded" -> "This purchase was refunded, so it can't be shared."
        else -> "Something went wrong on our side. Try again in a while."
    }
}

/** Where the sign-in is kept: the phone's Keystore in the app, memory in the tests. */
interface AccountVault { var token: String?; var cache: String? }

/** One question to the server: the answer's text and its status. Throws an IOException when nothing answers. */
fun interface Wire { fun ask(method: String, address: String, token: String?, body: String?): Pair<String, Int> }

/**
 * Sofalark's optional sign-in: one purchase, five places and more when extra screens are bought, on any phone of the buyer and of the people they add by email. The server is in the repository's `server/`.
 * Without a sign-in nothing here talks to it. Everything waits for the network and one call waits for the other: never on the main thread.
 */
class Account(private val base: String, private val device: String, private val name: String, private val vault: AccountVault, private val wire: Wire, private val shop: String = "google") {
    private class Kept(val at: Long, val state: AccountState)
    @Volatile private var kept: Kept? = null

    init {
        if (vault.token != null) kept = try {
            val m = Json.map(vault.cache?.let(::parse))
            AccountState.of(m?.get("state") as Map<*, *>)?.let { Kept(Json.long(m["at"])!!, it) }
        } catch (e: Exception) { null }
    }

    val signedIn: Boolean get() = vault.token != null
    val state: AccountState? get() = kept?.state
    /** The purchase on this phone is already used with this other email. */
    @Volatile var elsewhere: String? = null; private set
    /** Why the purchase on this phone couldn't be tied to the sign-in, in words. */
    @Volatile var unshared: String? = null; private set

    /**
     * Whether Pro is on by this sign-in. Without an answer from the server it stays on for a month.
     * [bought]: this phone has Google Play's purchase; it isn't switched off for our silence, only when its place was given away.
     */
    fun allows(bought: Boolean = false, now: Long = System.currentTimeMillis()) = kept.let { it != null && when (it.state.standing) {
        AccountState.Standing.ACTIVE -> bought || now - it.at < PATIENCE
        AccountState.Standing.NOPRO -> bought
        else -> false
    } }

    /** On every start: how do things stand? Silence and strange answers change nothing. [purchase]: Google Play's token, when this phone has one. */
    @Synchronized fun refresh(purchase: String? = null) {
        if (signedIn) try { ask("GET", "me"); if (purchase != null && state?.bought == false) attach(purchase) } catch (e: AccountError) { }
    }

    /** The shop gave the money back: the server asks it about [purchase], and then Pro is over on the other devices too. */
    @Synchronized fun gaveBack(purchase: String) { if (signedIn) try { ask("POST", "purchase", mapOf(shop to purchase)) } catch (e: AccountError) { if (e.code == "refunded") try { ask("GET", "me") } catch (e: AccountError) { } } }

    @Synchronized fun sendCode(email: String) { call("POST", "code", mapOf("email" to email, "v" to 2), signed = false) }
    @Synchronized fun signIn(email: String, code: String, purchase: String? = null) {
        val m = call("POST", "signin", mapOf("email" to email, "code" to code, "device" to device, "name" to name, "platform" to "android", "v" to 2), signed = false)
        vault.token = m["token"] as? String ?: throw AccountError("server")
        if (vault.token == null) throw AccountError("server") // the phone couldn't keep it
        elsewhere = null; unshared = null
        keep(m)
        if (purchase != null) attach(purchase) // signed in either way: what is wrong with the purchase is told apart
    }
    private fun attach(purchase: String, move: Boolean = false) {
        try { ask("POST", "purchase", mapOf(shop to purchase, "move" to move)); elsewhere = null; unshared = null }
        catch (e: AccountError) { if (e.code == "linked") elsewhere = e.email ?: "another email" else unshared = e.words }
    }
    /** Use the purchase with this email from now on, and no longer with the other one. */
    @Synchronized fun move(purchase: String) = attach(purchase, true)

    @Synchronized fun remove(id: String) = ask("POST", "devices/remove", mapOf("id" to id))
    @Synchronized fun rename(id: String, name: String) = ask("POST", "devices/rename", mapOf("id" to id, "name" to name))
    @Synchronized fun useHere() = ask("POST", "here", emptyMap())
    @Synchronized fun sendManageCode() { call("POST", "manage/code", emptyMap()) }
    @Synchronized fun manage(code: String) = ask("POST", "manage", mapOf("code" to code, "v" to 2))
    /** Shares Pro with whoever signs in with this email. Nothing is sent to them. */
    @Synchronized fun addMember(email: String) = ask("POST", "members/add", mapOf("email" to email))
    @Synchronized fun removeMember(id: String) = ask("POST", "members/remove", mapOf("id" to id))
    /** Extra screens: [purchase] is what the shop gave for them. The same one may be shown twice; it counts once. */
    @Synchronized fun addScreens(purchase: String) = ask("POST", "screens", mapOf(shop to purchase))
    @Synchronized fun join() = ask("POST", "members/join", emptyMap())
    @Synchronized fun leave() = ask("POST", "members/leave", emptyMap())
    @Synchronized fun signOut() = ask("POST", "signout", emptyMap())
    /** The email address, the list and every sign-in are deleted on the server. */
    @Synchronized fun delete() = ask("POST", "delete", emptyMap())

    // profiles & sync

    data class Profile(val id: String, val name: String, val created: Long)
    data class SyncReply(val items: List<History.SyncItem>, val more: Boolean)

    @Synchronized fun profiles(): List<Profile> = readProfiles(call("GET", "profiles", null))
    @Synchronized fun addProfile(name: String): List<Profile> = readProfiles(call("POST", "profiles", mapOf("name" to name)))
    @Synchronized fun renameProfile(id: String, name: String): List<Profile> = readProfiles(call("POST", "profiles/rename", mapOf("id" to id, "name" to name)))
    @Synchronized fun removeProfile(id: String): List<Profile> = readProfiles(call("POST", "profiles/remove", mapOf("id" to id)))
    private fun readProfiles(m: Map<*, *>) = Json.list(m["profiles"]).mapNotNull { p ->
        Profile(p["id"] as? String ?: return@mapNotNull null, p["name"] as? String ?: return@mapNotNull null, Json.long(p["created"]) ?: 0)
    }

    /** Sends this device's changed items for one profile and source (the source as its fingerprint) and returns the
     *  profile's recent items to merge back. Watch data only — no address or credentials go up. */
    @Synchronized fun sync(profile: String, source: String, items: List<History.SyncItem>): SyncReply {
        val wireItems = items.map { mapOf("item" to it.item, "fav" to it.fav, "place" to it.place, "done" to it.done, "kind" to it.kind, "seen" to it.seen, "at" to it.at) }
        val m = call("POST", "sync", mapOf("profile" to profile, "source" to source, "items" to wireItems))
        val list = Json.list(m["items"]).mapNotNull { x ->
            History.SyncItem(x["item"] as? String ?: return@mapNotNull null, x["fav"] == true, Json.double(x["place"]) ?: 0.0, x["done"] == true,
                x["kind"] as? String ?: "", Json.long(x["seen"]) ?: 0, Json.long(x["at"]) ?: 0)
        }
        return SyncReply(list, m["more"] == true)
    }

    private fun ask(method: String, path: String, body: Map<String, Any>? = null) = keep(call(method, path, body))
    private fun keep(m: Map<*, *>) {
        val s = AccountState.of(m)
        if (s == null) { if (m["state"] == "signedout") forget(); return }
        val k = Kept(System.currentTimeMillis(), s); kept = k
        vault.cache = Json.write(mapOf("at" to k.at, "state" to m.filterKeys { it != "token" }))
    }
    private fun forget() { vault.token = null; vault.cache = null; kept = null; elsewhere = null; unshared = null }

    private fun parse(s: String): Any? = Json.parse(ByteArrayInputStream(s.toByteArray()))
    private fun call(method: String, path: String, body: Map<String, Any>?, signed: Boolean = true): Map<*, *> {
        val t = if (signed) vault.token ?: throw AccountError("signedout") else null
        val (text, status) = try { wire.ask(method, "$base/v1/$path", t, body?.let(Json::write)) } catch (e: IOException) { throw AccountError("offline") }
        // Only the server's own words count: a Wi-Fi's login page or a proxy's error must not sign anybody out.
        val m = try { parse(text) as? Map<*, *> } catch (e: IOException) { null } ?: throw AccountError("offline")
        if (status in 200..299) return m
        val e = m["error"] as? String ?: throw AccountError("offline")
        if (e == "signedout" && signed) forget()
        throw AccountError(e, m["email"] as? String, if (shop == "amazon") "Amazon" else "Google Play")
    }

    companion object { const val PATIENCE = 30L * 86_400_000 }
}
