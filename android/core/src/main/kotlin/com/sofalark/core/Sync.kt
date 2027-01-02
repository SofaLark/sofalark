package com.sofalark.core

import java.security.MessageDigest

/** Sync identity shared across platforms: a source fingerprint is hash(normalized address + "\n" + username), so the
 *  same provider lines up across a person's devices without the address or credentials ever leaving the device.
 *  The normalization and hash match the Swift and TypeScript versions byte for byte. */
object Sync {
    fun fingerprint(server: String, user: String): String {
        val place = server.trim().lowercase().replace(Regex("/+$"), "")
        val key = place + "\n" + user.trim()
        val d = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
        return d.joinToString("") { "%02x".format(it.toInt() and 0xff) }.take(32)
    }
}

/** The sync key for this source, or null for the demo and picked files, which have nothing to sync. */
val Source.fingerprint: String?
    get() = when (val p = place) {
        is Place.Service -> Sync.fingerprint(p.server, p.user)
        is Place.Web -> Sync.fingerprint(p.address, "")
        else -> null
    }
