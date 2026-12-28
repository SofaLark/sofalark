package com.sofalark.app.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.SeekPoint
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.extractor.text.SubtitleParser

/** The player's own readers, with [SeekAnyway] around the one for .mkv. */
@OptIn(UnstableApi::class)
class Readers(private val own: DefaultExtractorsFactory) : ExtractorsFactory {
    private fun dress(a: Array<Extractor>) = Array(a.size) { i -> if (a[i].underlyingImplementation is MatroskaExtractor) SeekAnyway(a[i]) else a[i] }
    override fun createExtractors() = dress(own.createExtractors())
    override fun createExtractors(uri: Uri, headers: Map<String, List<String>>) = dress(own.createExtractors(uri, headers))
    override fun setSubtitleParserFactory(f: SubtitleParser.Factory): ExtractorsFactory { own.setSubtitleParserFactory(f); return this }
    @Deprecated("Media3's own") @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun experimentalSetTextTrackTranscodingEnabled(on: Boolean): ExtractorsFactory { own.experimentalSetTextTrackTranscodingEnabled(on); return this }
    override fun experimentalSetCodecsToParseWithinGopSampleDependencies(codecs: Int): ExtractorsFactory { own.experimentalSetCodecsToParseWithinGopSampleDependencies(codecs); return this }
}

/**
 * An .mkv has an index at its end that says where in the file each minute is. Some have none, or the server sends the wrong
 * bytes for it, and Media3 then can't jump: every try begins the film again. But the film is made of pieces ("clusters") of a
 * few seconds that carry their time. So: guess where the minute is, read the time there, guess better, and go on from the last
 * piece before it.
 */
@OptIn(UnstableApi::class)
class SeekAnyway(private val own: Extractor) : Extractor {
    private var size = C.LENGTH_UNSET.toLong(); private var at = 0L
    private var length = 0L
    /** Time to place, of the pieces seen so far. null: the film has its own index, or can't be jumped in at all. */
    private var seen: java.util.TreeMap<Long, Long>? = null
    private var wanted = C.TIME_UNSET; private var tries = 0; private var scanned = 0L
    private var settled = false
    /** Where this look began, and the place after which only later pieces begin. */
    private var began = -1L; private var limit = 0L

    override fun sniff(input: ExtractorInput) = own.sniff(input)
    override fun getSniffFailureDetails() = own.sniffFailureDetails
    override fun getUnderlyingImplementation(): Extractor = own.underlyingImplementation
    override fun release() = own.release()
    override fun init(out: ExtractorOutput) = own.init(object : ExtractorOutput by out {
        override fun seekMap(m: SeekMap) {
            val d = m.durationUs
            // An index that ends long before the film does is as good as none.
            val whole = m.isSeekable && (d == C.TIME_UNSET || d < 60 * SECOND || m.getSeekPoints(d).first.timeUs > d / 2)
            if (whole || d == C.TIME_UNSET || d <= 0 || size <= 0) { out.seekMap(m); return }
            length = d; seen = java.util.TreeMap<Long, Long>().apply { put(0, if (m.isSeekable) m.getSeekPoints(0).first.position else at) }
            out.seekMap(Guess())
        }
    })
    private inner class Guess : SeekMap {
        override fun isSeekable() = true
        override fun getDurationUs() = length
        override fun getSeekPoints(t: Long) = SeekMap.SeekPoints(SeekPoint(t, guess(t)))
    }

    /** Where the film is likely to be a little before [t]. */
    private fun guess(t: Long): Long {
        val s = seen ?: return 0; val aim = t - 6 * SECOND
        if (aim <= 0) return s.firstEntry()!!.value
        val a = s.floorEntry(aim)!!; val b = s.higherEntry(aim)
        val (bt, bp) = if (b != null) b.key to b.value else maxOf(length, aim + SECOND) to size
        return a.value + ((bp - a.value).toDouble() * (aim - a.key) / (bt - a.key)).toLong()
    }

    override fun seek(position: Long, timeUs: Long) {
        own.seek(position, timeUs)
        val s = seen
        wanted = if (s != null) timeUs else C.TIME_UNSET
        tries = 0; scanned = 0; began = -1; limit = size
        settled = s != null && position <= s.firstEntry()!!.value
    }

    override fun read(input: ExtractorInput, to: PositionHolder): Int {
        size = input.length; at = input.position
        if (wanted == C.TIME_UNSET) return own.read(input, to)
        return look(input, to)
    }

    private val b = ByteArray(16 * 1024)
    private fun look(input: ExtractorInput, to: PositionHolder): Int {
        val s = seen!!
        if (began < 0) began = input.position
        input.resetPeekPosition()
        var n = 0
        while (n < b.size) { val r = input.peek(b, n, b.size - n); if (r < 0) break; n += r }
        var i = 0
        while (i + HEAD <= n) {
            if (b[i] == 0x1F.toByte()) { val t = time(b, i); if (t >= 0) { input.skipFully(i); return found(t, input, to) } }
            i++
        }
        if (n < b.size || scanned > FAR) { // the end, or nothing for a long way: from the best place known
            if (settled) return Extractor.RESULT_END_OF_INPUT
            settled = true; scanned = 0
            return go(s.floorEntry(wanted)!!.value, to)
        }
        input.skipFully(i); scanned += i
        return Extractor.RESULT_CONTINUE
    }
    /** At the beginning of a piece. */
    private fun found(t: Long, input: ExtractorInput, to: PositionHolder): Int {
        val s = seen!!; val here = input.position
        val again = s.put(t, here) != null
        tries++; scanned = 0
        if (settled || t <= wanted && wanted - t < 12 * SECOND) { wanted = C.TIME_UNSET; return Extractor.RESULT_CONTINUE }
        if (t > wanted) limit = minOf(limit, began)
        val best = s.floorEntry(wanted)!!.value
        var g = guess(wanted)
        if (t > wanted && (again || g >= limit)) g = (best + limit) / 2 // the same piece once more: halfway to the best one before it
        // Nothing worth looking at between the last piece before that time and the first one after it.
        if (tries >= 10 || g <= best || limit - best < 64 * 1024) { settled = true; g = best }
        return go(g, to)
    }
    private fun go(place: Long, to: PositionHolder): Int { began = -1; to.position = place; return Extractor.RESULT_SEEK }

    private companion object {
        const val SECOND = 1_000_000L
        const val HEAD = 48
        const val FAR = 48L * 1024 * 1024
        /** The time of the piece that begins at [i], or -1 when none does. Time is counted in milliseconds, as nearly every file has it. */
        fun time(b: ByteArray, i: Int): Long {
            fun u(k: Int) = b[k].toInt() and 0xff
            if (u(i + 1) != 0x43 || u(i + 2) != 0xB6 || u(i + 3) != 0x75) return -1
            var k = i + 4
            if (u(k) == 0) return -1
            k += Integer.numberOfLeadingZeros(u(k)) - 24 + 1
            while (true) { // a checksum or some padding may come first
                if (k + 11 > i + HEAD) return -1
                if (u(k) == 0xE7) break
                if (u(k) == 0xBF || u(k) == 0xEC) { if (u(k + 1) and 0x80 == 0) return -1; k += 2 + (u(k + 1) and 0x7f) } else return -1
            }
            val n = u(k + 1) and 0x7f
            if (u(k + 1) and 0x80 == 0 || n !in 1..8) return -1
            var t = 0L; for (j in 0 until n) t = t shl 8 or u(k + 2 + j).toLong()
            return if (t < 0 || t > 360_000_000) -1 else t * 1000
        }
    }
}
