package io.github.christopherlinnett.dartcraft

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicLong

/**
 * The jobs one host runs: long calls of its engines that report progress, can be stopped, and outlive the Dart
 * that started them.
 *
 * A job is run under an id Dart reserved first, so Dart knows the job before anything is reported about it, and
 * a cancel that arrives before the job's own call finds something to cancel. A job is held here from its start
 * until Dart says it has heard its answer, not only while it runs: the call that ran a job answers a Dart that may
 * have restarted meanwhile, and the answer of an export must not be lost with it. Every call that asks for a held
 * job's answer is given the same one.
 */
internal class HostJobs(
    private val events: JobEventSender,
    private val engineOf: (Long) -> BridgeEngine,
) {
    private sealed interface State

    private class Reserved : State {
        /** Whether a cancel came before the job began. Refusing that reservation is the bridge's own. */
        var cancelled = false
    }

    private class Held(
        val handle: Long,
        val method: String,
    ) : State {
        /** Cancelled to stop the job: the engine's call runs under it. */
        val stop = Job()

        /** Whether the job has ended, and is held only for its answer. Guarded by [jobs]. */
        var ended = false

        /** How the job ended, whichever way that was. */
        val outcome = CompletableDeferred<Result<String>>()
    }

    /** Guarded by itself. */
    private val jobs = HashMap<Long, State>()

    /** An id no other job has, held for the job Dart is about to run. */
    fun reserve(): Long = nextJob.incrementAndGet().also { synchronized(jobs) { jobs[it] = Reserved() } }

    /** Runs [method] on the engine under [handle] as the job [job], and answers what the job ends with. */
    suspend fun run(
        handle: Long,
        job: Long,
        method: String,
        params: String,
    ): String {
        val held = Held(handle, method)
        try {
            // The engine's call runs under the job's own stop, which nobody else holds until the job is in the
            // table: so the call always begins, and a cancel always reaches the engine, which answers it.
            withContext(held.stop) {
                val engine = begin(job, handle, held)
                events.follow(job)
                end(
                    job,
                    held,
                    try {
                        Result.success(
                            engine.job(method, params) { done, total, secondsLeft ->
                                events.post(JobEventMessage(job, done.toLong(), total.toLong(), secondsLeft))
                            },
                        )
                    } catch (
                        // A cancellation too: this is where the job ends, and how it ended is its answer.
                        @Suppress("TooGenericExceptionCaught") failure: Throwable,
                    ) {
                        Result.failure(failure)
                    },
                )
            }
        } catch (
            @Suppress("SwallowedException") stopped: CancellationException,
        ) {
            // The hop saying the job was stopped. The job ended before it, and how it ended is the answer every
            // caller gets.
        }
        return answerOf(held)
    }

    /**
     * Makes the reserved [job] the running one, and answers the engine that runs it. Refuses an id that is not
     * reserved, a job that was cancelled while it was, and a handle that is not running; the reservation is used
     * up whichever it is, since an id is one job's, once.
     */
    private fun begin(
        job: Long,
        handle: Long,
        held: Held,
    ): BridgeEngine =
        synchronized(jobs) {
            val reserved = jobs[job] as? Reserved ?: throw FlutterError("unknown-job", "no job is reserved under id $job", null)
            jobs.remove(job)
            if (reserved.cancelled) throw cancelledByTheBridge()
            engineOf(handle).also { jobs[job] = held }
        }

    /**
     * Ends [job] with the answer its call [answered], and answers that.
     *
     * A cancel that reached the job's call while that call ran is settled by the parent, not here. Each
     * parent's call looks for the cancel once more as it ends and throws away a finished answer: a job whose
     * engine answered it after the cancel was read ends as a [CancellationException] all the same, and a
     * failure the engine had made its own crosses under it as the cancellation's cause — the failure stands,
     * the success does not. A cancel that comes once the call has answered changes nothing, here as
     * everywhere. This passes on whichever answer the call gave, so no line of the bridge chooses between an
     * answer and a cancel. A cancel takes the lock this takes: it reaches the call before it answers, or comes
     * after it and changes nothing.
     *
     * The job stays held for its answer while its engine runs, behind at most [KEPT_ANSWERS] others that ended
     * unheard: nothing asks for a job through an engine that is gone.
     */
    private fun end(
        job: Long,
        held: Held,
        answered: Result<String>,
    ) {
        synchronized(jobs) {
            held.ended = true
            if (runs(held.handle)) {
                unheard().dropLast(KEPT_ANSWERS).forEach(jobs::remove)
            } else {
                jobs.remove(job)
            }
        }
        events.forget(job)
        held.outcome.complete(answered)
    }

    private fun runs(handle: Long): Boolean =
        try {
            engineOf(handle)
            true
        } catch (
            @Suppress("SwallowedException") notStarted: FlutterError,
        ) {
            false
        }

    /** The jobs that have ended and are held for their answer, oldest first. Called with [jobs] locked. */
    private fun unheard(): List<Long> = jobs.filterValues { (it as? Held)?.ended == true }.keys.sorted()

    /** Asks the engine to stop [job]. One that has ended, or was never reserved, is left alone. */
    fun cancel(job: Long) {
        synchronized(jobs) {
            when (val state = jobs[job]) {
                // A job that has not begun is refused by the bridge itself when it begins: no engine has heard of it.
                is Reserved -> state.cancelled = true
                is Held -> {
                    // The cancel goes to the engine's call, which answers it; too late for a job that has ended,
                    // whose answer was settled when it did.
                    state.stop.cancel()
                }
                null -> {}
            }
        }
    }

    /** The jobs held, in the order they were reserved: those running, and those that ended unheard. */
    fun held(): List<HeldJobMessage> =
        synchronized(jobs) {
            jobs.entries
                .sortedBy { it.key }
                .mapNotNull { (job, state) -> (state as? Held)?.let { HeldJobMessage(job, it.handle, it.method) } }
        }

    /** What the held job [job] ends with, at once when it has ended, for a call that joins it. */
    suspend fun join(job: Long): String {
        val held =
            synchronized(jobs) { jobs[job] as? Held }
                ?: throw FlutterError("unknown-job", "no job is held under id $job", null)
        return answerOf(held)
    }

    /** Lets go of [job]'s answer, which Dart has heard. A job still running is left alone. */
    fun forget(job: Long) {
        synchronized(jobs) { if ((jobs[job] as? Held)?.ended == true) jobs.remove(job) }
    }

    /** Lets go of the answers of the jobs the engine under [handle] ran: it has ended, and nothing asks through it. */
    fun engineEnded(handle: Long) {
        synchronized(jobs) { unheard().filter { (jobs[it] as Held).handle == handle }.forEach(jobs::remove) }
    }

    private suspend fun answerOf(held: Held): String = held.outcome.await().getOrElse { throw it.toFlutterError() }

    private companion object {
        /** One count for the process, so an id is never two jobs' even across Flutter engines and restarts of Dart. */
        val nextJob = AtomicLong()

        /**
         * How many answers nobody has heard a host keeps. Dart says it has heard the answer of a job it started as
         * soon as it arrives, and of one it found here once something there listened to it, so answers wait here
         * only while Dart restarts and takes its jobs up again, and far fewer jobs than this end in that moment.
         */
        const val KEPT_ANSWERS = 16
    }
}
