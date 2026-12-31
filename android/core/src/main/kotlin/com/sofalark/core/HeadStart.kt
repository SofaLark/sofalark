package com.sofalark.core

/**
 * When a film may run. One that comes in fast starts at once; one that doesn't first loads ahead for a while, or it would stop again
 * and again. The same rules as in the iPhone app.
 */
object HeadStart {
    const val ENOUGH = 40.0
    const val PATIENCE = 45.0
    /**
     * @param took seconds since the first of it was here  @param has seconds of the film in hand  @param had the same, at the beginning
     * @param again it stood still by itself: go on only with a bit more in hand
     */
    fun go(took: Double, has: Double, had: Double, again: Boolean): Boolean {
        val speed = (has - had) / maxOf(took, .1)
        return has >= ENOUGH || took >= PATIENCE || has >= 20 && (!again || took < 3) || took > .7 && speed >= 2 && has >= 5 || took >= 3 && speed >= 1.25 && has >= 6
    }
    /** For the bar the viewer sees. */
    fun part(took: Double, has: Double) = maxOf(has / ENOUGH, took / PATIENCE).coerceIn(0.0, 1.0)

    /** What to tell somebody who waits. [bytes] came in within [took] seconds and hold [seconds] of the film. */
    fun words(bytes: Long, took: Double, seconds: Double): String {
        val has = bytes * 8e-6 / maxOf(took, .1); val needs = if (seconds > .5) bytes * 8e-6 / seconds else 0.0
        fun word(v: Double) = if (v < 9.95) String.format(java.util.Locale.US, "%.1f", v) else String.format(java.util.Locale.US, "%.0f", v)
        return if (needs > 0 && has < needs * 1.15) "This video comes in too slowly: about ${word(has)} of the ${word(needs)} Mbit/s it needs. The server it comes from or your connection is slow right now."
        else "This video comes in slowly. The server it comes from or your connection is slow right now."
    }
}
