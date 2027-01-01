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
 * **The feed is chosen when a preview is made, and never again.** It is the frame feed for an engine started without a
 * GPU and on a host with no [gpu] feeds. Otherwise the new texture is offered to the engine: if it attaches, the
 * preview has the GPU feed, and if it refuses, the frame feed draws on a fresh surface of the same texture. An engine
 * busy with a long job answers the offer with neither, and its refusal of a surface the platform took meanwhile decides
 * nothing: the preview is made all the same, and its first draw makes the offer again ([OfferedFeed]). One that fails
 * any other way lets the texture go and fails the `create`. Nothing here asks an engine to find a device.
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
     * Makes a preview of [engine], held under [handle] for as long as [running] says and started without a GPU when
     * [cpuOnly], asking a texture of [asked], for the Dart isolate [asking] names.
     */
    internal suspend fun create(
        asking: Long,
        handle: Long,
        engine: BridgeEngine,
        cpuOnly: Boolean,
        asked: PixelSize,
        running: () -> Boolean,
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
        val surface = main.run { surfaces.make() }
        val frames = { FrameFeed(id, engine, surface, now, trace) }
        val offered =
            gpu?.takeUnless { cpuOnly }?.let { gpu ->
                OfferedFeed({ gpu.attach(engine, surface) }) {
                    // A surface that was offered to the engine is not written another way.
                    surface.renew()
                    frames()
                }
            }
        val preview =
            Preview(
                id = id,
                engineHandle = handle,
                requests = requests,
                surface = surface,
                feed = offered ?: frames(),
                asked = asked,
                events = events,
                main = main,
                pacers = pacers,
                scope = scope,
                now = now,
                trace = trace,
            )
        main.run { surface.setCallback(preview) }
        try {
            offered?.let { preview.decide(it) }
        } catch (
            @Suppress("SwallowedException") busy: BusyException,
        ) {
            // Left to the first draw.
        } catch (
            @Suppress("TooGenericExceptionCaught") failure: Exception,
        ) {
            withContext(NonCancellable) { end(preview) }
            throw failure
        }
        previews[id] = preview
        // What ends the previews held did not find this one while it was being made: the end of its engine, a detach of
        // the host, which ends its engines, and a newer session, whose isolate took the place of the one that asked.
        val refusal = if (!running()) notStarted(handle) else unknownPreview(id).takeIf { session.get() != asking }
        if (refusal != null) {
            end(id)
            throw refusal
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
    internal suspend fun end(id: Long) = end(previews.remove(id) ?: throw unknownPreview(id))

    private suspend fun end(ending: Preview) {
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
