package io.github.christopherlinnett.dartcraft

import android.os.Handler
import android.os.Looper

/** Where the sender does its sending: the main thread, the only one Flutter takes a message for Dart from. */
fun interface MainThread {
    /** Runs [work] on the main thread, no sooner than [delayMillis] from now. */
    fun post(
        delayMillis: Long,
        work: Runnable,
    )
}

/** The app's main looper. */
object MainLooper : MainThread {
    private val handler by lazy { Handler(Looper.getMainLooper()) }

    override fun post(
        delayMillis: Long,
        work: Runnable,
    ) {
        handler.postDelayed(work, delayMillis)
    }
}

/**
 * The one place a job event is sent to Dart.
 *
 * An engine reports progress on its own thread, as often as it likes. Flutter takes a message for Dart on the
 * main thread alone, and on Android a send from any other throws, so every send is posted to [main]. A job gets
 * at most one event every [INTERVAL_MILLIS]: a report that comes sooner waits, and a newer one replaces it, so a
 * fast export never floods the UI isolate with reports nobody could draw.
 *
 * A job is sent for from [follow] to [forget], the moments it begins and ends: a report for any other job is
 * dropped, so nothing is sent for a job once it has ended, whatever its engine still reports.
 *
 * A job's answer is never sent here: it is the reply of the call that runs the job.
 */
class JobEventSender(
    private val main: MainThread = MainLooper,
    private val now: () -> Long = { System.nanoTime() / NANOS_IN_A_MILLI },
) : JobEventsStreamHandler() {
    /** Set by Flutter on the main thread, and read there by every send. */
    @Volatile private var sink: PigeonEventSink<JobEventMessage>? = null

    private class Beat {
        var newest: JobEventMessage? = null
        var sentAt: Long? = null
        var waiting = false
    }

    /** What each running job has still to send, and when it last sent. Guarded by itself. */
    private val beats = HashMap<Long, Beat>()

    override fun onListen(
        p0: Any?,
        sink: PigeonEventSink<JobEventMessage>,
    ) {
        this.sink = sink
    }

    override fun onCancel(p0: Any?) {
        sink = null
    }

    /** Begins sending for [job], which is about to run. */
    fun follow(job: Long) {
        synchronized(beats) { beats[job] = Beat() }
    }

    /** Hands [event] over to be sent, from whatever thread the engine reports on. */
    fun post(event: JobEventMessage) {
        val wait =
            synchronized(beats) {
                val beat = beats[event.job] ?: return
                beat.newest = event
                // A send is already on its way to the main thread: it takes this event instead of the one it was
                // posted for.
                if (beat.waiting) return
                beat.waiting = true
                beat.sentAt?.let { (it + INTERVAL_MILLIS - now()).coerceAtLeast(0) } ?: 0
            }
        main.post(wait) { send(event.job) }
    }

    /**
     * Drops what [job] has still to send, and whatever is reported for it later: it has ended, and its answer is
     * what Dart hears next.
     */
    fun forget(job: Long) {
        synchronized(beats) { beats.remove(job) }
    }

    private fun send(job: Long) {
        val event =
            synchronized(beats) {
                val beat = beats[job] ?: return
                beat.waiting = false
                beat.sentAt = now()
                beat.newest.also { beat.newest = null }
            }
        // Nobody listens between a restart of Dart and its next listen: the event is dropped.
        if (event != null) sink?.success(event)
    }

    private companion object {
        /** One frame of a 60 Hz screen: no screen shows a job's progress more often. */
        const val INTERVAL_MILLIS = 16L
        const val NANOS_IN_A_MILLI = 1_000_000L
    }
}
