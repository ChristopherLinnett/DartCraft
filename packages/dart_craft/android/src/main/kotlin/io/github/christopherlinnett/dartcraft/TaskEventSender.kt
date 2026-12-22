package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.ffi.core.TaskEvent

/**
 * The one place a word of an engine's background tasks is sent to Dart: each task that lands, with its record, and
 * each word that tasks may have landed untold, of every engine the host follows, each naming its engine.
 *
 * An engine tells its listener on its own thread, between two calls. Flutter takes a message for Dart on the main
 * thread alone, and on Android a send from any other throws, so the words wait for [main], one send at a time, which
 * takes every word that waits, each engine's in the order it told them.
 *
 * A listener is told from the moment it is ready and never what came before: a word told while nobody listens is
 * dropped, and a listener's first word for every engine is `Missed`, since a task may have landed before it was ready
 * (Dart listens before this side hears that it does). So a Dart that reads its document again on `Missed` misses no
 * landing, and no word of one listener reaches the next.
 *
 * What waits for the main thread is bounded for each engine by the bound Dart gives ([bound]), in words, a waiting
 * `Missed` among them, and in bytes of records: past either, the engine's backlog is dropped and told as one `Missed`,
 * which a Dart answers by reading again what the records would have said. One engine that lands tasks faster than the
 * main thread sends them holds no more than that. A listener that comes before Dart gave the bound is refused.
 */
class TaskEventSender(
    private val main: MainThread = MainLooper,
) : TaskEventsStreamHandler() {
    /** The most words, a waiting `Missed` among them, and the most bytes of records one engine holds. */
    private class Bound(
        val words: Long,
        val bytes: Long,
    )

    /** What one engine has still to send: a `Missed` first, when one waits, then its records in order. */
    private class Backlog {
        var missed = false
        val records = ArrayDeque<ByteArray>()
        var bytes = 0L

        /** Drops the records that wait, and tells a `Missed` in their place. */
        fun collapse() {
            missed = true
            records.clear()
            bytes = 0
        }

        /** Adds [record], unless it would pass [bound], which collapses the backlog. */
        fun add(
            record: ByteArray,
            bound: Bound,
        ) {
            val words = records.size + (if (missed) 1 else 0) + 1
            if (words > bound.words || bytes + record.size > bound.bytes) {
                collapse()
                return
            }
            records.addLast(record)
            bytes += record.size
        }

        /** The words that wait, a `Missed` as no record, and nothing waits after. */
        fun take(): List<ByteArray?> {
            val words = (if (missed) listOf<ByteArray?>(null) else emptyList()) + records
            missed = false
            records.clear()
            bytes = 0
            return words
        }
    }

    private val lock = Any()

    /** The bound Dart gave, or null before it gave one. Guarded by [lock], as all below is. */
    private var bound: Bound? = null

    /** Set by Flutter on the main thread, and read there by every send. */
    private var sink: PigeonEventSink<TaskEventMessage>? = null

    /** What each engine the host follows has still to send. */
    private val engines = LinkedHashMap<Long, Backlog>()

    /** Whether a send is on its way to the main thread: it takes every word that waits when it runs. */
    private var sending = false

    /**
     * Takes [words], a waiting `Missed` among them, and [bytes] of records as what one engine may hold from now on:
     * Dart's own bound, which it gives before it listens. A bound of no word or no byte is refused as invalid.
     */
    fun bound(
        words: Long,
        bytes: Long,
    ) {
        if (words < 1 || bytes < 1) {
            val refusal = "the task words were bounded by $words words and $bytes bytes: each must be at least 1"
            throw FlutterError("invalidParams", refusal, mapOf("detail" to refusal))
        }
        synchronized(lock) { bound = Bound(words, bytes) }
    }

    override fun onListen(
        p0: Any?,
        sink: PigeonEventSink<TaskEventMessage>,
    ) {
        synchronized(lock) {
            if (bound == null) {
                sink.error("internal", UNBOUNDED, mapOf("detail" to UNBOUNDED))
                return
            }
            this.sink = sink
            engines.values.forEach(Backlog::collapse)
            sendSoon()
        }
    }

    override fun onCancel(p0: Any?) {
        synchronized(lock) {
            sink = null
            engines.values.forEach { it.take() }
        }
    }

    /** Begins taking the words of the engine under [handle], which has just started. */
    fun follow(handle: Long) {
        synchronized(lock) { engines[handle] = Backlog() }
    }

    /** Drops what the engine under [handle] has still to send, and whatever it tells later: it has ended. */
    fun forget(handle: Long) {
        synchronized(lock) { engines.remove(handle) }
    }

    /** Hands [event] of the engine under [handle] over to be sent, from the engine's own thread. */
    fun post(
        handle: Long,
        event: TaskEvent,
    ) {
        synchronized(lock) {
            val backlog = engines[handle] ?: return
            // Nobody listens: dropped, and the next listener begins with a `Missed`. A listener is taken only once a
            // bound is given.
            if (sink == null) return
            val limit = bound ?: return
            // No `else`: a word the parent adds does not compile until it is told.
            when (event) {
                is TaskEvent.Landed -> backlog.add(event.record.toByteArray(Charsets.UTF_8), limit)
                is TaskEvent.Missed -> backlog.collapse()
            }
            sendSoon()
        }
    }

    /** Posts a send to the main thread, unless one is on its way. Called under [lock]. */
    private fun sendSoon() {
        if (sending) return
        sending = true
        main.post(0) { send() }
    }

    /**
     * Sends every word that waits, on the main thread, where Flutter also tells this of a listener, so no listener
     * comes or goes between the words taken and their send.
     */
    private fun send() {
        val (listener, words) =
            synchronized(lock) {
                sending = false
                sink to engines.map { (handle, backlog) -> handle to backlog.take() }
            }
        listener ?: return
        for ((handle, told) in words) {
            for (landed in told) listener.success(TaskEventMessage(handle = handle, landed = landed))
        }
    }

    private companion object {
        const val UNBOUNDED = "the task words were listened to before Dart gave their bound"
    }
}
