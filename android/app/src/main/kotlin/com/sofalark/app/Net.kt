package com.sofalark.app

import com.sofalark.core.Fetcher
import com.sofalark.core.SourceError
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.SSLException

/** The app's one way to the network, apart from the player and the pictures. Never on the main thread. */
object Net : Fetcher {
    val agent = "Sofalark/" + BuildConfig.VERSION_NAME.substringBefore('-') + " (Android)"

    override fun open(address: String): InputStream {
        try {
            var at = address
            repeat(8) {
                val url = try { URL(at) } catch (e: java.net.MalformedURLException) { throw SourceError.BadAddress }
                val c = url.openConnection() as? HttpURLConnection ?: throw SourceError.BadAddress
                c.connectTimeout = 20_000; c.readTimeout = 45_000
                c.instanceFollowRedirects = false // it wouldn't go from http to https
                c.setRequestProperty("User-Agent", agent)
                if (url.path.endsWith("xmltv.php")) c.setRequestProperty("Cache-Control", "no-cache")
                url.userInfo?.let { c.setRequestProperty("Authorization", "Basic " + android.util.Base64.encodeToString(java.net.URLDecoder.decode(it, "UTF-8").toByteArray(), android.util.Base64.NO_WRAP)) }
                val code = c.responseCode
                when {
                    code in 300..399 && c.getHeaderField("Location") != null -> { at = URL(url, c.getHeaderField("Location")).toString(); c.disconnect() }
                    code in 200..299 -> return object : FilterInputStream(c.inputStream) { override fun close() { try { super.close() } finally { c.disconnect() } } }
                    else -> { c.disconnect(); throw if (code == 401 || code == 403) SourceError.WrongLogin else SourceError.Server(code) }
                }
            }
            throw SourceError.Offline("it sends us round in circles")
        } catch (e: IOException) { throw plain(e) }
    }

    fun plain(e: Throwable): Exception = when (e) {
        is SourceError -> e
        is SocketTimeoutException -> SourceError.Offline("it took too long to answer")
        is UnknownHostException -> SourceError.Offline(if (online()) "no server with this name" else "this phone is offline")
        is SSLException -> SourceError.Offline("its security certificate isn't valid")
        is IOException -> SourceError.Offline(if (!online()) "this phone is offline" else "the connection was refused or broke off")
        is IllegalArgumentException -> SourceError.BadAddress
        is Exception -> e
        else -> Exception(e)
    }
    private fun online(): Boolean {
        val m = app.getSystemService(android.net.ConnectivityManager::class.java) ?: return true
        return m.getNetworkCapabilities(m.activeNetwork)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
    }
}
