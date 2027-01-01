package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * How one preview's texture is filled. A preview has one feed for its whole life: one set of rules for what its
 * surface goes through, and a surface one way has written takes no other.
 *
 * This is the one seam between a preview and what draws it: the frame feed, where the engine renders each frame
 * to bytes that the bridge writes into the surface, and the GPU feed, where the engine draws into the surface
 * itself, attaching through [GpuFeeds] over the engine's [BridgeEngine.gpuPreview].
 */
interface PreviewFeed {
    /** Which feed this is, as Dart is told. */
    val kind: PreviewFeedMessage

    /**
     * The turn this feed's calls of the engine take behind a long job. A frame's request, which is asked before the
     * feed draws it, takes the same: one asked in order would wait out the job ahead of a draw that does not wait.
     */
    val turn: PreviewTurn

    /** Runs [work] under the lock every new size and every write of this feed is made under. */
    fun <T> locked(work: () -> T): T

    /**
     * Waits for a write that is under way, for no longer than [millis], and answers whether it saw the surface
     * free. A GPU feed then lets go of its slot of the engine's preview without waiting for the engine, and a draw
     * it did not see end lets the slot go as it ends. Called when the platform takes the surface, on the main
     * thread, and when the preview ends.
     */
    fun settle(millis: Long): Boolean

    /**
     * Draws the engine request [params] into the surface, which is [size] pixels, and answers how the write went —
     * on a frame feed the whole write, which always shows its frame, on a GPU feed the engine's `present`, which
     * answers once the frame is submitted and before the GPU has drawn it, and says whether the surface showed it —
     * or null when it wrote nothing. It writes only while [current] still answers true once it holds the lock: a
     * draw whose surface was taken, resized or let go meanwhile writes nothing. A surface that cannot be written
     * fails as [SurfaceLost].
     */
    suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): FrameWritten?
}

/**
 * A frame that went into the surface: getting it there took [millis] microseconds, and [shown] says whether the
 * surface showed it. A frame feed's write always shows; a GPU feed answers with what its present said, and a frame
 * a present rendered onto a surface that showed nothing is shown false.
 */
class FrameWritten(
    val millis: Long,
    val shown: Boolean,
)

/**
 * A preview's surface could not be written: on the frame feed twice over, as the platform took it without saying so,
 * and on the GPU feed as the engine refused the surface or its device, with the refusal that is the cause.
 */
class SurfaceLost(
    cause: Throwable,
) : Exception("the preview's surface could not be written: $cause", cause)

/**
 * The seam the GPU feed joins at: what attaches an engine's own GPU preview to a preview's surface with
 * premultiplied alpha, for an engine that has a GPU.
 */
fun interface GpuFeeds {
    /**
     * The GPU feed of [engine] on [surface], or null when the engine refuses the attach, as one with no device
     * does. It only asks whether the engine can: it never asks the engine to find a device, which would be an
     * action of its own and could take minutes. `BusyException` says that a long job kept the engine from answering,
     * and it is asked again at the preview's first draw. Anything else it throws fails the preview's `create`.
     */
    suspend fun attach(
        engine: BridgeEngine,
        surface: PreviewSurface,
    ): PreviewFeed?
}

/**
 * The feed of a preview whose surface is offered to the engine. [decide] asks [attach], the [GpuFeeds.attach] of that
 * surface, as the preview is made and again at each draw, until the engine decides the feed for the preview's whole
 * life: the GPU feed it answers, or, where it answers none, the frame feed [frames] makes. An engine busy with a long
 * job decides nothing, and neither does its refusal of a surface that went while it was asked. Until it is decided this
 * says that it is the GPU feed, which is what the preview was started on.
 */
internal class OfferedFeed(
    private val attach: suspend () -> PreviewFeed?,
    private val frames: () -> PreviewFeed,
) : PreviewFeed {
    /** Guards the surface until the feed is decided, which has a lock of its own from then on. */
    private val deciding = Mutex()

    /** The feed the engine's answer decided, or null before. Set under [deciding]. */
    @Volatile private var decided: PreviewFeed? = null

    override val kind get() = decided?.kind ?: PreviewFeedMessage.GPU

    override val turn get() = decided?.turn ?: PreviewTurn.UNLESS_BUSY

    override fun <T> locked(work: () -> T): T =
        runBlocking { deciding.withLock { decided.let { if (it == null) work() else it.locked(work) } } }

    override fun settle(millis: Long): Boolean {
        runBlocking { withTimeoutOrNull(millis) { deciding.withLock { } } } ?: return false
        return decided?.settle(millis) ?: true
    }

    /** The feed as decided, now or before, or null where [current] says that the surface went before it could be. */
    suspend fun decide(current: () -> Boolean): PreviewFeed? =
        deciding.withLock {
            decided ?: run {
                if (!current()) return null
                val attached = attach()
                // A refusal of a surface taken or let go meanwhile tells of that surface alone, and not of the engine.
                if (attached == null && !current()) return null
                (attached ?: frames()).also { decided = it }
            }
        }

    override suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): FrameWritten? = decide(current)?.draw(params, size, current)
}

/**
 * The frame feed: the engine's own `frame`, in premultiplied BGRA, written into the surface.
 *
 * The render and the reordering of its bytes run outside the lock, so the lock is held for a write alone and a
 * cleanup on the main thread never waits for a render. The engine renders on its one thread whoever asks.
 */
internal class FrameFeed(
    private val preview: Long,
    private val engine: BridgeEngine,
    private val surface: PreviewSurface,
    private val now: () -> Long,
    private val trace: PreviewTrace,
) : PreviewFeed {
    private val lock = ReentrantLock()

    override val kind = PreviewFeedMessage.FRAME

    /**
     * The engine's `frame` takes no turn: it waits for every call before it, a long job among them. So the request,
     * which comes before it, is what keeps a frame from being asked for while such a job runs, where it asks the
     * engine anything.
     */
    override val turn = PreviewTurn.UNLESS_BUSY

    override fun <T> locked(work: () -> T): T = lock.withLock(work)

    override fun settle(millis: Long): Boolean {
        if (lock.tryLock()) {
            lock.unlock()
            return true
        }
        // A write, or a new size, holds the lock: a cleanup or an end that meets one is the rare thing to note.
        val began = now()
        val free = lock.tryLock(millis, TimeUnit.MILLISECONDS)
        if (free) lock.unlock()
        trace.note(
            preview,
            "a write or a new size held the surface as it was taken or let go, and was waited for " +
                "${(now() - began) / MICROS_IN_A_MILLI} ms${if (free) "" else ", and given up"}",
        )
        return free
    }

    override suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): FrameWritten? {
        val frame = engine.frame(params, PixelFormat.BGRA8_PREMULTIPLIED)
        if (frame.format != PixelFormat.BGRA8_PREMULTIPLIED || !frame.holdsPixelRows) {
            val words =
                "the engine answered a preview frame that is not ${frame.width} x ${frame.height} pixels of " +
                    "premultiplied BGRA: ${frame.data.size} bytes of ${frame.format}"
            throw FlutterError("internal", words, mapOf("detail" to words))
        }
        if (surface.load(frame)) trace.note(preview, "buffers made for a frame of ${frame.width} x ${frame.height}")
        return lock.withLock {
            if (!current()) return@withLock null
            val began = now()
            try {
                surface.post(size)
            } catch (
                @Suppress("TooGenericExceptionCaught") gone: Exception,
            ) {
                // The surface went without notice. The producer hands out a fresh one when asked again, so one
                // more write tells a surface that was replaced from one that cannot be had.
                trace.note(preview, "a write failed and is tried once more on a fresh surface: $gone")
                try {
                    surface.post(size)
                } catch (
                    @Suppress("TooGenericExceptionCaught") again: Exception,
                ) {
                    throw SurfaceLost(again)
                }
            }
            // What reaches Flutter's texture is always shown: a frame this feed does not write is refused before
            // it is written, and never written-and-shown-nothing.
            FrameWritten(now() - began, shown = true)
        }
    }

    private companion object {
        const val MICROS_IN_A_MILLI = 1000.0
    }
}
