package com.sofalark.core

import java.io.ByteArrayInputStream
import java.io.IOException

/** How a sign-in stands: the server's own words, the same ones the iPhone app gets. */
data class AccountState(
    /** Partly hidden ("o•••n@example.com"): a phone Pro is shared with sees it too. */
    val email: String, val limit: Int,
    /** This phone showed the store's receipt for the purchase. */
    val owner: Boolean,
    /** May change the list right now. */
    val manage: Boolean,
    val standing: Standing, val devices: List<Device>
) {
    enum class Standing { ACTIVE, FULL, REMOVED, NOPRO }
    data class Device(val id: String, val name: String, val added: Long, val seen: Long, val me: Boolean)

    companion object {
        /** null: not a state, which is what the server answers when this phone is signed out. */
        fun of(m: Map<*, *>): AccountState? {
            val s = Standing.entries.firstOrNull { it.name.lowercase() == m["state"] } ?: return null
            return AccountState(m["email"] as? String ?: return null, Json.int(m["limit"]) ?: return null, m["owner"] == true, m["manage"] == true, s,
                Json.list(m["devices"]).mapNotNull { d -> Device(d["id"] as? String ?: return@mapNotNull null, d["name"] as? String ?: "Device", Json.long(d["added"]) ?: 0, Json.long(d["seen"]) ?: 0, d["me"] == true) })
        }
    }
}

class AccountError(val code: String) : Exception(code) {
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
        "gone" -> "That device is already off the list."
        else -> "Something went wrong on our side. Try again in a while."
    }
}

/** Where the sign-in is kept: the phone's Keystore in the app, memory in the tests. */
interface AccountVault { var token: String?; var cache: String? }

/** One question to the server: the answer's text and its status. Throws an IOException when nothing answers. */
fun interface Wire { fun ask(method: String, address: String, token: String?, body: String?): Pair<String, Int> }

/**
 * Sofalark's optional sign-in: one purchase, five places, on any phone the buyer signs in on. The server is in the repository's `server/`.
 * Without a sign-in nothing here talks to it. Everything waits for the network and one call waits for the other: never on the main thread.
 */
class Account(private val base: String, private val device: String, private val name: String, private val vault: AccountVault, private val wire: Wire) {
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
    /** Whether Pro is on by this sign-in. Without an answer from the server it stays on for a month. */
    fun allows(now: Long = System.currentTimeMillis()) = kept.let { it != null && it.state.standing == AccountState.Standing.ACTIVE && now - it.at < PATIENCE }

    /** On every start: how do things stand? Silence and strange answers change nothing. */
    @Synchronized fun refresh() { if (signedIn) try { ask("GET", "me") } catch (e: AccountError) { } }

    @Synchronized fun sendCode(email: String) { call("POST", "code", mapOf("email" to email), signed = false) }
    @Synchronized fun signIn(email: String, code: String) {
        val m = call("POST", "signin", mapOf("email" to email, "code" to code, "device" to device, "name" to name, "platform" to "android"), signed = false)
        vault.token = m["token"] as? String ?: throw AccountError("server")
        if (vault.token == null) throw AccountError("server") // the phone couldn't keep it
        keep(m)
    }

    @Synchronized fun remove(id: String) = ask("POST", "devices/remove", mapOf("id" to id))
    @Synchronized fun rename(id: String, name: String) = ask("POST", "devices/rename", mapOf("id" to id, "name" to name))
    @Synchronized fun useHere() = ask("POST", "here", emptyMap())
    @Synchronized fun sendManageCode() { call("POST", "manage/code", emptyMap()) }
    @Synchronized fun manage(code: String) = ask("POST", "manage", mapOf("code" to code))
    @Synchronized fun signOut() = ask("POST", "signout", emptyMap())
    /** The email address, the list and every sign-in are deleted on the server. */
    @Synchronized fun delete() = ask("POST", "delete", emptyMap())

    private fun ask(method: String, path: String, body: Map<String, Any>? = null) = keep(call(method, path, body))
    private fun keep(m: Map<*, *>) {
        val s = AccountState.of(m)
        if (s == null) { if (m["state"] == "signedout") forget(); return }
        val k = Kept(System.currentTimeMillis(), s); kept = k
        vault.cache = Json.write(mapOf("at" to k.at, "state" to m.filterKeys { it != "token" }))
    }
    private fun forget() { vault.token = null; vault.cache = null; kept = null }

    private fun parse(s: String): Any? = Json.parse(ByteArrayInputStream(s.toByteArray()))
    private fun call(method: String, path: String, body: Map<String, Any>?, signed: Boolean = true): Map<*, *> {
        val t = if (signed) vault.token ?: throw AccountError("signedout") else null
        val (text, status) = try { wire.ask(method, "$base/v1/$path", t, body?.let(Json::write)) } catch (e: IOException) { throw AccountError("offline") }
        // Only the server's own words count: a Wi-Fi's login page or a proxy's error must not sign anybody out.
        val m = try { parse(text) as? Map<*, *> } catch (e: IOException) { null } ?: throw AccountError("offline")
        if (status in 200..299) return m
        val e = m["error"] as? String ?: throw AccountError("offline")
        if (e == "signedout" && signed) forget()
        throw AccountError(e)
    }

    companion object { const val PATIENCE = 30L * 86_400_000 }
}
