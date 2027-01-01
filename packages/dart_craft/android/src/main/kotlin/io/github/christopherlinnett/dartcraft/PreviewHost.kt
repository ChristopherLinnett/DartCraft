package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.BusyException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * The previews of one Flutter engine, which the plugin makes over that engine's texture registry and a test over
 * stand-ins of its own. Each preview has a texture of its own, made and let go on the main thread, where Flutter
 * insists a texture is, and drawn from workers.
 *
 * **The feed is chosen when a preview is made, and never again.** It is the frame feed for an engine started
 * without a GPU and on a host with no [gpu] feeds. Otherwise the new texture is offered to the engine: if it
 * attaches, the preview has the GPU feed, and if it refuses, that texture is let go and a fresh one made for the
 * frame feed before the preview is answered, so Dart sees one texture id. An engine busy with a long job answers the
 * offer with neither: the preview is made all the same, and its first draw makes the offer again ([UndecidedFeed]). One
 * that fails any other way lets the texture go and fails the `create`. Nothing here asks an engine to find a device.
 *
 * **A session** is one Dart isolate's previews. A preview asked under a session this host has not seen ends every
 * preview of the one before: a Dart that restarted holds none of them any more, and their textures, plays and
 * pacer threads would otherwise outlive it.
 *
 * Every draw runs on [drawing]: the IO dispatcher, or a test's own, which holds a draw back from beginning.
 */
@Suppress("LongParameterList")
class PreviewHost(
    private val surfaces: PreviewSurfaces? = null,
    private val events: PreviewEventSender = PreviewEventSender(),
    private val main: MainThread = MainLooper,
    private val pacers: Pacers = ChoreographerPacers,
    private val gpu: GpuFeeds? = null,
    private val now: () -> Long = { microsNow() },
    private val trace: PreviewTrace = LogTrace,
    drawing: CoroutineDispatcher = Dispatchers.IO,
) {
    /** Where every draw runs: off the main thread, and off the engine's own once its frame has answered. */
    private val scope = CoroutineScope(SupervisorJob() + drawing)
    private val previews = ConcurrentHashMap<Long, Preview>()

    /** The session the previews held belong to. Guarded by itself. */
    private val session = AtomicLong(NO_SESSION)

    /**
     * Makes a preview of [engine], held under [handle] and started without a GPU when [cpuOnly], asking a texture
     * of [asked], for the Dart isolate [asking] names.
     */
    internal suspend fun create(
        asking: Long,
        handle: Long,
        engine: BridgeEngine,
        cpuOnly: Boolean,
        asked: PixelSize,
    ): PreviewMessage {
        // A host with no texture registry, as a unit test's is, has nowhere to make a preview's texture.
        val surfaces =
            surfaces ?: run {
                val words = "this host has no texture registry to make a preview's texture in"
                throw FlutterError("unsupported", words, mapOf("detail" to words))
            }
        if (session.getAndSet(asking) != asking) endAll()
        val requests =
            engine as? PreviewRequests ?: run {
                val words = "the engine under handle $handle offers no preview: its plugin answers no preview requests"
                throw FlutterError("unsupported", words, mapOf("detail" to words))
            }
        val id = nextPreview.incrementAndGet()
        var surface = main.run { surfaces.make() }
        var feed: PreviewFeed? = null
        if (gpu != null && !cpuOnly) {
            val offered = surface
            feed =
                try {
                    gpu.attach(engine, offered)
                } catch (
                    @Suppress("SwallowedException") busy: BusyException,
                ) {
                    UndecidedFeed({ gpu.attach(engine, offered) }) {
                        offered.renew()
                        FrameFeed(id, engine, offered, now, trace)
                    }
                } catch (
                    @Suppress("TooGenericExceptionCaught") failure: Exception,
                ) {
                    withContext(NonCancellable) { main.run { offered.release() } }
                    throw failure
                }
            if (feed == null) {
                // The engine refused: a surface that was offered to it is not written another way.
                surface = main.run {
                    offered.release()
                    surfaces.make()
                }
            }
        }
        val preview =
            Preview(
                id = id,
                engineHandle = handle,
                requests = requests,
                surface = surface,
                feed = feed ?: FrameFeed(id, engine, surface, now, trace),
                asked = asked,
                events = events,
                main = main,
                pacers = pacers,
                scope = scope,
                now = now,
                trace = trace,
            )
        previews[id] = preview
        main.run { surface.setCallback(preview) }
        // The session moved on while this preview was being made: it belongs to an isolate that is gone.
        if (session.get() != asking) {
            end(id)
            throw unknownPreview(id)
        }
        return preview.message
    }

    /** The preview held under [id], or the refusal that names it. */
    internal fun preview(id: Long): Preview = previews[id] ?: throw unknownPreview(id)

    /**
     * The one place a preview call's answer, or its refusal, passes through, held to one rule: it waits for every
     * report the preview posted for the call's own request until the call was completed, and for nothing else. A
     * show's request is its frame; a play's start is the play's frames up to its first one drawn, and all the preview had
     * told as the play was taken, so the status the play before it ended with is heard before it; a stop has the frames
     * of the play whose frame it waited for, up to that one, or of the play it ended; a play's end has all the preview
     * had told by then, or by the ask where the play is not the newest, so the status it ended with is heard before it.
     * What the platform tells by itself, statistics a timer sends, and every other call's reports serve no request of
     * this one, and so a call that posted nothing (a refusal that told nothing, or a stop that matched no play and
     * waited for no frame) answers at once. The preview is resolved before anything waits, so a call naming one that
     * is not there is refused at once too. Dart hears each report the call waited for before its answer, never after.
     */
    internal suspend fun <T> answered(
        id: Long,
        ask: suspend (Preview) -> Replied<T>,
    ): T {
        val told = ask(preview(id))
        events.awaitSent(told.ticket)
        return told.outcome.getOrThrow()
    }

    /** Ends the preview under [id] and lets its texture go. */
    internal suspend fun end(id: Long) {
        val ending = previews.remove(id) ?: throw unknownPreview(id)
        ending.close()
        main.run { ending.release() }
    }

    /** The engine under [handle] has ended: its previews can draw nothing more. */
    internal fun engineEnded(handle: Long) {
        previews.values.filter { it.engineHandle == handle }.forEach(Preview::engineEnded)
    }

    /** Ends every preview, as a new session does. */
    private suspend fun endAll() {
        val ending = taken()
        if (ending.isEmpty()) return
        ending.forEach(Preview::close)
        main.run { ending.forEach(Preview::release) }
        trace.note(0, "a new session ended ${ending.size} previews of the one before")
    }

    /** Ends every preview at once. Called on the main thread, when the Flutter engine detaches. */
    internal fun detach() {
        val ending = taken()
        ending.forEach(Preview::close)
        ending.forEach(Preview::release)
    }

    private fun taken(): List<Preview> = previews.keys.toList().mapNotNull { previews.remove(it) }

    private companion object {
        /** No Dart isolate names itself this: a session is a moment in microseconds. */
        const val NO_SESSION = Long.MIN_VALUE

        /** One count for the process, so an id is never two previews' even across Flutter engines. */
        val nextPreview = AtomicLong()
    }
}

/** Runs [work] on the main thread and answers what it answers, or fails as it fails. */
internal suspend fun <T> MainThread.run(work: () -> T): T =
    suspendCancellableCoroutine { caller ->
        post(0) {
            try {
                caller.resume(work())
            } catch (
                @Suppress("TooGenericExceptionCaught") failure: Throwable,
            ) {
                caller.resumeWithException(failure)
            }
        }
    }
