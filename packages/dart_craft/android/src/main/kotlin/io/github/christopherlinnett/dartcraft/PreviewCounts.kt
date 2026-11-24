package io.github.christopherlinnett.dartcraft

/**
 * What one preview's feed managed, counted since the preview was made, and how long its frames of the last second
 * took. Whoever holds it guards it.
 */
internal class PreviewCounts {
    var drawn = 0L
        private set
    var replaced = 0L
        private set
    var late = 0L
        private set

    /** When each frame of the last second was put into the texture, in microseconds, and how long it took. */
    private val renders = ArrayDeque<Pair<Long, Double>>()

    /** A frame that took [millis] was put into the texture at [atMicros]; [isLate] when it came after its period. */
    fun drew(
        atMicros: Long,
        millis: Double,
        isLate: Boolean,
    ) {
        drawn++
        if (isLate) late++
        renders.addLast(atMicros to millis)
        forgetBefore(atMicros - MICROS_IN_A_SECOND)
    }

    /** A request was replaced before it was drawn. */
    fun replaced() {
        replaced++
    }

    /** The counts, with the median render time of the second before [nowMicros], or zero when no frame was drawn in it. */
    fun message(nowMicros: Long): PreviewStatsMessage {
        forgetBefore(nowMicros - MICROS_IN_A_SECOND)
        val sorted = renders.map { it.second }.sorted()
        return PreviewStatsMessage(
            drawn = drawn,
            replaced = replaced,
            late = late,
            renderMillis = if (sorted.isEmpty()) 0.0 else sorted[sorted.size / 2],
        )
    }

    private fun forgetBefore(micros: Long) {
        while (renders.isNotEmpty() && renders.first().first < micros) renders.removeFirst()
    }

    private companion object {
        const val MICROS_IN_A_SECOND = 1_000_000L
    }
}
