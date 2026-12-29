package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.BusyException
import io.github.christopherlinnett.craftbridge.core.CancelledException
import io.github.christopherlinnett.craftbridge.core.CommandFailedException
import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.GpuRefusal
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CLibraryMemory
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.EngineReply
import io.github.christopherlinnett.dartcraft.PreviewParams
import io.github.christopherlinnett.dartcraft.PreviewRequests
import io.github.christopherlinnett.dartcraft.utf8Length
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
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlin.coroutines.ContinuationInterceptor
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.random.Random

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
 * - `fail` (`kind`, `detail`, `command`, `step`, `reason`): refuses with the parent's exception of that kind; a `gpu`
 *   one carries the reason Dart names `reason`, or none where it is left out.
 * - `work` (`ms`): holds the engine's thread for that long.
 * - `big` (`bytes`): answers a JSON string of about that size, which it keeps until another size is asked, so asking
 *   again costs the engine nothing, and a program that walks the sizes up never has the smaller ones in memory beside
 *   the one it measures. It keeps the string as the bytes a request is answered with, as the parent's engine answers
 *   a request in native memory; a job's result is made text of them each time it is asked, as the parent's is text.
 * - `hold` (`bytes`): keeps that many bytes of the engine's Java heap in use until another size is asked, so a program
 *   that measures large replies, or a test of one, has them made on a heap that has little room, as an app that holds
 *   much of its own has. It answers the bytes held.
 * - `edit` (`bytes`): changes the engine's document, which is a count of the edits made, and answers as `big` does. A
 *   reply the bridge refuses shows the change was made all the same.
 * - `edits`: answers the count of the document's edits, under `edits`.
 * - `memory`: answers what the runtime holds, in bytes: the most its heap may grow to under `heapMax`, and what it
 *   holds now under `heapUsed`, read once the runtime has been asked to collect, so what an engine before let go of
 *   is not counted as held, and under `chunksHeld` how many megabytes `hold` keeps: nothing else reads them, and a
 *   release build drops what is never read. It is how a program that measures large replies says what sets its
 *   limit, and how a test of one asks what is free.
 * - `utf8Check`: compares the bridge's count of a text's UTF-8 with what this runtime's own encoder makes (see
 *   [StandInEngine.utf8Check]): `samples` is how many, `below` those the count puts under the encoder's and `inexact`
 *   the well-formed ones it does not count to the byte. The encoder is Android's on a device and the JVM's in a unit
 *   test, and only a device can say the first.
 * - `threads`: answers the threads the bridge used this engine from, under `seen`, and under `offIo` those of
 *   them that are no IO worker, with every call that something other than the IO dispatcher dispatched. It is how
 *   a test on a device, which cannot watch the bridge's threads, reads them.
 * - `copyCost` (`width`, `height`, `reps`): copies its frame of that size into the bridge's own C memory `reps`
 *   times and answers how many microseconds each allocation and each copy took. It needs a device: a JVM has no C
 *   memory to copy into.
 * - `previewCost` (`reps`): builds a preview's request of 1080 by 1920 pixels `reps` times and reads each back as
 *   a frame's request is read, and answers how many microseconds each took: what the request costs a frame apart
 *   from the frame.
 * - `previewRequest` (`source`, `seconds`, `width`, `height`): answers the request a preview's frame of `source`
 *   at `seconds`, fitted inside `width` by `height`, is drawn from: a test hands it to the frame call to see what
 *   the texture holds.
 * - `startFolders`: answers the folders this engine was started in, in the shape a start takes them: `container`,
 *   `bundle`, `config`, `cache`, `models`, `staged`, `plugins` and `fonts`. It is how a test reads, from the engine
 *   itself, where the host started it.
 * - `makeFile` (`name`): makes a file of that last part of `name` in the `config` folder it was started in and
 *   answers its path under `path`. A name already there is refused with the `invalidParams` kind, and nothing is
 *   overwritten. It makes nothing before it is asked to.
 * - anything else: refuses with the `notFound` kind.
 *
 * As a job, `count` (`beats`, `ms`, `hold`, `latch`, `fail`) reports `beats` times, pausing `ms` before each report
 * and reading its cancel only there, as the parent's engine reads its own at a progress beat; it then holds the
 * thread `hold` ms more, refuses as `fail` says (a `fail` request's parameters) or answers how many it counted.
 * With `latch`, the pausing is the test's instead: the job waits at each report, and once more before it ends,
 * until a test opens the gate of that name to that step, so a test of a job waits on the job and not on a clock.
 * The `openLatch` request, answered before the engine's thread because the job is holding it, opens a gate from Dart.
 * Any other method runs as a job just as it runs as a request, and reports nothing.
 *
 * Its frame is `width` by `height` pixels of premultiplied BGRA: the pixel at x, y is blue `7x + 1`, green `13y + 2`,
 * red `x + y + 3`, each the low byte, and opaque; the first pixel alone is translucent, the straight colour (200, 100,
 * 50) at an alpha of 128, which is the bytes 25, 50, 100, 128. Asked for straight RGBA it answers the same bytes under
 * that name, and asked for a PNG [STAND_IN_PNG]. `claimWidth`, `claimHeight`, `drop` (bytes left off the end) and
 * `answerAs` (`png`, `rgba8Straight` or `bgra8Premultiplied`) make the answer wrong in that way, and `fail` refuses the
 * frame.
 *
 * It can be previewed, and a request that carries a `preview` is a preview's frame, which answers [StandInPicture]
 * and none of the above. A preview's source is its own JSON: `width` and `height`, the pixel size of what it draws
 * (1080 by 1920 when left out); `background`, the colour behind it as `#rrggbb`; `opaque`, which asks for the
 * frame over that background, as a request that left `transparent` out would; `cost`, the milliseconds a frame
 * holds the engine's thread; `fail`, a `fail` request's parameters, which refuses the frame; and `failAfter`, how
 * many frames of such sources the engine draws before it refuses every later one. The request it
 * builds from one carries the source under `preview`, with the frame's `time`, its `width` and `height` fitted
 * inside the size asked and never above the content's own, and `transparent`.
 */
class StandInEngine(
    /** The folders the host started this engine in, as its start took them, or none while nothing started it. */
    private val startFolders: Folders? = null,
) :
    BridgeEngine,
    PreviewRequests {
    private val thread =
        Executors.newSingleThreadExecutor { work ->
            Thread(work, STAND_IN_THREAD).apply { isDaemon = true }
        }

    /** The size `big` was last asked for, and what it answered, as its bytes. */
    private var bigSize: Int? = null
    private var bigReply = ByteArray(0)

    /** What `hold` keeps, in chunks, so no one array has to be larger than a heap with little room can give. */
    private var held: List<ByteArray> = emptyList()

    /** How many `edit` calls the engine has run: the stand-in's document, which a refused reply leaves changed. */
    private var edits = 0

    private fun big(bytes: Int): ByteArray {
        if (bytes != bigSize) {
            // Let go of before the next is made, so that the two are never held together, and not read into a variable
            // here, which a debug build would hold it by for as long as this function runs.
            bigSize = null
            bigReply = ByteArray(0)
            bigReply = bigLetters(bytes)
            bigSize = bytes
        }
        return bigReply
    }

    private val frames = HashMap<Pair<Int, Int>, ByteArray>()
    private val pictures = HashMap<Triple<Int, Int, String?>, ByteArray>()

    /** How many frames of a source that says `failAfter` the engine has drawn. Touched on the engine's thread only. */
    private var failingFrames = 0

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
    ): EngineReply {
        // A test opening a gate, answered here and not on the engine's thread: a job waiting at a gate holds that thread.
        if (method == "openLatch") {
            val opening = JSONObject(params)
            latch(opening.getString("name")).open(opening.getInt("to"))
            return StandInReply("{}".toByteArray(Charsets.UTF_8))
        }
        enteredSuspending()
        return onEngineThread { StandInReply(answer(method, JSONObject(params), params)) }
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

    private val shutDowns = AtomicInteger()

    /** How many times the engine was asked to end: a host that ends an engine twice would show here. */
    val shutDownCalls: Int get() = shutDowns.get()

    override suspend fun shutDown() {
        shutDowns.incrementAndGet()
        enteredSuspending()
        ending = true
        onEngineThread { isShutDown = true }
        thread.shutdown()
        ended.incrementAndGet()
    }

    override suspend fun previewParams(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
        turn: PreviewTurn,
    ): PreviewParams {
        enteredSuspending()
        previewsAsked.incrementAndGet()
        return request(source, seconds, width, height)
    }

    private fun request(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
    ): PreviewParams {
        val preview = JSONObject(String(source, Charsets.UTF_8))
        val contentWidth = preview.optInt("width", StandInPicture.WIDTH)
        val contentHeight = preview.optInt("height", StandInPicture.HEIGHT)
        // Fitted inside the size asked, and never above the content's own pixels.
        val scale = minOf(width.toDouble() / contentWidth, height.toDouble() / contentHeight, 1.0)
        val request =
            JSONObject()
                .put("preview", preview)
                .put("time", seconds)
                .put("width", maxOf(1, Math.round(contentWidth * scale).toInt()))
                .put("height", maxOf(1, Math.round(contentHeight * scale).toInt()))
                .put("transparent", !preview.optBoolean("opaque"))
        return PreviewParams(request.toString(), contentWidth, contentHeight)
    }

    /** How many preview requests this engine has been asked to build: one for each frame a preview drew or tried. */
    val previewsAsked = AtomicInteger()

    /** A frame of a preview, which the request says by carrying the preview's source. */
    private fun renderPreview(
        params: JSONObject,
        preview: JSONObject,
        format: PixelFormat,
    ): FrameBytes {
        preview.optJSONObject("fail")?.let { if (!preview.has("failAfter") || ++failingFrames > preview.getInt("failAfter")) throw refusal(it) }
        preview.optLong("cost").takeIf { it > 0 }?.let(Thread::sleep)
        val width = params.getInt("width")
        val height = params.getInt("height")
        val background = if (params.optBoolean("transparent")) null else preview.optString("background", "#000000")
        // The picture is kept, as a real engine keeps what it has laid out, and each frame is a copy of its own:
        // two previews of one engine hold a frame each at the same moment.
        if (pictures.size >= PICTURES_KEPT && !pictures.containsKey(Triple(width, height, background))) pictures.clear()
        val bytes = pictures.getOrPut(Triple(width, height, background)) { StandInPicture.picture(width, height, background) }.clone()
        StandInPicture.stamp(bytes, width, height, params.getDouble("time"))
        return FrameBytes(width.toUInt(), height.toUInt(), format, bytes)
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
        if (method != "count") return String(answer(method, params, text), Charsets.UTF_8)
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        val beats = params.optInt("beats")
        val pause = params.optLong("ms")
        val gate = params.optString("latch").takeIf { it.isNotEmpty() }?.let(::latch)
        for (beat in 1..beats) {
            if (gate != null) gate.pass(beat) { stop.get() || ending }
            else if (pause > 0) Thread.sleep(pause)
            if (stop.get() || ending) throw CancelledException("cancelled")
            onProgress(beat.toULong(), beats.toULong(), if (beat == 1) null else (beats - beat) * pause / MILLIS_IN_A_SECOND)
        }
        if (gate != null) gate.pass(beats + 1) { stop.get() || ending }
        else params.optLong("hold").takeIf { it > 0 }?.let(Thread::sleep)
        params.optJSONObject("fail")?.let { throw refusal(it) }
        return """{"counted":$beats}"""
    }

    private fun render(
        params: JSONObject,
        asked: PixelFormat,
    ): FrameBytes {
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        params.optJSONObject("preview")?.let { return renderPreview(params, it, asked) }
        params.optJSONObject("fail")?.let { throw refusal(it) }
        val width = params.getInt("width")
        val height = params.getInt("height")
        val whole = if (asked == PixelFormat.PNG) STAND_IN_PNG else frames.getOrPut(width to height) { pattern(width, height) }
        answersGiven.incrementAndGet()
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

    /** The reply to [method], as its UTF-8: `big` and `edit` answer the bytes `big` keeps, any other its text's. */
    private fun answer(
        method: String,
        params: JSONObject,
        text: String,
    ): ByteArray {
        if (isShutDown) throw InternalErrorException("the engine has been shut down", "the engine has been shut down")
        return when (method) {
            "big" -> {
                answersGiven.incrementAndGet()
                big(params.getInt("bytes"))
            }
            "edit" -> {
                edits++
                big(params.getInt("bytes"))
            }
            else -> textAnswer(method, params, text).toByteArray(Charsets.UTF_8)
        }
    }

    private fun textAnswer(
        method: String,
        params: JSONObject,
        text: String,
    ): String =
        when (method) {
            "echo" -> text
            "fail" -> throw refusal(params)
            "work" -> {
                Thread.sleep(params.getLong("ms"))
                """{"worked":${params.getLong("ms")}}"""
            }
            "hold" -> hold(params.getLong("bytes"))
            "edits" -> """{"edits":$edits}"""
            "memory" -> {
                val runtime = Runtime.getRuntime()
                runtime.gc()
                """{"heapMax":${runtime.maxMemory()},"heapUsed":${runtime.totalMemory() - runtime.freeMemory()},"chunksHeld":${held.size}}"""
            }
            "utf8Check" -> utf8Check()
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
            "previewCost" -> previewCost(params.getInt("reps"))
            "previewRequest" ->
                request(
                    params.getJSONObject("source").toString().toByteArray(),
                    params.getDouble("seconds"),
                    params.getInt("width"),
                    params.getInt("height"),
                ).params
            "startFolders" -> startFoldersJson()
            "makeFile" -> makeFile(params.getString("name"))
            else -> throw NotFoundException("no method $method", "no method $method")
        }

    private fun hold(bytes: Long): String {
        held = emptyList()
        held = List((bytes / HOLD_CHUNK).toInt()) { ByteArray(HOLD_CHUNK) }
        return """{"held":${held.sumOf { it.size.toLong() }}}"""
    }

    /** What this engine was started in, as one JSON object in the shape a start takes its folders. */
    private fun startFoldersJson(): String {
        val folders = requireNotNull(startFolders) { "no engine was started to be asked this" }
        return JSONObject()
            .put("container", folders.container)
            .put("bundle", folders.bundle ?: JSONObject.NULL)
            .put("config", folders.config)
            .put("cache", folders.cache)
            .put("models", folders.models)
            .put("staged", folders.staged)
            .put("plugins", folders.plugins ?: JSONObject.NULL)
            .put("fonts", JSONArray(folders.fonts))
            .toString()
    }

    /** A file the test names, made in the config folder this engine was started in, answered by its path. */
    private fun makeFile(name: String): String {
        val folders = requireNotNull(startFolders) { "no engine was started to be asked this" }
        val file = File(folders.config, name.substringAfterLast('/'))
        file.parentFile?.mkdirs()
        if (!file.createNewFile()) {
            val detail = "a file called ${file.name} is there already"
            throw InvalidParamsException(detail, "invalidParams: $detail")
        }
        file.writeText("made\n")
        return JSONObject().put("path", file.path).toString()
    }

    private fun previewCost(reps: Int): String {
        val source = JSONObject().put("width", StandInPicture.WIDTH).put("height", StandInPicture.HEIGHT).toString().toByteArray()
        val builds = ArrayList<Long>()
        val reads = ArrayList<Long>()
        repeat(reps) { rep ->
            val began = System.nanoTime()
            val request = request(source, rep / COST_FRAMES_A_SECOND, StandInPicture.WIDTH, StandInPicture.HEIGHT)
            val built = System.nanoTime()
            JSONObject(request.params).let { it.getJSONObject("preview") to it.getInt("width") }
            builds.add((built - began) / NANOS_IN_A_MICRO)
            reads.add((System.nanoTime() - built) / NANOS_IN_A_MICRO)
        }
        return """{"buildMicros":$builds,"readMicros":$reads}"""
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
            "gpu" -> GpuException(detail, words, if (params.has("reason")) gpuRefusal(params.getString("reason")) else null)
            "internal" -> InternalErrorException(detail, words)
            "busy" -> BusyException(detail, words)
            else -> throw IllegalArgumentException("the stand-in has no kind $kind")
        }
    }

    /** The parent's reason that Dart names [word]. */
    private fun gpuRefusal(word: String): GpuRefusal = GpuRefusal.entries.first { it.name.replace("_", "").equals(word, ignoreCase = true) }

    companion object {
        /** The gates a test has named, under the name it gave them: asking twice asks for the same gate. */
        private val latches = ConcurrentHashMap<String, JobLatch>()

        /** The gate called `name`, made if it is new: the test that named a gate in a job's parameters opens the gate that job waits at. */
        fun latch(name: String): JobLatch = latches.computeIfAbsent(name) { JobLatch() }

        /**
         * A JSON string of [length] letters, as its UTF-8: the letters between two quotes, made straight as bytes, so a
         * reply of a size takes that size once, as the parent's reply in native memory does, and no text of it is made
         * for a request.
         */
        private fun bigLetters(length: Int): ByteArray {
            val letters = ByteArray(length + 2) { 'x'.code.toByte() }
            letters[0] = '"'.code.toByte()
            letters[length + 1] = '"'.code.toByte()
            return letters
        }

        /**
         * Compares the bridge's count of a text's UTF-8 with what this runtime's own encoder makes, for texts of every
         * shape: `below` are the samples the count puts under the encoder's, which the limit cannot allow, and
         * `inexact` the well-formed ones it does not count to the byte. Both come out empty when the count is right.
         */
        fun utf8Check(): String {
            val fixed = listOf("", "plain", "é ü", "日本語", "🎞", "a\uD83C", "\uDF9E b", "\uD83C🎞", "\uDF9E\uD83C", "߿ࠀ￿")
            val random = Random(7)
            val samples = fixed + List(UTF8_CHECK_SAMPLES) { String(CharArray(random.nextInt(0, 40)) { random.nextInt(0, 0x10000).toChar() }) }
            val below = mutableListOf<Int>()
            val inexact = mutableListOf<Int>()
            samples.forEachIndexed { index, text ->
                val bytes = text.toByteArray(Charsets.UTF_8)
                val counted = text.utf8Length()
                if (counted < bytes.size) below += index
                // Text that reads back as itself has no surrogate without its partner.
                if (counted != bytes.size.toLong() && String(bytes, Charsets.UTF_8) == text) inexact += index
            }
            return """{"samples":${samples.size},"below":$below,"inexact":$inexact}"""
        }

        private const val UTF8_CHECK_SAMPLES = 5000
        private const val HOLD_CHUNK = 1024 * 1024
        private const val BYTES_PER_PIXEL = 4
        private const val MILLIS_IN_A_SECOND = 1000.0
        private const val OPAQUE = 0xff.toByte()

        /** Straight (200, 100, 50) at an alpha of 128, premultiplied, blue first. */
        private val TRANSLUCENT_PIXEL = byteArrayOf(25, 50, 100, 128.toByte())

        /** What the stand-in answers a frame asked for as a PNG with: a PNG file's first eight bytes, and its own name. */
        val STAND_IN_PNG: ByteArray = byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 13, 10, 26, 10) + "stand-in".toByteArray()
        /** How many sizes of picture an engine keeps: a preview that is resized over and over holds no more. */
        private const val PICTURES_KEPT = 4
        private const val COST_FRAMES_A_SECOND = 30.0
        private const val NANOS_IN_A_MICRO = 1000L

        private val started = AtomicInteger()
        private val ended = AtomicInteger()
        private val answersGiven = AtomicInteger()

        /** How many stand-in engines this process has started. */
        val count: Int get() = started.get()

        /** How many of them have been shut down. */
        val endedCount: Int get() = ended.get()

        /**
         * How many `big` replies, and frames that are no preview's, the engines have answered: what crosses in native
         * memory where it is large. Each is counted before the bridge has it, so none it was answered is missing here.
         */
        val largeAnswers: Int get() = answersGiven.get()

        /** The stand-in engine started last, for a test that asks it what it was asked. */
        @Volatile var newest: StandInEngine? = null
            private set

        /** Registers the stand-in under [STAND_IN_NOUN]: the one thing an app's engine plugin does at attach. */
        fun register() {
            EngineRegistry.register(STAND_IN_NOUN) { _, folders, _ ->
                started.incrementAndGet()
                StandInEngine(folders).also { newest = it }
            }
        }
    }
}

/**
 * A reply of the stand-in's to a request: its UTF-8, which the bridge reads as it reads the parent's reply in native
 * memory. The stand-in makes its replies in the Java heap, where a unit test, which has no native memory, can make
 * them too, so closing one gives nothing back.
 */
class StandInReply(
    private val bytes: ByteArray,
) : EngineReply {
    override val size: Long get() = bytes.size.toLong()

    override fun read(
        offset: Long,
        into: ByteArray,
        length: Int,
    ) {
        bytes.copyInto(into, 0, offset.toInt(), offset.toInt() + length)
    }

    override fun close() = Unit
}

/**
 * A gate a test opens: a job waiting at a gate waits until the test lets it take its next step. A step once opened
 * stays open, so a test hands over the next step and never has to race the engine for the one after it.
 */
class JobLatch internal constructor() {
    private val door = ReentrantLock()
    private val woke = door.newCondition()
    private var steps = 0

    /** Opens the gate to [to]: what waits at this step or an earlier one goes on, and what comes to those steps later waits for nothing. */
    fun open(to: Int) {
        door.withLock {
            steps = maxOf(steps, to)
            woke.signalAll()
        }
    }

    /**
     * Waits for the gate to open to [step], or until [stopped] says the engine was cancelled or is ending: a gate
     * that never opens must not hold the engine's thread away from the cancel that would end its job. The wake-up
     * stands ready for a stop set without a word to this gate, which is what a cancel and an engine's end are.
     */
    internal fun pass(
        step: Int,
        stopped: () -> Boolean,
    ) {
        door.withLock {
            while (steps < step && !stopped()) woke.await(POLL_MILLIS, TimeUnit.MILLISECONDS)
        }
    }

    private companion object {
        const val POLL_MILLIS = 20L
    }
}
