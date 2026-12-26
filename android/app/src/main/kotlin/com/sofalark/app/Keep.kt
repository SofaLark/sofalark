package com.sofalark.app

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

val app: SofalarkApp get() = SofalarkApp.it
val prefs: SharedPreferences by lazy { app.getSharedPreferences("settings", Context.MODE_PRIVATE) }

/** The app's own files. */
object Disk {
    val own: File by lazy { File(app.filesDir, "sofalark").apply { mkdirs() } }
    val cache: File by lazy { File(app.cacheDir, "sources").apply { mkdirs() } }
    fun age(f: File): Long = if (f.exists()) System.currentTimeMillis() - f.lastModified() else Long.MAX_VALUE
}

/** Passwords and the lock's code: locked with a key that this phone's Keystore never gives out. */
object Secrets {
    private const val NAME = "sofalark"
    private val file by lazy { app.getSharedPreferences("secrets", Context.MODE_PRIVATE) }
    private fun key(): SecretKey {
        val s = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (s.getKey(NAME, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
    @Synchronized fun get(name: String): String? = try {
        file.getString(name, null)?.let { t ->
            val b = Base64.decode(t, Base64.NO_WRAP)
            Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12)); String(doFinal(b, 12, b.size - 12)) }
        }
    } catch (e: Exception) { null } // the phone lost its key: the viewer types the password again
    @Synchronized fun set(name: String, value: String?): Boolean = try {
        if (value == null) file.edit().remove(name).apply()
        else Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.ENCRYPT_MODE, key()); file.edit().putString(name, Base64.encodeToString(iv + doFinal(value.toByteArray()), Base64.NO_WRAP)).apply() }
        true
    } catch (e: Exception) { false }
}
