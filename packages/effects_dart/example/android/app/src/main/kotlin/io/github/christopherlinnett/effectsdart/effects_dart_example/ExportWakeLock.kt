package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.os.PowerManager

/** The one thing of Android's wake lock the export's rule needs, so the rule runs on a JVM that has no Android. */
interface WakeLockHandle {
    /** Whether the lock is held now. */
    val isHeld: Boolean

    /** Takes the lock, which Android frees by itself after [timeoutMillis], counted from now if it was held already. */
    fun acquire(timeoutMillis: Long)

    /** Lets the lock go. */
    fun release()
}

/**
 * The partial wake lock an export holds: a foreground service keeps the process alive, not the CPU awake, and a phone
 * off its charger with the screen off suspends the CPU in the middle of a render that holds nothing. The screen stays
 * free to sleep. The lock is taken with a timeout as a backstop that frees the CPU even if the process is wedged and
 * never lets go, and every report of the export's progress takes it again, which starts the backstop anew: so an export
 * that goes on keeps the lock however long it is, and one that no longer does is left the backstop and no more.
 */
class ExportWakeLock(
    private val handle: WakeLockHandle,
    private val backstopMillis: Long = BACKSTOP_MILLIS,
) {
    /** Takes the lock, or starts the backstop of the one already held anew. One [letGo] lets go of it either way. */
    fun hold() = handle.acquire(backstopMillis)

    /** Lets the lock go however the export ended; letting go of one that is not held is no error. */
    fun letGo() {
        if (handle.isHeld) handle.release()
    }

    companion object {
        /**
         * Thirty minutes. The engine reports as it writes frames, and the longest gap between two reports measured was 0.2
         * seconds (a 1920 by 1080 export with four full-frame blurs, on an emulator), so the backstop is renewed far more
         * often than it runs out. An export whose single frame takes longer than this loses the lock, with the service
         * still in the foreground, and the CPU may then sleep with the screen off until the next report takes it again.
         */
        const val BACKSTOP_MILLIS = 30 * 60 * 1000L

        /** The lock of [power] named [tag], not reference counted: however often it was taken, a release lets go. */
        fun of(
            power: PowerManager,
            tag: String,
        ): ExportWakeLock {
            val lock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, tag).apply { setReferenceCounted(false) }
            return ExportWakeLock(
                object : WakeLockHandle {
                    override val isHeld get() = lock.isHeld

                    override fun acquire(timeoutMillis: Long) = lock.acquire(timeoutMillis)

                    override fun release() = lock.release()
                },
            )
        }
    }
}
