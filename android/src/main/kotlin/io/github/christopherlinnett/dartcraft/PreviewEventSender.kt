package io.github.christopherlinnett.dartcraft

/**
 * The one place a preview's reports are sent to Dart: its status, the frame it put into its texture, its
 * statistics and its size in use.
 *
 * A preview reports from whatever thread it draws on, as often as it draws. Flutter takes a message for Dart on the
 * main thread alone, and on Android a send from any other throws, so every send is posted to [main]. At most one
 * post is on its way: what a preview reports meanwhile replaces, part by part, what it had still to send, so a
 * busy UI thread hears the newest of each part once and never works through a queue of frames nobody could draw.
 * A status that carries a failure is the one part a newer one never replaces unsent: it says why a play ended,
 * which a frame drawn a moment later does not undo, so it is sent as it was and the newer status after it.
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
     * with a failure stands before a newer one. Guarded by itself.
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
                last == null || (last.status?.failure != null && event.status != null) -> held.add(event)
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
