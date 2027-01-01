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
        assertTrue(a.allows()); assertEquals(3, a.state!!.devices.size); assertEquals("Galaxy A16", a.state!!.devices.single { it.me }.name); assertTrue(a.state!!.admin)
        val old = a.state!!.devices.first { !it.me }
        a.sendManageCode(); refused("code") { a.manage("abc") }
        a.manage(get("code?email=$m")); assertTrue(a.state!!.manage)
        a.rename(old.id, "Kitchen \"1\""); assertEquals("Kitchen \"1\"", a.state!!.devices.single { it.id == old.id }.name)
        // No internet: on for a month, also after a restart.
        up = false; a.refresh(); assertTrue(a.allows())
        val again = phone(v); assertEquals(a.state, again.state); assertTrue(again.allows()); assertFalse(again.allows(now = System.currentTimeMillis() + 31 * 86_400_000L))
        refused("offline") { a.remove(old.id) }; up = true
        a.remove(old.id); assertEquals(2, a.state!!.devices.size)
        URL("http://127.0.0.1:8788/test/skip?ms=3700000").readText() // the server sends five emails an hour to one address
        // Full: three more take the last places, the next one has to wait for room.
        val more = List(3) { phone(name = "Pixel").also { p -> signIn(p, m) } }
        assertEquals(listOf("Pixel", "Pixel (2)", "Pixel (3)"), more.last().state!!.devices.map { it.name }.filter { it.startsWith("Pixel") })
        val late = phone(); signIn(late, m); assertEquals(AccountState.Standing.FULL, late.state!!.standing); assertFalse(late.allows())
        more[0].signOut(); assertFalse(more[0].signedIn); assertNull(more[0].state)
        late.useHere(); assertTrue(late.allows())
        // Taken off the list on another phone: off at the next look, and still the buyer's.
        a.refresh()
        a.remove(a.state!!.devices.first { it.name == "Pixel (2)" }.id); more[1].refresh(); assertEquals(AccountState.Standing.REMOVED, more[1].state!!.standing); assertFalse(more[1].allows())
        a.delete(); assertFalse(a.signedIn); late.refresh(); assertFalse(late.signedIn)
    }

    @Test fun extraScreens() {
        val m = mail(); get("buyer?email=$m"); val v = Memory(); val a = phone(v); signIn(a, m); assertEquals(5, a.state!!.limit); assertEquals(5, a.state!!.screens)
        val two = "screens2." + UUID.randomUUID().toString().replace("-", "")
        up = false; refused("offline") { a.addScreens(two) }; up = true
        a.addScreens(two); assertEquals(7, a.state!!.limit); assertEquals(3, a.state!!.screens); assertEquals(6, a.state!!.most)
        a.addScreens(two); assertEquals(7, a.state!!.limit); assertEquals(a.state, phone(v).state)
        val fire = Account("http://127.0.0.1:8788", UUID.randomUUID().toString(), "Fire TV", Memory(), wire, "amazon"); signIn(fire, m)
        fire.addScreens("buyer1234=|screens3.${UUID.randomUUID()}"); assertEquals(10, fire.state!!.limit); assertEquals(0, fire.state!!.screens)
        refused("receipt") { a.addScreens("good." + UUID.randomUUID().toString().replace("-", "")) }
        val friend = "f" + mail(); a.addMember(friend); val f = phone(); signIn(f, friend); assertEquals(10, f.state!!.limit); assertNull(f.state!!.screens)
        refused("member") { f.addScreens("screens1." + UUID.randomUUID().toString().replace("-", "")) }
        get("void?token=$two"); a.refresh(); assertEquals(8, a.state!!.limit) // money back
    }

    @Test fun sharedByEmail() {
        val m = mail(); val e = mail(); get("buyer?email=$m"); val a = phone(); signIn(a, m)
        assertEquals(emptyList<Any>(), a.state!!.members); refused("self") { a.addMember(m) }; refused("email") { a.addMember("nothing") }
        a.addMember(" $e "); assertEquals(false, a.state!!.members!!.single().joined)
        val v = Memory(); val f = phone(v, "Sam's phone"); signIn(f, e)
        assertTrue(f.allows()); assertNull(f.state!!.members); assertNotNull(f.state!!.plan); assertEquals(listOf("Sam's phone"), f.state!!.devices.map { it.name }); assertEquals(4, f.state!!.used)
        assertEquals(f.state, phone(v).state) // after a restart
        refused("member") { f.addMember(mail()) }; refused("gone") { f.remove(a.state!!.devices[0].id) }
        a.refresh(); assertEquals(1, a.state!!.members!!.single().devices); assertEquals(e, a.state!!.devices.last().who)
        a.removeMember(a.state!!.members!![0].id); f.refresh(); assertFalse(f.allows()); assertTrue(f.signedIn)
        a.addMember(e); f.refresh(); assertNotNull(f.state!!.invite); f.join(); assertTrue(f.allows()); f.leave(); assertFalse(f.allows())
    }

    @Test fun boughtAtGooglePlay() {
        val t = "good.${Random.nextInt(1, Int.MAX_VALUE)}.aaaaaaaaaaaaaaaaaaaa"; val m = mail(); val a = phone()
        a.sendCode(m); a.signIn(m, get("code?email=$m"), t)
        assertTrue(a.state!!.bought); assertTrue(a.state!!.admin); assertEquals(1, a.state!!.used); assertTrue(a.allows(true)); assertTrue(a.allows(true, System.currentTimeMillis() + 60 * 86_400_000L))
        val e = mail(); a.addMember(e); val f = phone(); signIn(f, e); assertTrue(f.allows())
        // The same purchase with another email: told, and moved when the buyer wants it.
        val b = phone(); val n = mail(); b.sendCode(n); b.signIn(n, get("code?email=$n"), t)
        assertNotNull(b.elsewhere); assertNull(b.unshared); assertFalse(b.state!!.bought); assertTrue("bought on this phone all the same", b.allows(true)); assertFalse(b.allows())
        b.move(t); assertNull(b.elsewhere); assertTrue(b.state!!.admin); a.refresh(); assertFalse(a.state!!.bought)
        f.refresh(); assertTrue("who it is shared with comes along", f.allows())
        // Its place given away: off here too, until it is wanted back.
        b.remove(b.state!!.devices.single { it.me }.id); assertFalse(b.allows(true)); b.useHere(); assertTrue(b.allows(true))
        // Money back.
        get("void?token=$t"); b.refresh(t); assertFalse(b.state!!.bought); assertNotNull(b.unshared); f.refresh(); assertFalse(f.allows())
    }

    @Test fun googleDoesntAnswer() {
        val t = "good.${Random.nextInt(1, Int.MAX_VALUE)}.bbbbbbbbbbbbbbbbbbbb"; val m = mail(); val a = phone()
        get("google?up=0"); try { a.sendCode(m); a.signIn(m, get("code?email=$m"), t); assertTrue(a.signedIn); assertNotNull(a.unshared); assertTrue(a.allows(true)); assertFalse(a.allows()) } finally { get("google?up=1") }
        a.refresh(t); assertNull(a.unshared); assertTrue(a.state!!.bought) // comes right by itself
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
            val a = Account("http://x", "d", "n", v, { _, _, _, _ -> text to status })
            a.refresh(); assertTrue(text, a.signedIn && a.allows())
        }
    }
}
