package io.github.christopherlinnett.dartcraft

import android.content.Context
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.craftbridge.ffi.core.GpuChoice
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * The engines one Flutter engine started, and the bridge's answer to every call Dart makes of them.
 *
 * Every body runs inside [onIo]: each parent engine has one thread, which resumes every call made of it, and
 * whatever runs on that thread after a call answers holds every other call of the same engine back. A reply
 * read or encoded there, or on the platform thread, would be such work, so a body does none of it before the hop.
 *
 * A host ends the engines it started when it is [detach]ed, and no others: the engines of another Flutter engine
 * in the same process are theirs. An engine that has ended is remembered only as [EndedEngines] says: a second shut
 * down of it succeeds and its `recovery` answers, and every other call of its handle is refused as not started.
 *
 * A job's progress goes to Dart through [events], each word of an engine's background tasks through [tasks], and a
 * frame's bytes into [memory], whose block is [delivery]'s from the answer until Dart takes it; a test watches all
 * four. Its previews are a [PreviewHost]'s, which a host with no texture registry, as a unit test's is, can make none
 * of.
 */
class CraftBridgeHost(
    private val context: Context,
    private val defaultFolders: (Context) -> Folders = Folders::appDefault,
    private val encodeReply: (String) -> ByteArray = { it.toByteArray(Charsets.UTF_8) },
    events: JobEventSender = JobEventSender(),
    private val tasks: TaskEventSender = TaskEventSender(),
    private val memory: FrameMemory = CLibraryMemory,
    private val previews: PreviewHost = PreviewHost(),
    private val delivery: BlockDelivery = BlockDelivery.process,
) : CraftBridgeApi {
    private val engines = ConcurrentHashMap<Long, Held>()

    /** Guards every move of an engine into or out of [engines] with what [ended] remembers of it. */
    private val table = Any()
    private val ended = EndedEngines()
    private val jobs = HostJobs(events, ::engineFor)

    @Volatile private var detached = false

    private class Held(
        val noun: String,
        val engine: BridgeEngine,
        val gpu: GpuChoice,
        /** What the engine's `recovery` answered at its start, kept for after its end. */
        val recovery: KeptRecovery,
    )

    override suspend fun beginSession(): BlockSessionMessage = onIo { delivery.begin() }

    override suspend fun appDefaultFolders(): FoldersMessage =
        onIo { defaultFolders(context).toFoldersMessage() }

    override suspend fun startEngine(
        noun: String,
        options: StartMessage,
    ): Long =
        onIo {
            val starter = EngineRegistry.starterFor(noun)
            val folders = options.folders?.toFolders() ?: defaultFolders(context)
            val gpu =
                when (options.gpu) {
                    GpuChoiceMessage.PREFERRED -> GpuChoice.PREFERRED
                    GpuChoiceMessage.CPU_ONLY -> GpuChoice.CPU_ONLY
                }
            val engine = starter.start(context, folders, gpu)
            // The parent's report never changes, so it is read once, here: a shut down then asks nothing of an engine
            // but its end, and an engine that is failing or slow to answer cannot hold the end up.
            val started = Held(noun, engine, gpu, KeptRecovery { messageOf(engine.recovery()) })
            val handle = nextHandle.incrementAndGet()
            // Listened to before Dart is told the handle, so no task Dart starts lands untold. An engine that refuses
            // the listener is no engine Dart is given: the start fails as it refused, and the engine is ended. A shut
            // down that fails has ended the engine all the same, and the refusal is what Dart is told.
            tasks.follow(handle)
            try {
                engine.listenForTasks { tasks.post(handle, it) }
            } catch (@Suppress("TooGenericExceptionCaught") failure: Throwable) {
                tasks.forget(handle)
                runCatching { engine.shutDown() }
                throw failure
            }
            val refused =
                synchronized(table) {
                    if (!detached) engines[handle] = started
                    detached
                }
            if (refused) {
                // The Flutter engine went while this start ran: nothing is left to call the engine, and nothing
                // would end it.
                tasks.forget(handle)
                engine.shutDown()
                throw FlutterError("not-started", "the Flutter engine this engine was started for has detached", null)
            }
            handle
        }

    override suspend fun boundTaskWords(
        words: Long,
        bytes: Long,
    ) {
        onIo { tasks.bound(words, bytes) }
    }

    override suspend fun runningEngines(): List<RunningEngineMessage> =
        onIo {
            engines.entries
                .sortedBy { it.key }
                .map { RunningEngineMessage(handle = it.key, noun = it.value.noun) }
        }

    override suspend fun request(
        session: Long,
        handle: Long,
        method: String,
        params: ByteArray,
    ): ReplyMessage =
        carryingBlock(session, REPLY_DETACHED, REPLY_ENDED) { block ->
            // Decoding the parameters and reading the reply are the work the hop is for.
            replyOf(engineFor(handle).request(method, String(params, Charsets.UTF_8)), block)
        }

    override suspend fun mcp(
        session: Long,
        handle: Long,
        line: ByteArray,
    ): ReplyMessage? =
        carryingBlock(session, REPLY_DETACHED, REPLY_ENDED) { block ->
            engineFor(handle).mcp(String(line, Charsets.UTF_8))?.let { replyOf(it, block) }
        }

    override suspend fun recovery(
        session: Long,
        handle: Long,
    ): RecoveryMessage =
        carryingBlock(session, REPLY_DETACHED, REPLY_ENDED) { block ->
            // The parent's engine answers `recovery` after its end, with what it answered at its start, so an engine
            // this host ended answers it from what the host kept.
            val report =
                engines[handle]?.engine?.recovery()?.let(::messageOf)
                    ?: (synchronized(table) { ended.recoveryOf(handle) } ?: throw notStarted(handle)).getOrThrow()
            report.refusedIfOver().crossing { replyOf(it, block) }
        }

    /** This report from the parent's engine, as the bridge answers it: its parts, with its notes made messages. */
    private fun messageOf(report: Recovery): RecoveryMessage =
        RecoveryMessage(
            removed = report.removed,
            untouched = report.untouched,
            refused = report.refused.map { RecoveryNoteMessage(path = it.path, reason = it.reason) },
            failed = report.failed.map { RecoveryNoteMessage(path = it.path, reason = it.reason) },
            journal = report.journal,
        )

    override suspend fun shutDown(handle: Long) {
        onIo {
            val end = Job()
            // Taken out first, so a call made while the engine ends is refused as not started rather than waiting
            // on an engine that is going, and remembered in the same step, so a second shut down always finds it in
            // the one place or the other. Whichever call takes it out is the one that ends it.
            val held = synchronized(table) { engines.remove(handle)?.also { ended.remember(handle, it.recovery, end) } }
            if (held == null) {
                // The parent's engine answers a second shut down with success once the engine has stopped, so an app
                // that starts another over the same folders after either call finds nothing of this one running. A
                // handle the bridge never started, or has forgotten, is refused.
                (synchronized(table) { ended.endOf(handle) } ?: throw notStarted(handle)).join()
                return@onIo
            }
            try {
                jobs.engineEnded(handle)
                tasks.forget(handle)
                previews.engineEnded(handle)
                held.engine.shutDown()
            } finally {
                end.complete()
            }
        }
    }

    override suspend fun reserveJob(): Long = onIo { jobs.reserve() }

    override suspend fun runJob(
        session: Long,
        handle: Long,
        job: Long,
        method: String,
        params: ByteArray,
        systemHeld: Boolean,
    ): ReplyMessage =
        carryingBlock(session, REPLY_DETACHED, REPLY_ENDED) { block ->
            replyOf(jobs.run(handle, job, method, String(params, Charsets.UTF_8)), block)
        }

    override suspend fun cancelJob(job: Long) {
        onIo { jobs.cancel(job) }
    }

    // The parent's Kotlin SDK takes no word of a hold, here or as `runJob` starts a job, so there is nobody to tell:
    // Dart's `CraftJob.systemHeld` says why.
    override suspend fun sayJobSystemHeld(
        job: Long,
        held: Boolean,
    ) = onIo {}

    override suspend fun listJobs(): List<HeldJobMessage> = onIo { jobs.held() }

    override suspend fun awaitJob(
        session: Long,
        job: Long,
    ): ReplyMessage = carryingBlock(session, REPLY_DETACHED, REPLY_ENDED) { block -> replyOf(jobs.join(job), block) }

    override suspend fun forgetJob(job: Long) {
        onIo { jobs.forget(job) }
    }

    override suspend fun frame(
        session: Long,
        handle: Long,
        params: ByteArray,
        format: FrameFormatMessage,
    ): FrameMessage =
        carryingBlock(session, FRAME_DETACHED, FRAME_ENDED) { block ->
            val asked =
                when (format) {
                    FrameFormatMessage.BGRA8PREMULTIPLIED -> PixelFormat.BGRA8_PREMULTIPLIED
                    FrameFormatMessage.RGBA8STRAIGHT -> PixelFormat.RGBA8_STRAIGHT
                    FrameFormatMessage.PNG -> PixelFormat.PNG
                }
            engineFor(handle).frame(String(params, Charsets.UTF_8), asked).copiedTo(memory, asked, block)
        }

    override suspend fun createPreview(
        session: Long,
        handle: Long,
        size: PreviewSizeMessage,
    ): PreviewMessage =
        onIo {
            val held = engines[handle] ?: throw notStarted(handle)
            previews.create(session, handle, held.engine, held.gpu == GpuChoice.CPU_ONLY, size.pixels()) { engines[handle] === held }
        }

    override suspend fun showPreview(
        preview: Long,
        token: Long,
        source: ByteArray,
        seconds: Double,
    ): PreviewAnswerMessage = onIo { previews.answered(preview) { it.show(token, source, seconds) } }

    override suspend fun playPreview(
        preview: Long,
        token: Long,
        source: ByteArray,
        play: PreviewPlayMessage,
    ): PreviewStartMessage = onIo { previews.answered(preview) { it.play(token, source, play) } }

    override suspend fun awaitPlayEnd(
        preview: Long,
        token: Long,
    ) = onIo { previews.answered(preview) { it.playEnd(token) } }

    override suspend fun stopPlay(
        preview: Long,
        token: Long,
    ): PreviewAnswerMessage = onIo { previews.answered(preview) { it.stopPlay(token) } }

    override suspend fun stopPreview(
        preview: Long,
        token: Long,
    ): PreviewAnswerMessage = onIo { previews.answered(preview) { it.stop(token) } }

    override suspend fun shownPreview(preview: Long): PreviewAnswerMessage = onIo { previews.preview(preview).shown() }

    override suspend fun sizePreview(
        preview: Long,
        size: PreviewSizeMessage,
    ): PreviewSizeMessage = onIo { previews.preview(preview).resize(size.pixels()) }

    override suspend fun endPreview(preview: Long) {
        onIo { previews.end(preview) }
    }

    /**
     * Ends every preview this host made, at once, and every engine it started, and refuses new starts. Answers the
     * job that ends the engines, which a caller that wants them gone joins; the Flutter engine's own thread, the
     * main one, which this is called on, never waits for an engine. It gives no block back that an answer carried:
     * the Flutter engine's Dart may be taking it at this moment, and its end, which comes after, gives back what it
     * did not take.
     */
    fun detach(): Job {
        val ending =
            synchronized(table) {
                detached = true
                ended.clear()
                engines.keys.toList().mapNotNull { handle -> engines.remove(handle)?.also { tasks.forget(handle) } }
            }
        previews.detach()
        return CoroutineScope(Dispatchers.IO).launch {
            for (held in ending) {
                // One engine that cannot end must not leave the others running.
                try {
                    held.engine.shutDown()
                } catch (failure: CancellationException) {
                    throw failure
                } catch (@Suppress("TooGenericExceptionCaught") failure: Exception) {
                    // Nothing is left to report it to: the Flutter engine this host answered is gone.
                }
            }
        }
    }

    /**
     * [reply], a request's reply as its engine answered it, as what crosses, with [reply] closed once whatever this
     * ends with. A reply over [MAX_REPLY_BYTES] is refused before any of it is read: no part of the bridge's path to
     * Dart can refuse one itself once it is made. A reply of more than [NATIVE_REPLY_BYTES] is read into native memory,
     * whose address goes in [block]; a smaller one is read whole, as the bytes the channel carries.
     */
    private fun replyOf(
        reply: EngineReply,
        block: AtomicLong,
    ): ReplyMessage =
        reply.use {
            val size = it.refuseIfOver()
            if (size > NATIVE_REPLY_BYTES) it.copiedTo(memory, size, block) else heldReply(it.bytes(size))
        }

    /**
     * [text], an engine's `mcp` reply, a job's result or a recovery report, which are text, as what crosses: refused,
     * put into native memory or carried as bytes as a request's reply is, the bytes encoded from the text.
     */
    private fun replyOf(
        text: String,
        block: AtomicLong,
    ): ReplyMessage {
        val counted = text.refuseIfOver()
        // A character is at most three bytes, so a text of few characters is small whatever it holds.
        val size = counted ?: if (text.length.toLong() * MAX_BYTES_PER_CHAR <= NATIVE_REPLY_BYTES) 0L else text.utf8Length()
        return if (size > NATIVE_REPLY_BYTES) text.encodedTo(memory, size, block) else heldReply(encodeReply(text))
    }

    /**
     * Runs [body] as every body runs, on the IO dispatcher, and answers what it answers. The memory [body] puts in
     * its block is this call's until [delivery] takes it over, which is the last thing done before the answer is sent:
     * whatever ends the call without an answer gives the block back here, once. That is a copy that fails, a cancel
     * that lands after the copy, when the hop throws its result away, a Flutter engine that went while the answer was
     * made, which [detachedWords] refuses the call with, and a Dart that ended meanwhile, which [endedWords] does.
     */
    private suspend fun <T> carryingBlock(
        session: Long,
        detachedWords: String,
        endedWords: String,
        body: suspend (AtomicLong) -> T,
    ): T {
        val block = AtomicLong()
        return try {
            val answer = onIo { body(block) }
            if (detached) throw FlutterError("not-started", detachedWords, null)
            val made = block.get()
            if (made != 0L && !delivery.offer(session, made, memory)) throw FlutterError("not-started", endedWords, null)
            answer
        } catch (
            @Suppress("TooGenericExceptionCaught") failure: Throwable,
        ) {
            block.get().takeIf { it != 0L }?.let(memory::free)
            throw failure
        }
    }

    private fun engineFor(handle: Long): BridgeEngine = (engines[handle] ?: throw notStarted(handle)).engine

    private companion object {
        /** One count for the process, so a handle is never two engines' even across Flutter engines. */
        val nextHandle = AtomicLong()

        const val FRAME_DETACHED = "the Flutter engine this frame was rendered for has detached"
        const val REPLY_DETACHED = "the Flutter engine this reply was made for has detached"
        const val REPLY_ENDED = "the Dart isolate this reply was made for has ended"
        const val FRAME_ENDED = "the Dart isolate this frame was rendered for has ended"
    }
}

/** The refusal of a call that names an engine this host does not hold: one that has ended, or never started. */
internal fun notStarted(handle: Long) = FlutterError("not-started", "no engine is running under handle $handle", null)

/**
 * Runs [body] on the IO dispatcher, whatever thread called, and answers what it answers, with any failure as the
 * [FlutterError] Dart reads. This is the hop every body takes first: nothing of a call runs before it.
 */
private suspend fun <T> onIo(body: suspend () -> T): T =
    try {
        withContext(Dispatchers.IO) { body() }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (@Suppress("TooGenericExceptionCaught") failure: Throwable) {
        throw failure.toFlutterError()
    }

private fun FoldersMessage.toFolders() =
    Folders(
        container = container,
        bundle = bundle,
        config = config,
        cache = cache,
        models = models,
        staged = staged,
        plugins = plugins,
        fonts = fonts,
    )

private fun Folders.toFoldersMessage() =
    FoldersMessage(
        container = container,
        bundle = bundle,
        config = config,
        cache = cache,
        models = models,
        staged = staged,
        plugins = plugins,
        fonts = fonts,
    )
