package io.github.christopherlinnett.dartcraft

import kotlinx.coroutines.Job

/**
 * What an engine's `recovery` answered at its start, as a host keeps it for after the engine's end: in the form it
 * crosses in, and weighed as it is made, by the one measure a reply is held to.
 *
 * A report too large to carry is kept as the refusal it earns ([refusedIfOver]), so its texts are let go, and a
 * failure as the report of it that crosses, each of its texts held to [MAX_FAILURE_TEXT_BYTES], since what an engine
 * throws can be of any length and hold more than its words. Making it fails no start: whatever [read] throws is the
 * answer.
 */
internal class KeptRecovery(
    read: () -> RecoveryMessage,
) {
    /** The report, or the [FlutterError] that is the answer instead. */
    val answer: Result<RecoveryMessage> =
        runCatching { read().refusedIfOver() }.recoverCatching { throw it.toFlutterError() }

    /** The bytes of UTF-8 of the report, at most [MAX_REPLY_BYTES], and 0 where a failure is kept in its place. */
    val bytes: Long = answer.fold({ it.textBytes() }, { 0L })
}

/**
 * What a host remembers of the engines it has ended: which handles they were, what each one's `recovery` answered at
 * its start, and the end itself, so that a second shut down and a `recovery` after the first answer as the parent's
 * own engine does, which answers a second shut down once the engine has stopped, and `recovery` at any time. Nothing
 * else of an ended engine is kept: every other call of its handle is refused as not started, the same refusal a
 * handle that never started gets.
 *
 * The memory is bounded: when more than [limit] engines have ended, the handle that ended longest ago is forgotten,
 * and is then refused as any handle that never started is. The reports it keeps are bounded too, at [MAX_REPLY_BYTES]
 * together: one that needs room takes it from the oldest, each let go whole. A `recovery` of an engine whose report
 * was let go is refused as not started, and its handle stays remembered, so a second shut down of it still succeeds.
 * Only a report that takes room is ever let go for it, so what is kept in the place of one too large stays, as a
 * failure does. A host's detach clears the memory, with everything else of the Flutter engine that went.
 *
 * The host changes this under the lock it moves an engine out of its table with, so that a handle is always in the
 * one or the other, and nothing here locks for itself. The detach takes that lock on the main thread, so no text is
 * read here.
 */
internal class EndedEngines(
    private val limit: Int = DEFAULT_LIMIT,
) {
    private class Ended(
        /** Null once the report was let go. */
        var recovery: KeptRecovery?,
        val end: Job,
    ) {
        val bytes get() = recovery?.bytes ?: 0L
    }

    /** Oldest first. */
    private val remembered = LinkedHashMap<Long, Ended>()

    /**
     * Remembers that [handle] is ending, with what its `recovery` answered at its start, and [end], which completes
     * when the engine has stopped, however it stopped. The room is made first, so the memory never holds more than
     * its bounds.
     */
    fun remember(
        handle: Long,
        recovery: KeptRecovery,
        end: Job,
    ) {
        while (remembered.size >= limit) remembered.remove(remembered.keys.first())
        var room = MAX_REPLY_BYTES - remembered.values.sumOf { it.bytes }
        for (oldest in remembered.values.filter { it.bytes > 0 }) {
            if (room >= recovery.bytes) break
            room += oldest.bytes
            oldest.recovery = null
        }
        remembered[handle] = Ended(recovery, end)
    }

    /** The end of the engine under [handle], or null when the host does not remember it. */
    fun endOf(handle: Long): Job? = remembered[handle]?.end

    /** What `recovery` answered for [handle], or null when the host does not remember it or has let its report go. */
    fun recoveryOf(handle: Long): Result<RecoveryMessage>? = remembered[handle]?.recovery?.answer

    /** Forgets every ended engine. */
    fun clear() = remembered.clear()

    private companion object {
        /** How many ended engines a host remembers: an app that ends engines in two places does so close together. */
        const val DEFAULT_LIMIT = 64
    }
}
