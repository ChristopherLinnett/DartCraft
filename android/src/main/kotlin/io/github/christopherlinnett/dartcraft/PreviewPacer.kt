package io.github.christopherlinnett.dartcraft

import android.os.Handler
import android.os.HandlerThread
import android.view.Choreographer

/** A play's pacer: something that tells each vsync until it is stopped. */
fun interface Pacer {
    /** Ends the pacer and its thread. Nothing is told after this returns from the pacer's own thread. */
    fun stop()
}

/** Starts a pacer for one play. */
fun interface Pacers {
    /**
     * Tells [onVsync] the time of every vsync, in microseconds on the clock of `System.nanoTime`, on a thread of
     * the pacer's own, for as long as it answers true and the pacer is not stopped.
     */
    fun start(onVsync: (Long) -> Boolean): Pacer
}

/** The name every pacer's thread has: what a profile shows, and what a test that counts them reads. */
const val PACER_THREAD_NAME = "dart-craft-preview-pacer"

/**
 * A thread of its own with its own `Choreographer`, for each play. The main thread is the thread Dart's UI runs
 * on, so a pacer there would miss every vsync the UI is busy through, and a play would stutter with the app.
 */
internal object ChoreographerPacers : Pacers {
    private const val NANOS_IN_A_MICRO = 1000L

    override fun start(onVsync: (Long) -> Boolean): Pacer {
        val thread = HandlerThread(PACER_THREAD_NAME).apply { start() }
        val handler = Handler(thread.looper)
        var stopped = false
        val callback =
            object : Choreographer.FrameCallback {
                override fun doFrame(frameTimeNanos: Long) {
                    // Read and written on the pacer's thread alone: a stop is posted to it.
                    if (stopped || !onVsync(frameTimeNanos / NANOS_IN_A_MICRO)) return
                    Choreographer.getInstance().postFrameCallback(this)
                }
            }
        handler.post { Choreographer.getInstance().postFrameCallback(callback) }
        return Pacer {
            handler.post {
                stopped = true
                Choreographer.getInstance().removeFrameCallback(callback)
                thread.quitSafely()
            }
        }
    }
}
