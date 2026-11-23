package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.CancelledException
import io.github.christopherlinnett.craftbridge.core.CommandFailedException
import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CLibraryMemory
import io.github.christopherlinnett.dartcraft.EngineRegistry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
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
 * - `copyCost` (`width`, `height`, `reps`): copies its frame of that size into the bridge's own C memory `reps`
 *   times and answers how many microseconds each allocation and each copy took. It needs a device: a JVM has no C
 *   memory to copy into.
 * - anything else: refuses with the `notFound` kind.
 *
 * As a job, `count` (`beats`, `ms`, `hold`, `fail`) reports `beats` times, pausing `ms` before each report and
 * reading its cancel only there, as the parent's engine reads its own at a progress beat; it then holds the thread
 * `hold` ms more, refuses as `fail` says (a `fail` request's parameters) or answers how many it counted. Any other
 * method runs as a job just as it runs as a request, and reports nothing.
 *
 * Its frame is `width` by `height` pixels of premultiplied BGRA: the pixel at x, y is blue `7x + 1`, green
 * `13y + 2`, red `x + y + 3`, each the low byte, and opaque; the first pixel alone is translucent, the straight
 * colour (200, 100, 50) at an alpha of 128, which is the bytes 25, 50, 100, 128. Asked for a PNG it answers
 * [STAND_IN_PNG]. `claimWidth`, `claimHeight`, `drop` (bytes left off the end) and `answerAs` (`png`,
 * `rgba8Straight` or `bgra8Premultiplied`) make the answer wrong in that way, and `fail` refuses the frame.
 */
class StandInEngine : BridgeEngine {
    private val thread =
        Executors.newSingleThreadExecutor { work ->
            Thread(work, STAND_IN_THREAD).apply { isDaemon = true }
        }
    private val big = HashMap<Int, String>()
    private val frames = HashMap<Pair<Int, Int>, ByteArray>()

    @Volatile var isShutDown = false
        private set

    /** Set when the engine is asked to end, so that a job under way stops at its next report, as the parent's does. */
    @Volatile private var ending = false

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
        ending = true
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

    override suspend fun job(
        method: String,
        params: String,
        onProgress: ProgressHandler,
    ): String {
        enteredSuspending()
        val stop = AtomicBoolean()
        val answer = CompletableDeferred<String>()
        thread.execute {
            try {
                answer.complete(work(method, JSONObject(params), params, stop, onProgress))
            } catch (failure: Throwable) {
                answer.completeExceptionally(failure)
            }
        }
        return try {
            answer.await()
        } catch (cancelled: CancellationException) {
            // As the parent's engine does: the cancel is handed to the work, the work is waited for, and the call
            // ends as a cancelled coroutine whose cause is what the work answered.
            stop.set(true)
            val answered = withContext(NonCancellable) { runCatching { answer.await() } }
            throw CancellationException(cancelled.message, answered.exceptionOrNull())
        }
    }

    override suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes {
        enteredSuspending()
        return onEngineThread { render(JSONObject(params), format) }
    }

    private fun work(
        method: String,
        params: JSONObject,
        text: String,
        stop: AtomicBoolean,
        onProgress: ProgressHandler,
    ): String {
        if (method != "count") return answer(method, params, text)
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        val beats = params.optInt("beats")
        val pause = params.optLong("ms")
        for (beat in 1..beats) {
            if (pause > 0) Thread.sleep(pause)
            if (stop.get() || ending) throw CancelledException("cancelled")
            onProgress(beat.toULong(), beats.toULong(), if (beat == 1) null else (beats - beat) * pause / MILLIS_IN_A_SECOND)
        }
        params.optLong("hold").takeIf { it > 0 }?.let(Thread::sleep)
        params.optJSONObject("fail")?.let { throw refusal(it) }
        return """{"counted":$beats}"""
    }

    private fun render(
        params: JSONObject,
        asked: PixelFormat,
    ): FrameBytes {
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        params.optJSONObject("fail")?.let { throw refusal(it) }
        val width = params.getInt("width")
        val height = params.getInt("height")
        val whole = if (asked == PixelFormat.PNG) STAND_IN_PNG else frames.getOrPut(width to height) { pattern(width, height) }
        return FrameBytes(
            params.optInt("claimWidth", width).toUInt(),
            params.optInt("claimHeight", height).toUInt(),
            if (params.has("answerAs")) format(params.getString("answerAs")) else asked,
            if (params.has("drop")) whole.copyOf(whole.size - params.getInt("drop")) else whole,
        )
    }

    private fun copyCost(
        width: Int,
        height: Int,
        reps: Int,
    ): String {
        val frame = frames.getOrPut(width to height) { pattern(width, height) }
        val allocations = ArrayList<Long>()
        val copies = ArrayList<Long>()
        repeat(reps) {
            val began = System.nanoTime()
            val block = CLibraryMemory.allocate(frame.size.toLong())
            val allocated = System.nanoTime()
            CLibraryMemory.copy(frame, block)
            val copied = System.nanoTime()
            CLibraryMemory.free(block)
            allocations.add((allocated - began) / NANOS_IN_A_MICRO)
            copies.add((copied - allocated) / NANOS_IN_A_MICRO)
        }
        return """{"bytes":${frame.size},"allocateMicros":$allocations,"copyMicros":$copies}"""
    }

    private fun format(name: String): PixelFormat =
        when (name) {
            "png" -> PixelFormat.PNG
            "rgba8Straight" -> PixelFormat.RGBA8_STRAIGHT
            "bgra8Premultiplied" -> PixelFormat.BGRA8_PREMULTIPLIED
            else -> throw IllegalArgumentException("the stand-in has no format $name")
        }

    private fun pattern(
        width: Int,
        height: Int,
    ): ByteArray {
        val bytes = ByteArray(width * height * BYTES_PER_PIXEL)
        var at = 0
        for (y in 0 until height) {
            for (x in 0 until width) {
                bytes[at++] = (x * 7 + 1).toByte()
                bytes[at++] = (y * 13 + 2).toByte()
                bytes[at++] = (x + y + 3).toByte()
                bytes[at++] = OPAQUE
            }
        }
        TRANSLUCENT_PIXEL.copyInto(bytes)
        return bytes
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
            "copyCost" -> copyCost(params.getInt("width"), params.getInt("height"), params.getInt("reps"))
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
        private const val BYTES_PER_PIXEL = 4
        private const val MILLIS_IN_A_SECOND = 1000.0
        private const val NANOS_IN_A_MICRO = 1000L
        private const val OPAQUE = 0xff.toByte()

        /** Straight (200, 100, 50) at an alpha of 128, premultiplied, blue first. */
        private val TRANSLUCENT_PIXEL = byteArrayOf(25, 50, 100, 128.toByte())

        /** What the stand-in answers a frame asked for as a PNG with: a PNG file's first eight bytes, and its own name. */
        val STAND_IN_PNG: ByteArray = byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 13, 10, 26, 10) + "stand-in".toByteArray()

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
