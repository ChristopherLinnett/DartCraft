package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.ffi.core.TaskEvent

/**
 * The one place a word of an engine's background tasks is sent to Dart: each task that lands, with its record, and
 * each word that tasks may have landed untold, of every engine the host started, each naming its engine.
 *
 * An engine tells its listener on its own thread, between two calls. Flutter takes a message for Dart on the main
 * thread alone, and on Android a send from any other throws, so every send is posted to [main], in the order the
 * engine told them. None is paced or replaced, as a job's progress is: each is one task, told once, and whoever keeps
 * anything of the engine's document reads it again for each.
 */
class TaskEventSender(
    private val main: MainThread = MainLooper,
) : TaskEventsStreamHandler() {
    /** Set by Flutter on the main thread, and read there by every send. */
    @Volatile private var sink: PigeonEventSink<TaskEventMessage>? = null

    override fun onListen(
        p0: Any?,
        sink: PigeonEventSink<TaskEventMessage>,
    ) {
        this.sink = sink
    }

    override fun onCancel(p0: Any?) {
        sink = null
    }

    /** Hands [event] of the engine under [handle] over to be sent, from the engine's own thread. */
    fun post(
        handle: Long,
        event: TaskEvent,
    ) {
        // No `else`: a word the parent adds does not compile until it is told.
        val landed =
            when (event) {
                is TaskEvent.Landed -> event.record.toByteArray(Charsets.UTF_8)
                is TaskEvent.Missed -> null
            }
        val message = TaskEventMessage(handle = handle, landed = landed)
        // Nobody listens between a restart of Dart and its next listen: the word is dropped.
        main.post(0) { sink?.success(message) }
    }
}
