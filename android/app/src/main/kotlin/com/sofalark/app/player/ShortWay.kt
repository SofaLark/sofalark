package com.sofalark.app.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener

/**
 * Many services send a film's address on to another server, which can take two seconds or more. A player asks three times before a
 * film begins (the start, the index at the end, the start again) and once more for every jump. Where the first answer led is
 * remembered, so that only the first one goes the long way. When the short way fails, the long one is taken again. As in the
 * iPhone app.
 */
@OptIn(UnstableApi::class)
class ShortWay(private val own: DataSource.Factory, private val film: () -> Boolean) : DataSource.Factory {
    private class Way(val from: Uri, val to: Uri)
    @Volatile private var known: Way? = null
    fun forget() { known = null }

    /** The player broke off by itself, for a jump or at the end: that says nothing about the server. */
    private fun unwanted(e: Throwable) = Thread.currentThread().isInterrupted || generateSequence(e) { it.cause }.take(6).any { it is java.io.InterruptedIOException && it !is java.net.SocketTimeoutException }

    override fun createDataSource(): DataSource = object : DataSource {
        private val x = own.createDataSource(); private var short = false
        override fun addTransferListener(l: TransferListener) = x.addTransferListener(l)
        override fun open(s: DataSpec): Long {
            val w = known?.takeIf { it.from == s.uri && film() }
            if (w != null) try { short = true; return x.open(s.withUri(w.to)) } catch (e: HttpDataSource.HttpDataSourceException) {
                if (unwanted(e)) throw e
                known = null
                try { x.close() } catch (_: java.io.IOException) { }
            }
            short = false
            val n = x.open(s)
            x.uri?.let { if (film() && it != s.uri) known = Way(s.uri, it) }
            return n
        }
        override fun read(b: ByteArray, at: Int, n: Int): Int = try { x.read(b, at, n) } catch (e: java.io.IOException) { if (short && !unwanted(e)) known = null; throw e }
        override fun getUri() = x.uri
        override fun getResponseHeaders() = x.responseHeaders
        override fun close() = x.close()
    }
}
