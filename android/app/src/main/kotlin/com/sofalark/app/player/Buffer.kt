package com.sofalark.app.player

import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.LoadControl
import com.sofalark.app.prefs

/**
 * How much of a video is ready ahead of what is seen. More helps where the connection comes and goes, and takes longer to start.
 * A channel arrives as it is broadcast: there the wait at the start is all the head start there is, so it is what grows.
 */
enum class Buffer(val word: String) {
    NORMAL("Normal"), LARGE("Large"), XLARGE("Extra large");

    @OptIn(UnstableApi::class) fun control(live: Boolean): LoadControl = DefaultLoadControl.Builder().run {
        when (this@Buffer) { // at least, at most, before it starts, after it ran dry (milliseconds)
            NORMAL -> if (live) setBufferDurationsMs(15_000, 40_000, 1_200, 3_000) else setBufferDurationsMs(30_000, 60_000, 1_500, 4_000)
            LARGE -> if (live) setBufferDurationsMs(30_000, 60_000, 4_000, 7_000) else setBufferDurationsMs(90_000, 120_000, 2_500, 7_000)
            XLARGE -> if (live) setBufferDurationsMs(45_000, 90_000, 8_000, 12_000) else setBufferDurationsMs(180_000, 240_000, 5_000, 10_000)
        }
        // Media3 stops at about 140 MB by itself. A phone with room to spare may keep more, one without never more than half of what it has.
        if (this@Buffer != NORMAL) setTargetBufferBytes(if (this@Buffer == XLARGE) (Runtime.getRuntime().maxMemory() / 2).coerceIn(48L shl 20, 260L shl 20).toInt() else C.LENGTH_UNSET)
        build()
    }

    companion object {
        private var kept by mutableStateOf(entries.firstOrNull { it.name == prefs.getString("buffer", null) } ?: NORMAL)
        var chosen: Buffer get() = kept; set(b) { kept = b; prefs.edit().putString("buffer", b.name).apply() }
    }
}
