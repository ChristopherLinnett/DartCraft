package io.github.christopherlinnett.dartcraft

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
 * A call's own answer is never sent here: it is the reply of the call.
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

    override fun onListen(
        p0: Any?,
        sink: PigeonEventSink<PreviewEventMessage>,
    ) {
        this.sink = sink
    }

    override fun onCancel(p0: Any?) {
        sink = null
    }

    /** Hands [event] over to be sent, from whatever thread the preview reports on. */
    fun post(event: PreviewEventMessage) {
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
            // A send is already on its way to the main thread: it takes this event with the rest.
            if (posted) return
            posted = true
        }
        main.post(0) { send() }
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
        // Nobody listens between a restart of Dart and its next listen: the events are dropped.
        val listener = sink ?: return
        events.forEach(listener::success)
    }
}
