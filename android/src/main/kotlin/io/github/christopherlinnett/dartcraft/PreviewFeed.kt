package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * How one preview's texture is filled. A preview has one feed for its whole life: one set of rules for what its
 * surface goes through, and a surface one way has written takes no other.
 *
 * This is the one seam between a preview and what draws it. The frame feed is the feed this package has; a feed
 * that attaches the engine's own GPU preview to the surface joins here, through [GpuFeeds].
 */
interface PreviewFeed {
    /** Which feed this is, as Dart is told. */
    val kind: PreviewFeedMessage

    /** Runs [work] under the lock every new size and every write of this feed is made under. */
    fun <T> locked(work: () -> T): T

    /**
     * Waits for a write that is under way, for no longer than [millis], and answers whether it saw the surface
     * free. Called on the main thread when the platform takes the surface.
     */
    fun settle(millis: Long): Boolean

    /**
     * Draws the engine request [params] into the surface, which is [size] pixels, and answers how long the write
     * took, in microseconds, or null when it wrote nothing. It writes only while [current] still answers true once
     * it holds the lock: a draw whose surface was taken, resized or let go meanwhile writes nothing. A surface
     * that cannot be written fails as [SurfaceLost].
     */
    suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): Long?
}

/** A preview's surface could not be written, twice over: the platform took it without saying so. */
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
     * action of its own and could take minutes.
     */
    suspend fun attach(
        engine: BridgeEngine,
        surface: PreviewSurface,
    ): PreviewFeed?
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
    ): Long? {
        val frame = engine.frame(params, PixelFormat.BGRA8_PREMULTIPLIED)
        val pixels = frame.width.toLong() * frame.height.toLong()
        if (frame.format != PixelFormat.BGRA8_PREMULTIPLIED || pixels == 0L || frame.data.size.toLong() != pixels * BYTES_PER_PIXEL) {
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
            now() - began
        }
    }

    private companion object {
        const val BYTES_PER_PIXEL = 4
        const val MICROS_IN_A_MILLI = 1000.0
    }
}
