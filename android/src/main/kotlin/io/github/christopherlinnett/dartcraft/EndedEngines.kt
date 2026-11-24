package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import kotlinx.coroutines.Job

/**
 * What a host remembers of the engines it has ended: which handles they were, what each one's `recovery` answered at
 * its start, and the end itself, so that a second shut down and a `recovery` after the first answer as the parent's
 * own engine does, which answers a second shut down once the engine has stopped, and `recovery` at any time. Nothing
 * else of an ended engine is kept: every other call of its handle is refused as not started, the same refusal a
 * handle that never started gets.
 *
 * The memory is bounded: when more than [limit] engines have ended, the handle that ended longest ago is forgotten,
 * and is then refused as any handle that never started is. A host's detach clears it, with everything else of the
 * Flutter engine that went.
 *
 * The host changes this under the lock it moves an engine out of its table with, so that a handle is always in the
 * one or the other, and nothing here locks for itself.
 */
internal class EndedEngines(
    private val limit: Int = DEFAULT_LIMIT,
) {
    private class Ended(
        val recovery: Result<Recovery>,
        val end: Job,
    )

    /** Oldest first. */
    private val remembered = LinkedHashMap<Long, Ended>()

    /**
     * Remembers that [handle] is ending, with the answer its `recovery` gave, or the failure that was its answer,
     * and [end], which completes when the engine has stopped, however it stopped.
     */
    fun remember(
        handle: Long,
        recovery: Result<Recovery>,
        end: Job,
    ) {
        remembered[handle] = Ended(recovery, end)
        while (remembered.size > limit) remembered.remove(remembered.keys.first())
    }

    /** The end of the engine under [handle], or null when the host does not remember it. */
    fun endOf(handle: Long): Job? = remembered[handle]?.end

    /** What `recovery` answered for [handle], or null when the host does not remember it. */
    fun recoveryOf(handle: Long): Result<Recovery>? = remembered[handle]?.recovery

    /** Forgets every ended engine. */
    fun clear() = remembered.clear()

    private companion object {
        /** How many ended engines a host remembers: an app that ends engines in two places does so close together. */
        const val DEFAULT_LIMIT = 64
    }
}
