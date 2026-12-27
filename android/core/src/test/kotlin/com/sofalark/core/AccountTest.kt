package com.sofalark.core

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import kotlin.random.Random

/** The app's half of the sign-in against the real server code. Needs `node server/test/serve.js` (branch sign-in-live) and ACCOUNT_TEST=1. */
class AccountTest {
    private class Memory : AccountVault { override var token: String? = null; override var cache: String? = null }
    private var up = true
    private val wire = Wire { method, address, token, body ->
        if (!up) throw java.io.IOException("offline")
        val c = URL(address).openConnection() as HttpURLConnection
        c.requestMethod = method; token?.let { c.setRequestProperty("Authorization", "Bearer $it") }
        body?.let { c.doOutput = true; c.setRequestProperty("Content-Type", "application/json"); c.outputStream.use { o -> o.write(it.toByteArray()) } }
        val s = c.responseCode
        (if (s < 400) c.inputStream else c.errorStream).use { it.readBytes().decodeToString() } to s
    }
    private fun phone(v: Memory = Memory(), name: String = "Galaxy A16") = Account("http://127.0.0.1:8788", UUID.randomUUID().toString(), name, v, wire)
    private fun get(path: String) = URL("http://127.0.0.1:8789/$path").readText()
    private fun signIn(a: Account, mail: String) { a.sendCode(mail); a.signIn(mail, get("code?email=$mail")) }
    private fun refused(code: String, f: () -> Unit) { try { f(); fail("not refused: $code") } catch (e: AccountError) { assertEquals(code, e.code) } }
    private fun mail() = "a${Random.nextInt(1, Int.MAX_VALUE)}@example.com"

    @Before fun server() = assumeTrue(System.getenv("ACCOUNT_TEST") != null)

    @Test fun boughtOnAnIPhone() {
        val m = mail(); get("buyer?email=$m") // on two iPhones already
        val v = Memory(); val a = phone(v)
        assertFalse(a.allows()); assertNull(a.state)
        signIn(a, m)
        assertTrue(a.allows()); assertEquals(3, a.state!!.devices.size); assertEquals("Galaxy A16", a.state!!.devices.single { it.me }.name); assertFalse(a.state!!.owner)
        // The buyer's phones only with a code from the buyer.
        val old = a.state!!.devices.first { !it.me }
        refused("manage") { a.remove(old.id) }; assertTrue(a.signedIn)
        a.sendManageCode(); refused("code") { a.manage("abc") }
        a.manage(get("code?email=$m")); assertTrue(a.state!!.manage)
        a.rename(old.id, "Kitchen \"1\""); assertEquals("Kitchen \"1\"", a.state!!.devices.single { it.id == old.id }.name)
        // No internet: on for a month, also after a restart.
        up = false; a.refresh(); assertTrue(a.allows())
        val again = phone(v); assertEquals(a.state, again.state); assertTrue(again.allows()); assertFalse(again.allows(System.currentTimeMillis() + 31 * 86_400_000L))
        refused("offline") { a.remove(old.id) }; up = true
        a.remove(old.id); assertEquals(2, a.state!!.devices.size)
        URL("http://127.0.0.1:8788/test/skip?ms=3700000").readText() // the server sends five emails an hour to one address
        // Full: three more take the last places, the next one has to wait for room.
        val more = List(3) { phone(name = "Pixel").also { p -> signIn(p, m) } }
        assertEquals(listOf("Pixel", "Pixel (2)", "Pixel (3)"), more.last().state!!.devices.map { it.name }.filter { it.startsWith("Pixel") })
        val late = phone(); signIn(late, m); assertEquals(AccountState.Standing.FULL, late.state!!.standing); assertFalse(late.allows())
        more[0].signOut(); assertFalse(more[0].signedIn); assertNull(more[0].state)
        late.useHere(); assertTrue(late.allows())
        // Taken off the list by somebody else: signed out at the next look.
        a.refresh(); assertFalse(a.state!!.manage) // fifteen minutes only
        a.sendManageCode(); a.manage(get("code?email=$m"))
        a.remove(a.state!!.devices.first { it.name == "Pixel (2)" }.id); more[1].refresh(); assertFalse(more[1].signedIn); assertFalse(more[1].allows())
        a.delete(); assertFalse(a.signedIn); late.refresh(); assertFalse(late.signedIn)
    }

    @Test fun noProYet() {
        val a = phone(); refused("email") { a.sendCode("nothing") }
        val m = mail(); signIn(a, m)
        assertEquals(AccountState.Standing.NOPRO, a.state!!.standing); assertFalse(a.allows()); assertTrue(a.signedIn)
        refused("expired") { a.signIn(m, "123456") }; assertTrue(a.signedIn)
    }

    @Test fun strangeAnswersDontSignOut() {
        val m = mail(); get("buyer?email=$m"); val v = Memory(); signIn(phone(v), m)
        for ((text, status) in listOf("<html>Sign in to this Wi-Fi</html>" to 200, "<html>Unauthorized</html>" to 401, "" to 502, "{\"error\":\"server\"}" to 500, "[]" to 200, "{}" to 200, "{\"ok\":true}" to 200)) {
            val a = Account("http://x", "d", "n", v) { _, _, _, _ -> text to status }
            a.refresh(); assertTrue(text, a.signedIn && a.allows())
        }
    }
}
