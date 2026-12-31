package com.sofalark.app.player

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.upstream.DefaultAllocator
import com.sofalark.core.HeadStart

/** A film that comes in slowly loads ahead before it runs: the player asks [ready] whether it may. */
object Ahead {
    /** What the viewer reads meanwhile. null: nothing to say. */
    var words by mutableStateOf<String?>(null); private set
    var part by mutableFloatStateOf(0f); private set
    private val main = Handler(Looper.getMainLooper())

    // Everything below belongs to the thread that plays, but for [now].
    private var since = 0L; private var asked = 0L; private var had = 0.0; private var bytes = 0L; private var told = 0L
    @Volatile private var now = false; @Volatile private var fresh = true

    /** Somebody doesn't want to wait. */
    fun playNow() { now = true; words = null }
    /** Another film, or another place in it. */
    fun reset() { fresh = true; now = false; words = null; part = 0f }

    internal fun ready(has: Double, again: Boolean): Boolean {
        val t = SystemClock.elapsedRealtime()
        // It is asked many times a second while it waits: a gap means that it has played since.
        if (fresh || t - asked > 3000) { fresh = false; now = false; since = t; had = has; bytes = Playback.arrived.get(); told = 0 }
        asked = t
        val took = (t - since) / 1000.0
        if (now || HeadStart.go(took, has, had, again)) {
            if (took >= 5) Log.i("Sofalark", "runs with %.0f s in hand after %.1f s".format(has, took))
            main.post { words = null; part = 0f }
            return true
        }
        if (took >= 5 && t - told > 500) {
            val first = told == 0L; told = t
            val w = if (first) HeadStart.words(Playback.arrived.get() - bytes, took, has - had) else null; val p = HeadStart.part(took, has).toFloat()
            main.post { if (!now && !fresh) { w?.let { words = it }; part = p } }
        }
        return false
    }
}

/** As usual, but a film also has to have its head start. When no more fits in (or no more comes), the player runs without asking. */
@OptIn(UnstableApi::class)
class FilmControl(least: Int, most: Int, start: Int, again: Int, bytes: Int) :
    DefaultLoadControl(DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE), least, most, start, again, bytes, DEFAULT_PRIORITIZE_TIME_OVER_SIZE_THRESHOLDS, DEFAULT_BACK_BUFFER_DURATION_MS, DEFAULT_RETAIN_BACK_BUFFER_FROM_KEYFRAME) {
    override fun shouldStartPlayback(p: LoadControl.Parameters) = super.shouldStartPlayback(p) && Ahead.ready(p.bufferedDurationUs / 1e6 / p.playbackSpeed, p.rebuffering)
}
