package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The calls of an engine's own GPU preview, each with the composition's alpha carried premultiplied: the parent's
 * engine on a device, and a stand-in in a test. A plugin never writes this: [asBridgeEngine] answers it over the
 * parent's engine.
 */
interface EngineGpuCalls {
    /** Whether the engine already previews [window]. */
    suspend fun holds(window: PreviewWindow): Boolean

    /**
     * Attaches the engine's preview to [window], letting go of whatever surface it previewed before. The refusals are
     * the engine's own: [GpuException] when it has no device to preview on or the window cannot be a preview,
     * [InvalidParamsException] when the window's surface is no longer live, [UnsupportedException] when the app holds
     * no native library for windows.
     */
    suspend fun attach(window: PreviewWindow)

    /**
     * Draws one frame of the request [params] into the window attached, and answers what the surface did with it:
     * [Presented.SHOWN] when it showed the frame, [Presented.SKIPPED] when it took none of it — no buffer was free
     * for it in time, or the frame held nothing to draw.
     */
    suspend fun present(params: String): Presented

    /** Lets go of the window attached. Doing so with none attached is no failure. */
    suspend fun detach()
}

/**
 * An engine's GPU preview as its previews share it. The engine holds one preview surface for all its handles, so
 * every size, attach, present, detach and redraw of every preview of one engine is under this one [lock], and this
 * is what knows which preview's window the engine holds.
 */
class EnginePreview(
    private val calls: EngineGpuCalls,
) {
    /** A coroutine's lock, because what it guards are the engine's own suspending calls. */
    internal val lock = Mutex()

    /**
     * The window the last attach asked for, which the engine holds unless it refused or has let go. It is kept and
     * not asked, because a window the platform has taken names no live surface to ask about. Guarded by [lock].
     */
    private var asked: PreviewWindow? = null

    internal suspend fun holds(window: PreviewWindow): Boolean = calls.holds(window)

    /**
     * Noted before the call, so an attach whose wait was given up still counts: the engine runs it in its turn, and a
     * later cleanup of this window must let it go.
     */
    internal suspend fun attach(window: PreviewWindow) {
        asked = window
        calls.attach(window)
    }

    internal suspend fun present(params: String): Presented = calls.present(params)

    /**
     * Lets the preview go when [window] is the one last attached, and answers whether it did. A cleanup of a preview
     * the engine has since moved on from must leave the newer preview's surface alone.
     */
    internal suspend fun detachIfAttached(window: PreviewWindow): Boolean {
        if (asked !== window) return false
        calls.detach()
        asked = null
        return true
    }
}

/**
 * The GPU feed: the engine's own preview, attached to the preview's surface with the composition's alpha carried
 * premultiplied, and drawn by the engine's `present` alone.
 *
 * A draw takes this preview's window fresh under the engine's lock. The last handle to attach holds the preview, so a
 * draw of a handle the engine no longer previews attaches its own window first, and every draw lands in its own
 * preview's surface.
 *
 * A present the surface or the device refuses is retried on a window taken fresh, then on one the producer is forced
 * to make: a window just detached tells a replaced surface from a dead one, and a window nobody has attached yet tells
 * the dead from the live. Each retry first asks whether the surface is still this draw's, since a cleanup or a new size
 * that came meanwhile owns it now. Nothing left to try means the surface or the device went without saying so: the
 * feed fails as [SurfaceLost] carrying the engine's own refusal, and draws through no other feed.
 *
 * **No answer is a failure too.** Everything the feed asks of the engine waits at most [answerMillis], and so does its
 * turn on the engine's lock: an unbounded wait would hold the lock of every preview of the engine and leave the app's
 * calls unanswered with no error. What the engine
 * does while it does not answer is not known; this only ends the wait, in a typed `lost`. The call given up is
 * cancelled, which the engine may or may not take to end the work, and the engine's own thread runs whatever is asked
 * later in its order.
 */
internal class GpuFeed(
    private val engine: EnginePreview,
    private val surface: PreviewSurface,
    private val trace: PreviewTrace,
    private val answerMillis: Long,
    private val scope: CoroutineScope,
    private val detaching: CoroutineDispatcher,
) : PreviewFeed {
    override val kind = PreviewFeedMessage.GPU

    /** The window this feed last attached the engine to, or null when it holds none. Guarded by the engine's lock. */
    private var attached: PreviewWindow? = null

    /**
     * The lock is held by whatever the engine was asked before, which a cancel does not always end, so its turn is waited
     * for as long as an answer is and no longer.
     */
    override fun <T> locked(work: () -> T): T = runBlocking { answered("earlier call") { engine.lock.withLock(action = work) } }

    /** Attaches the engine to this surface's window: a preview starts attached, and a draw reattaches from then on. */
    internal suspend fun attachNow() =
        answered("attach") {
            engine.lock.withLock { attach(surface.window()) }
        }

    override suspend fun draw(
        params: String,
        size: PixelSize,
        current: () -> Boolean,
    ): FrameWritten? =
        answered("frame") {
            engine.lock.withLock {
                if (!current()) return@withLock null
                val began = microsNow()
                drawOrRetry(params, current)?.let { FrameWritten(microsNow() - began, shown = it == Presented.SHOWN) }
            }
        }

    /**
     * Draws [params], retrying as the class says, and answers what the surface did with the frame, [Presented.SKIPPED]
     * among them: a skipped present rendered the frame onto a surface that showed nothing. Null when the surface
     * stopped being this draw's before a retry, which is a frame not written and no failure.
     */
    private suspend fun drawOrRetry(
        params: String,
        current: () -> Boolean,
    ): Presented? {
        val first = windowDraw(surface.window(), params)
        if (first is WindowDraw.Answered) return first.presented
        // Only a refusal gets past the line above; the cast says so to the compiler.
        trace.note(surface.textureId, "a preview present failed: ${(first as WindowDraw.Refused).refusal}: trying a fresh window")
        attached?.let { old -> if (engine.detachIfAttached(old)) attached = null }
        if (!current()) return null
        val second = windowDraw(surface.window(), params)
        if (second is WindowDraw.Answered) return second.presented
        if (!current()) return null
        // No window is left to try after this one: the surface or the device is gone without a word.
        return when (val last = windowDraw(surface.forcedWindow(), params)) {
            is WindowDraw.Answered -> last.presented
            is WindowDraw.Refused -> throw SurfaceLost(last.refusal)
        }
    }

    /**
     * Draws one frame to [window], attaching it first unless the engine already previews it, and answers how it went:
     * what the present said of the frame, or the refusal that is the surface's or the device's. An attach says a dead
     * surface with [InvalidParamsException]; a present says the same words of its request, which is the caller's to
     * hear and no fault of the surface.
     */
    private suspend fun windowDraw(
        window: PreviewWindow,
        params: String,
    ): WindowDraw {
        try {
            if (!engine.holds(window)) attach(window)
        } catch (dead: InvalidParamsException) {
            return WindowDraw.Refused(dead)
        } catch (refused: GpuException) {
            return WindowDraw.Refused(refused)
        }
        return try {
            WindowDraw.Answered(engine.present(params))
        } catch (refused: GpuException) {
            WindowDraw.Refused(refused)
        }
    }

    private suspend fun attach(window: PreviewWindow) {
        attached = window
        engine.attach(window)
    }

    /** Runs [work] for at most [answerMillis]; past that the engine has not answered, which is told as [SurfaceLost]. */
    private suspend fun <T> answered(
        what: String,
        work: suspend () -> T,
    ): T =
        try {
            withTimeout(answerMillis) { work() }
        } catch (late: TimeoutCancellationException) {
            val words = "the engine did not answer the preview's $what within $answerMillis ms"
            trace.note(surface.textureId, words)
            throw SurfaceLost(GpuException(words, words).apply { initCause(late) })
        }

    override fun settle(millis: Long): Boolean {
        // Nothing of this feed is attached, as after a cleanup that let it go already: there is nothing to wait for.
        if (engine.lock.tryLock()) {
            val idle = try { attached == null } finally { engine.lock.unlock() }
            if (idle) return true
        }
        val began = microsNow()
        // Started in this frame, so the engine's lock is taken, or queued for in its order, before this returns: any
        // attach that comes after the cleanup waits behind the detach, however long a worker takes to be free for it.
        val letGo = scope.launch(start = CoroutineStart.UNDISPATCHED) { engine.lock.withLock { releasePreview() } }
        // The wait is on the job and not on the engine's call, so no call, whether or not it answers a cancel, can hold
        // the main thread past [millis].
        val free = runBlocking { withTimeoutOrNull(millis) { letGo.join() } } != null
        if (!free) {
            trace.note(
                surface.textureId,
                "letting the engine's preview of this surface go took over $millis ms: left to the engine, " +
                    "waited for ${(microsNow() - began) / MICROS_IN_A_MILLI} ms",
            )
        }
        return free
    }

    /**
     * Lets the engine's preview of this surface go, under the engine's lock and off the main thread, on [detaching]:
     * the detach takes its turn on the engine's thread behind whatever that is doing, an export included. A detach that does not answer
     * within [answerMillis] is cancelled and the lock released, and until then nothing else is drawn through this
     * engine, so a later attach cannot overtake it. A detach that fails is swallowed, since the surface goes
     * regardless and the next attach replaces what is held.
     *
     * The answer time is measured around the engine's call, never around the wait for a worker to carry it: a
     * dispatch cancelled by an elapsed timer takes the call with it, and the engine would keep previewing a window
     * nothing left to detach it. The wait for a worker is waited for under the engine's lock, which is what holds a
     * later attach behind the detach however long a worker takes to be free.
     */
    private suspend fun releasePreview() {
        val ours = attached ?: return
        val answered =
            withContext(detaching) {
                try {
                    val detached = withTimeoutOrNull(answerMillis) { engine.detachIfAttached(ours) }
                    if (detached == true) attached = null
                    detached != null
                } catch (failure: CraftException) {
                    trace.note(surface.textureId, "detaching the preview as its surface went failed: $failure")
                    true
                }
            }
        if (!answered) trace.note(surface.textureId, "the engine did not detach the preview within $answerMillis ms: left to the next attach")
    }

    private companion object {
        const val MICROS_IN_A_MILLI = 1000.0
    }
}

/**
 * What trying one window to draw a frame came to: the present answered, or this window refused to draw at all.
 * A refusal is carried, not thrown, because the class says a refused window is tried once more before it means
 * the surface is gone.
 */
private sealed interface WindowDraw {
    /** The present answered for the frame; [presented] says whether the surface showed it. */
    class Answered(val presented: Presented) : WindowDraw

    /** The surface or the device refused the draw: [refusal] is the engine's own words. */
    class Refused(val refusal: CraftException) : WindowDraw
}

/**
 * The GPU feed of an engine that has one: its [BridgeEngine.gpuPreview], attached with the composition's alpha carried
 * premultiplied. An engine with none draws frames, and the log says so. One whose attach is refused, because it has no
 * device to preview on, the surface will not take the alpha or the app holds no library for windows, also draws frames:
 * the host lets that surface go and makes a fresh one, so an app sees one texture id however the feed came out.
 *
 * An attach that does not answer within [answerMillis] is no refusal: a feed is kept for the handle's life, and a busy
 * engine would otherwise leave a handle on the frame feed for good. So `create` fails with a typed error, and the app
 * may ask again.
 *
 * A cleanup's detach takes the engine's lock in the cleanup's own frame and makes its call on [detaching], so that
 * with every worker busy the detach still comes before an attach made after the cleanup. A test passes a dispatcher it
 * holds, to see that.
 */
class ParentGpuFeeds(
    private val trace: PreviewTrace = LogTrace,
    private val answerMillis: Long = ENGINE_ANSWER_MILLIS,
    private val detaching: CoroutineDispatcher = Dispatchers.IO,
) : GpuFeeds {
    /**
     * Where a cleanup's detach begins: in the cleanup's own frame, which takes the engine's lock before anything else
     * can, and from there on [detaching], off the main thread that waits for it.
     */
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)

    override suspend fun attach(
        engine: BridgeEngine,
        surface: PreviewSurface,
    ): PreviewFeed? {
        val preview =
            engine.gpuPreview ?: run {
                trace.note(surface.textureId, "the engine under this preview has no GPU preview of its own, so this preview draws frames")
                return null
            }
        val feed = GpuFeed(preview, surface, trace, answerMillis, scope, detaching)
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

    private companion object {
        /**
         * How long a GPU feed waits for the engine: far beyond a healthy present (5 to 10 ms on a phone, 0.3 s at the
         * largest sizes) and beyond a heavy composition's frame, since a frame that is only slow must not read as lost.
         */
        const val ENGINE_ANSWER_MILLIS = 30_000L
    }
}
