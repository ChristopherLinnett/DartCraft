package io.github.christopherlinnett.dartcraft

import kotlin.math.abs

/** The bridge's clock: microseconds since some chosen point, the one every preview's stats and notes measure by. */
internal fun microsNow(): Long = System.nanoTime() / NANOS_IN_A_MICRO

private const val NANOS_IN_A_MICRO = 1000L

/**
 * Which composition frame a play shows at a moment: Dart's `PreviewPlayback.timeAt` and the iOS pacer hold the same
 * rule, and an app draws its playhead from the first while the pacer draws from this.
 *
 * Frame `first + passed`, where `first` is the frame nearest to [from] and `passed` the whole composition frames
 * elapsed at [rate], counted towards zero; wrapped back to `first` at [until] when [loop], held at [until]
 * otherwise; never below frame zero.
 */
internal class PlayClock(
    private val from: Double,
    private val framesPerSecond: Double,
    private val rate: Double,
    private val until: Double?,
    private val loop: Boolean,
) {
    private val first = nearest(from * framesPerSecond)

    /** The frame for a vsync [elapsedMicros] after the one the play started at. */
    fun frameAt(elapsedMicros: Long): Long {
        val elapsed = elapsedMicros.coerceAtLeast(0)
        // Written as Dart writes it, operation for operation, so the two never disagree about a frame.
        val passed = (elapsed.toDouble() * rate * framesPerSecond / MICROS_IN_A_SECOND).toLong()
        var frame = first + passed
        if (until != null) {
            val span = nearest(until * framesPerSecond) - first
            if (span == 0L) {
                frame = first
            } else if (passed != 0L && (passed > 0) == (span > 0)) {
                // The play moves towards its end: it wraps there, or stays there.
                if (loop) {
                    frame = first + passed % span
                } else if (abs(passed) >= abs(span)) {
                    frame = first + span
                }
            }
        }
        return frame.coerceAtLeast(0)
    }

    /** The composition time of [frame], in seconds. */
    fun secondsOf(frame: Long): Double = frame / framesPerSecond

    /** Whether the play shows [frame] from now on, whatever the moment: it has reached an end it does not wrap at. */
    fun staysAt(frame: Long): Boolean {
        if (rate == 0.0) return true
        if (until == null || loop) return false
        val last = nearest(until * framesPerSecond)
        return frame == last.coerceAtLeast(0) && (last == first || (rate > 0) == (last > first))
    }

    /** How long one frame of the play stays up, in microseconds: endless for a play that stands still. */
    val periodMicros: Double = MICROS_IN_A_SECOND / (framesPerSecond * abs(rate))

    private companion object {
        const val MICROS_IN_A_SECOND = 1_000_000.0

        /**
         * The whole number nearest to [value], a half going away from zero, as Dart's `round` and Swift's go. Java's own
         * sends a half up, and adding a half to floor the sum would not do: the double below 0.5 and 0.5 make 1.
         */
        fun nearest(value: Double): Long = if (value >= 0) Math.round(value) else -Math.round(-value)
    }
}
