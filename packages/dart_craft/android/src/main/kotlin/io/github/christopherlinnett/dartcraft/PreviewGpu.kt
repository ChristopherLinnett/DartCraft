package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

/**
 * An engine's own GPU preview, which holds several surfaces at once, each in a slot of its own, with the composition's
 * alpha carried premultiplied: the parent's engine on a device, and a stand-in in a test. A plugin never writes this:
 * [asBridgeEngine] answers it over the parent's engine.
 *
 * Each call that asks the engine takes its [PreviewTurn] last, as the parent's calls do: [PreviewTurn.IN_ORDER] waits
 * behind a long job the engine runs, and [PreviewTurn.UNLESS_BUSY] is refused with `BusyException` at the job's next
 * progress report instead, having run nothing. A slot's [GpuSlot.close] takes none, since it waits for nothing.
 */
interface EngineGpuPreview {
    /**
     * Attaches [window] in a slot of its own, and answers the slot. The refusals are the engine's own, and a refused
     * attach holds no slot: [GpuException] when it has no device to preview on or the window cannot be a preview, its
     * reason saying which; [InvalidParamsException] when the window's surface is no longer live, or another slot holds
     * it; [UnsupportedException] when the app holds no native library for windows; and `BusyException` as [turn] says.
     */
    suspend fun attach(
        window: PreviewWindow,
        turn: PreviewTurn,
    ): GpuSlot
}

/** One surface's slot of an engine's GPU preview, from its attach until it is closed or the engine lets it go. */
interface GpuSlot {
    /**
     * Whether the slot still holds its surface, as the engine answers it: no once the slot is closed, once the engine
     * let it go with its GPU or at its end, and once the surface's consumer is gone.
     */
    suspend fun holds(turn: PreviewTurn): Boolean

    /**
     * Draws one frame of the request [params] into the slot's surface, and answers what the surface did with it:
     * [Presented.SHOWN] when it showed the frame, [Presented.SKIPPED] when it took none of it — no buffer was free for
     * it in time, or the frame held nothing to draw. A refusal of the surface or the device is a [GpuException], whose
     * reason says which and what to do next.
     */
    suspend fun present(
        params: String,
        turn: PreviewTurn,
    ): Presented

    /**
     * Lets the slot go without waiting for the engine, from any thread: every call made after it, an attach of the same
     * window among them, finds the slot let go. Closing again does nothing.
     */
    fun close()
}

/**
 * The GPU feed: the engine's own preview, in a slot of this preview's own, and drawn by the engine's `present` alone.
 * No other preview of the engine shares its slot, its window or its lock.
 *
 * A draw presents into the slot that holds the surface's window as it is now. It attaches the window in a new slot,
 * letting the one before go, when the window is a new one, as the producer makes on a new size and when the platform
 * takes the surface, or when the engine answers that the slot holds its surface no more, as after its GPU went.
 *
 * Every call of the feed is asked on [TURN], so while the engine runs a long job it is refused at once with
 * `BusyException`, which is the answer of the draw or the attach that asked, and nothing of the feed waits for the
 * engine by a clock of its own. A frame's request is no call of the feed's: it is asked before the draw, of the
 * plugin's [PreviewRequests], and takes whatever turn the engine gives it.
 *
 * A refusal is the engine's answer, passed on as it is, and the draw tries nothing more. A refusal of the surface or
 * the device, a [GpuException] of the attach or the present, which carries the parent's reason, or the attach's
 * [InvalidParamsException] of a surface that is no longer live, fails as [SurfaceLost] carrying it; any other fails as
 * itself. One that meets a surface the platform took, or a new size replaced, while it was drawn is a frame not written,
 * which the preview draws again once the surface is back, or at the new size.
 */
internal class GpuFeed(
    private val engine: EngineGpuPreview,
    private val surface: PreviewSurface,
    private val trace: PreviewTrace,
) : PreviewFeed {
    override val kind = PreviewFeedMessage.GPU

    /** A coroutine's lock, because what it guards are the engine's own suspending calls. */
    private val lock = Mutex()

    /** The slot this feed holds and the window it attached there, or null when it holds none. Guarded by [lock]. */
    private var attached: Attached? = null

    override fun <T> locked(work: () -> T): T = runBlocking { lock.withLock(action = work) }

    /** Attaches the surface's window: a preview starts attached, and the caller reads the refusal of an attach. */
    internal suspend fun attachNow() {
        lock.withLock { attach(surface.window()) }
    }

    override suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): FrameWritten? =
        lock.withLock {
            if (!current()) return@withLock null
            try {
                val began = microsNow()
                present(params, current)?.let { FrameWritten(microsNow() - began, shown = it == Presented.SHOWN) }
            } finally {
                // A cleanup or the end that came meanwhile could not take the lock to let the slot go, so the draw does.
                if (!current()) letGo()
            }
        }

    /**
     * Presents [params] into the slot that holds the surface's window, attaching it first where none does, and answers
     * what the surface did with the frame, or null for a refusal that met a surface no longer this draw's.
     */
    private suspend fun present(
        params: String,
        current: () -> Boolean,
    ): Presented? {
        val window = surface.window()
        val slot =
            attached?.takeIf { it.window === window && it.slot.holds(TURN) }?.slot ?: run {
                letGo()
                try {
                    attach(window)
                } catch (refused: GpuException) {
                    return surfaceRefused(refused, current)
                } catch (dead: InvalidParamsException) {
                    return surfaceRefused(dead, current)
                }
            }
        return try {
            slot.present(params, TURN)
        } catch (refused: GpuException) {
            surfaceRefused(refused, current)
        }
    }

    private suspend fun attach(window: PreviewWindow): GpuSlot = engine.attach(window, TURN).also { attached = Attached(window, it) }

    /**
     * The engine refused the surface or its device with [refusal]: the surface is lost with it, unless the surface
     * stopped being this draw's meanwhile, which is the frame not written and no failure.
     */
    private fun surfaceRefused(
        refusal: CraftException,
        current: () -> Boolean,
    ): Nothing? {
        if (!current()) return null
        trace.note(surface.textureId, "the engine refused the preview's surface or device: ${refusal.message}")
        throw SurfaceLost(refusal)
    }

    override fun settle(millis: Long): Boolean {
        val began = microsNow()
        val free = runBlocking { withTimeoutOrNull(millis) { lock.lock() } } != null
        if (!free) {
            trace.note(
                surface.textureId,
                "a draw held the preview as its surface went, and was waited for ${(microsNow() - began) / MICROS_IN_A_MILLI} ms: " +
                    "it lets the engine's slot go as it ends",
            )
            return false
        }
        try {
            letGo()
        } finally {
            lock.unlock()
        }
        return true
    }

    /** Lets go of the slot this feed holds, without waiting for the engine. Called under [lock]. */
    private fun letGo() {
        attached?.slot?.close()
        attached = null
    }

    /** A slot, and the window attached in it. */
    private class Attached(
        val window: PreviewWindow,
        val slot: GpuSlot,
    )

    private companion object {
        /**
         * The turn every call of the feed takes: a call of the feed made while the engine runs a long job is answered
         * at once, as busy, where one made in order would wait out the job.
         */
        val TURN = PreviewTurn.UNLESS_BUSY
        const val MICROS_IN_A_MILLI = 1000.0
    }
}

/**
 * The GPU feed of an engine that has one: its [BridgeEngine.gpuPreview], in a slot of its own for each preview. An
 * engine with none draws frames, and the log says so. One whose attach is refused, because it has no device to preview
 * on, the surface will not take the alpha or the app holds no library for windows, also draws frames: the host lets
 * that surface go and makes a fresh one, so an app sees one texture id however the feed came out. Any other refusal of
 * the attach fails `create` with it, `BusyException` while the engine runs a long job among them: a feed is kept for
 * the preview's life, and a busy engine must not leave a preview on the frame feed for good.
 */
class ParentGpuFeeds(
    private val trace: PreviewTrace = LogTrace,
) : GpuFeeds {
    override suspend fun attach(
        engine: BridgeEngine,
        surface: PreviewSurface,
    ): PreviewFeed? {
        val preview =
            engine.gpuPreview ?: run {
                trace.note(surface.textureId, "the engine under this preview has no GPU preview of its own, so this preview draws frames")
                return null
            }
        val feed = GpuFeed(preview, surface, trace)
        return try {
            feed.attachNow()
            feed
        } catch (refused: GpuException) {
            refusedAttach(surface, refused)
        } catch (refused: InvalidParamsException) {
            refusedAttach(surface, refused)
        } catch (refused: UnsupportedException) {
            refusedAttach(surface, refused)
        }
    }

    /** Nothing is asked for a device: the frame feed draws on a fresh surface instead. */
    private fun refusedAttach(
        surface: PreviewSurface,
        refusal: CraftException,
    ): PreviewFeed? {
        trace.note(surface.textureId, "the engine refused the preview attach: ${refusal.message}")
        return null
    }
}
