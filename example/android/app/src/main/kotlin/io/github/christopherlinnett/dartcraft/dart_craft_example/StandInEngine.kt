package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.CancelledException
import io.github.christopherlinnett.craftbridge.core.CommandFailedException
import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.ContinuationInterceptor
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** The noun the stand-in engine registers under. */
const val STAND_IN_NOUN = "stand-in"

/** The name of the thread every stand-in engine call runs and resumes on, as the parent's engine has one. */
const val STAND_IN_THREAD = "stand-in-engine"

/**
 * How the name of a thread of the IO dispatcher begins, asked of the dispatcher itself: a thread's name is
 * kotlinx.coroutines' own business, and written down here it would fail every thread test the day a release
 * renames its threads. The default dispatcher's threads begin the same, since the two share their threads: a name
 * tells a body that left the caller's thread and the engine's, and never which of the two dispatchers ran it.
 */
val ioWorkerName: String by lazy {
    val name = CompletableFuture<String>()
    Dispatchers.IO.asExecutor().execute { name.complete(Thread.currentThread().name) }
    // What follows the worker's number is not the thread's: a test run adds the coroutine a thread is running.
    name.get().replace(Regex("-\\d+.*$"), "")
}

/**
 * An engine that is no Craft app's, for the bridge's own tests and the example app: it is registered through the
 * same registry a Craft plugin uses. Like the parent's engine it has one thread of its own, which runs every call
 * and resumes the caller from it, so what a body does after the call answers shows on that thread.
 *
 * Its methods, by the keys of their JSON parameters:
 * - `echo`: answers the parameters as they came.
 * - `fail` (`kind`, `detail`, `command`, `step`): refuses with the parent's exception of that kind.
 * - `work` (`ms`): holds the engine's thread for that long.
 * - `big` (`bytes`): answers a JSON string of about that size, which it keeps, so asking again costs the engine
 *   nothing.
 * - `threads`: answers the threads the bridge used this engine from, under `seen`, and under `offIo` those of
 *   them that are no IO worker, with every call that something other than the IO dispatcher dispatched. It is how
 *   a test on a device, which cannot watch the bridge's threads, reads them.
 * - anything else: refuses with the `notFound` kind.
 */
class StandInEngine : BridgeEngine {
    private val thread =
        Executors.newSingleThreadExecutor { work ->
            Thread(work, STAND_IN_THREAD).apply { isDaemon = true }
        }
    private val big = HashMap<Int, String>()

    @Volatile var isShutDown = false
        private set

    /** The thread this engine was made on, which is the thread the bridge's start ran its starter on. */
    val madeOn: String = Thread.currentThread().name

    /**
     * The thread each call of this engine was made on, in the order the calls came: the entry is where the
     * bridge's own thread shows, before the call moves to the engine's.
     */
    val enteredOn = CopyOnWriteArrayList<String>()

    /**
     * What dispatched each call of this engine that can suspend, in the order the calls came. A call that cannot
     * suspend, `recovery`, has no dispatcher to ask and is held by its thread alone.
     */
    val dispatchedBy = CopyOnWriteArrayList<ContinuationInterceptor?>()

    override suspend fun request(
        method: String,
        params: String,
    ): String {
        enteredSuspending()
        return onEngineThread { answer(method, JSONObject(params), params) }
    }

    override suspend fun mcp(line: String): String? {
        enteredSuspending()
        return onEngineThread { if (line.isEmpty()) null else "re:$line" }
    }

    override fun recovery(): Recovery {
        entered()
        return Recovery(
            removed = listOf("removed"),
            untouched = listOf("untouched"),
            refused = listOf(RecoveryNote("refused", "a link")),
            failed = listOf(RecoveryNote("failed", "busy")),
            journal = listOf("journal"),
        )
    }

    override suspend fun shutDown() {
        enteredSuspending()
        onEngineThread { isShutDown = true }
        thread.shutdown()
        ended.incrementAndGet()
    }

    private fun entered() {
        enteredOn.add(Thread.currentThread().name)
    }

    private suspend fun enteredSuspending() {
        entered()
        dispatchedBy.add(currentCoroutineContext()[ContinuationInterceptor])
    }

    private fun answer(
        method: String,
        params: JSONObject,
        text: String,
    ): String {
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        return when (method) {
            "echo" -> text
            "fail" -> throw refusal(params)
            "work" -> {
                Thread.sleep(params.getLong("ms"))
                """{"worked":${params.getLong("ms")}}"""
            }
            "big" -> big.getOrPut(params.getInt("bytes")) { "\"" + "x".repeat(params.getInt("bytes")) + "\"" }
            "threads" -> {
                val seen = listOf(madeOn) + enteredOn
                val offIo =
                    seen.filterNot { it.startsWith(ioWorkerName) } +
                        dispatchedBy.filterNot { it === Dispatchers.IO }.map { "a call dispatched by $it" }
                JSONObject()
                    .put("seen", JSONArray(seen))
                    .put("offIo", JSONArray(offIo))
                    .toString()
            }
            else -> throw NotFoundException("no method $method", "no method $method")
        }
    }

    /** Runs [work] on the engine's thread and resumes the caller from it, as the parent's engine answers. */
    private suspend fun <T> onEngineThread(work: () -> T): T =
        suspendCancellableCoroutine { caller ->
            thread.execute {
                try {
                    caller.resume(work())
                } catch (failure: Throwable) {
                    caller.resumeWithException(failure)
                }
            }
        }

    private fun refusal(params: JSONObject): CraftException {
        val kind = params.getString("kind")
        val detail = params.optString("detail", "the detail")
        val words = "$kind: $detail"
        return when (kind) {
            "invalidParams" -> InvalidParamsException(detail, words)
            "commandFailed" ->
                CommandFailedException(
                    params.optString("command", "layer.new"),
                    detail,
                    if (params.has("step")) params.getInt("step").toUInt() else null,
                    words,
                )
            "notFound" -> NotFoundException(detail, words)
            "unsupported" -> UnsupportedException(detail, words)
            "cancelled" -> CancelledException(words)
            "io" -> IoException(detail, words)
            "gpu" -> GpuException(detail, words)
            "internal" -> InternalErrorException(detail, words)
            else -> throw IllegalArgumentException("the stand-in has no kind $kind")
        }
    }

    companion object {
        private val started = AtomicInteger()
        private val ended = AtomicInteger()

        /** How many stand-in engines this process has started. */
        val count: Int get() = started.get()

        /** How many of them have been shut down. */
        val endedCount: Int get() = ended.get()

        /** Registers the stand-in under [STAND_IN_NOUN]: the one thing an app's engine plugin does at attach. */
        fun register() {
            EngineRegistry.register(STAND_IN_NOUN) { _, _, _ ->
                started.incrementAndGet()
                StandInEngine()
            }
        }
    }
}
