package io.github.christopherlinnett.dartcraft

import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * The one place a preview's reports are sent to Dart: its status, the frame it put into its texture, its
 * statistics and its size in use.
 *
 * A preview reports from whatever thread it draws on, as often as it draws. Flutter takes a message for Dart on the
 * main thread alone, and on Android a send from any other throws, so every send is posted to [main]. At most one
 * post is on its way: what a preview reports meanwhile replaces, part by part, what it had still to send, so a
 * busy UI thread hears the newest of each part once and never works through a queue of frames nobody could draw.
 * A status that carries a failure, and a status of `lost`, are the one part a newer one never replaces unsent:
 * the first says why a play ended, the second that the platform took the surface, and a frame drawn a moment
 * later undoes neither, so each is sent as it was and the newer status after it.
 *
 * A call's own answer is never sent here: it is the reply of the call. What the call had told before it answered
 * is, and it waits on this sender: [post] hands back the number of the send carrying what it posted — its ticket,
 * which [awaitSent] holds the answer to until that send has gone, so Dart hears the answer of a drawn frame never
 * before the news that frame brought. A call that posted nothing takes no ticket and waits on nothing, whatever
 * any call has on its way.
 */
class PreviewEventSender(
    private val main: MainThread = MainLooper,
) : PreviewEventsStreamHandler() {
    /** Set by Flutter on the main thread, and read there by every send. */
    @Volatile private var sink: PigeonEventSink<PreviewEventMessage>? = null

    /**
     * What each preview has still to send, in the order they first reported: one event, or more where a status
     * a newer one may not replace stands before it. Guarded by itself.
     */
    private val waiting = LinkedHashMap<Long, MutableList<PreviewEventMessage>>()

    /** Whether a send is on its way to the main thread. Guarded by [waiting]. */
    private var posted = false

    /** How many sends the main thread has been asked for, and how many it has finished. Guarded by [waiting]. */
    private var asked = 0L
    private var sent = 0L

    /** Answers held for a send, with the send count each of them waits for. Guarded by [waiting]. */
    private var awaitingSent = ArrayList<Pair<Long, CancellableContinuation<Unit>>>()

    override fun onListen(
        p0: Any?,
        sink: PigeonEventSink<PreviewEventMessage>,
    ) {
        this.sink = sink
    }

    override fun onCancel(p0: Any?) {
        sink = null
    }

    /**
     * Hands [event] over to be sent, from whatever thread the preview reports on, and hands back its ticket: the
     * number of the send that will carry it — the one already on its way, or the one this post starts. The answer
     * of the call that posted it waits on this, through [awaitSent], and on nothing any other call left behind.
     */
    fun post(event: PreviewEventMessage): Long {
        val rides: Long
        val starts =
            synchronized(waiting) {
                val held = waiting.getOrPut(event.preview) { ArrayList(1) }
                val last = held.lastOrNull()
                when {
                    last == null || standsUnsent(last, event) -> held.add(event)
                    else ->
                        held[held.lastIndex] =
                            PreviewEventMessage(
                                preview = event.preview,
                                status = event.status ?: last.status,
                                shown = event.shown ?: last.shown,
                                stats = event.stats ?: last.stats,
                                size = event.size ?: last.size,
                            )
                }
                // The news now rides the send that takes it: the numbered send already on its way, or the one
                // this post starts.
                if (posted) {
                    rides = asked
                    false
                } else {
                    posted = true
                    asked += 1
                    rides = asked
                    true
                }
            }
        if (starts) main.post(0) { send() }
        return rides
    }

    /**
     * Waits until the send [ticket] has been sent, or dropped for having nobody to tell: the answer of a call
     * comes through this before it is given, so that whatever that call had told before it answered reaches Dart
     * before the answer, never after it. The wait is for the send carrying what the call itself posted, and for
     * nothing any other call has on its way: a call that posted nothing carries no ticket, and a send already
     * gone waits on nothing; both answer at once.
     */
    suspend fun awaitSent(ticket: Long?) =
        suspendCancellableCoroutine { waiter ->
            val waits =
                synchronized(waiting) {
                    if (ticket == null || sent >= ticket) return@synchronized false
                    awaitingSent.add(ticket to waiter)
                    true
                }
            if (!waits) waiter.resume(Unit)
        }

    /** Drops what [preview] has still to send: it has ended, and Dart has nobody left to tell. */
    fun forget(preview: Long) {
        synchronized(waiting) { waiting.remove(preview) }
    }

    /**
     * Whether [event] goes beside [last] instead of replacing it: a status that carries a failure says why a play
     * ended, and a status of `lost` that the platform took the surface, and a status told a moment later undoes
     * neither. Dart has to hear both the trip and where the preview came back to.
     */
    private fun standsUnsent(last: PreviewEventMessage, event: PreviewEventMessage): Boolean =
        event.status != null &&
            last.status?.let { it.failure != null || it.state == PreviewStateMessage.LOST } == true

    private fun send() {
        val events =
            synchronized(waiting) {
                posted = false
                waiting.values.flatten().also { waiting.clear() }
            }
        try {
            // Nobody listens between a restart of Dart and its next listen: the events are dropped, sent all the same.
            val listener = sink
            if (listener != null) events.forEach(listener::success)
        } finally {
            val due =
                synchronized(waiting) {
                    sent += 1
                    val ready = awaitingSent.filter { it.first <= sent }.map { it.second }
                    if (ready.isNotEmpty()) awaitingSent.removeAll { it.first <= sent }
                    ready
                }
            due.forEach { it.resume(Unit) }
        }
    }
}
