package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.BusyException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.GpuRefusal
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineGpuPreview
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameWritten
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.GpuFeeds
import io.github.christopherlinnett.dartcraft.GpuSlot
import io.github.christopherlinnett.dartcraft.MAX_FAILURE_TEXT_BYTES
import io.github.christopherlinnett.dartcraft.MAX_PREVIEW_PIXELS
import io.github.christopherlinnett.dartcraft.MAX_PREVIEW_SIDE
import io.github.christopherlinnett.dartcraft.ParentGpuFeeds
import io.github.christopherlinnett.dartcraft.PixelSize
import io.github.christopherlinnett.dartcraft.PreviewAnswerMessage
import io.github.christopherlinnett.dartcraft.PreviewEventSender
import io.github.christopherlinnett.dartcraft.PreviewFeed
import io.github.christopherlinnett.dartcraft.PreviewFeedMessage
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.PreviewMessage
import io.github.christopherlinnett.dartcraft.PreviewParams
import io.github.christopherlinnett.dartcraft.PreviewPlayMessage
import io.github.christopherlinnett.dartcraft.PreviewShownMessage
import io.github.christopherlinnett.dartcraft.PreviewSizeMessage
import io.github.christopherlinnett.dartcraft.PreviewStartMessage
import io.github.christopherlinnett.dartcraft.PreviewStateMessage
import io.github.christopherlinnett.dartcraft.PreviewRequests
import io.github.christopherlinnett.dartcraft.PreviewSurface
import io.github.christopherlinnett.dartcraft.PreviewSurfaces
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.dartcraft.utf8Length
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.future.asCompletableFuture
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * The preview's native side with the stand-in engine, a stand-in texture, a main thread of the test's own and
 * pacers it ticks by hand, called as Pigeon calls it. Each draw runs where it does on a device, on a worker.
 */
class PreviewTest : HostTesting() {
    private val main = StandInMain()
    private val surfaces = FakeSurfaces()
    private val pacers = ManualPacers()
    private val trace = RecordingTrace()
    private val clock = AtomicLong(START_MICROS)
    private val told = PreviewEvents()
    private val sender = PreviewEventSender(main).also { it.onListen(null, told.sink) }
    private lateinit var host: CraftBridgeHost
    private var engine = 0L

    private fun previews(gpu: GpuFeeds? = null) = PreviewHost(surfaces, sender, main, pacers, gpu, { clock.get() }, trace)

    @Before fun start() {
        host = host(previews = previews())
        engine = pigeon { host.startEngine(STAND_IN_NOUN, options) }
    }

    /** Puts this test's previews on draws it can hold back from beginning. */
    private fun heldDraws(): HeldDraws {
        val draws = HeldDraws()
        host = host(previews = PreviewHost(surfaces, sender, main, pacers, null, { clock.get() }, trace, draws))
        engine = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        return draws
    }

    private fun size(
        width: Int,
        height: Int,
    ) = PreviewSizeMessage(width.toLong(), height.toLong())

    private fun created(
        width: Int = 540,
        height: Int = 960,
        of: Long = engine,
        session: Long = SESSION,
        on: CraftBridgeHost = host,
    ): PreviewMessage = pigeon { on.createPreview(session, of, size(width, height)) }.also { newest = on to it.preview }

    /** The preview made last, and the host it is of. */
    private var newest: Pair<CraftBridgeHost, Long>? = null

    /**
     * The shown report of [of], or of the preview made last where none is named. A draw writes it a moment after it
     * writes the surface, under the lock it posts that frame's news under, so a frame seen here has had its news posted.
     */
    private fun shownReport(of: PreviewMessage? = null): PreviewShownMessage? =
        (of?.let { host to it.preview } ?: newest!!).let { (on, preview) -> pigeon { on.shownPreview(preview) }.shown }

    /** How many frames [of], or the preview made last where none is named, has taken as drawn, by its shown report. */
    private fun taken(of: PreviewMessage? = null): Long = shownReport(of)?.drawn ?: 0

    /** A stand-in source: what it draws is [width] by [height] pixels, and a frame holds the engine [cost] ms. */
    private fun source(
        width: Int = 1080,
        height: Int = 1920,
        cost: Int = 0,
        fail: String? = null,
        failAfter: Int? = null,
    ) = json(
        """{"width":$width,"height":$height,"cost":$cost${fail?.let { ""","fail":{"kind":"$it","detail":"the detail"}""" } ?: ""}${failAfter?.let { ""","failAfter":$it""" } ?: ""}}""",
    )

    private fun show(
        preview: PreviewMessage,
        seconds: Double,
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
        on: CraftBridgeHost = host,
    ): PreviewShownMessage? = pigeon { on.showPreview(preview.preview, token, source, seconds) }.shown

    /** The same call on a thread of its own, for a test that holds it somewhere. */
    private fun showing(
        preview: PreviewMessage,
        seconds: Double,
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
        on: CraftBridgeHost = host,
    ): CompletableFuture<PreviewShownMessage?> = CompletableFuture.supplyAsync { show(preview, seconds, token, source, on) }

    private fun playing(
        preview: PreviewMessage,
        how: PreviewPlayMessage = play(),
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
        on: CraftBridgeHost = host,
    ): CompletableFuture<PreviewStartMessage> = CompletableFuture.supplyAsync { pigeon { on.playPreview(preview.preview, token, source, how) } }

    /** Starts a play and waits until its pacer is there to tick. */
    private fun played(
        preview: PreviewMessage,
        how: PreviewPlayMessage = play(),
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
        on: CraftBridgeHost = host,
    ): CompletableFuture<PreviewStartMessage> {
        val before = pacers.started.size
        return playing(preview, how, token, source, on).also { eventually("the pacer starts") { pacers.started.size == before + 1 } }
    }

    private fun play(
        from: Double = 0.0,
        framesPerSecond: Double = 30.0,
        rate: Double = 1.0,
        until: Double? = null,
        loop: Boolean = false,
        reportShown: Boolean = true,
    ) = PreviewPlayMessage(from, framesPerSecond, rate, until, loop, reportShown)

    private val tokens = AtomicLong()
    private val surface get() = surfaces.made.last()

    private fun <T> CompletableFuture<T>.answer(): T = get(WAIT_SECONDS, TimeUnit.SECONDS)

    private fun eventually(
        what: String,
        holds: () -> Boolean,
    ) {
        val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(WAIT_SECONDS)
        while (!holds()) {
            check(System.nanoTime() < until) { "never: $what" }
            Thread.sleep(1)
        }
    }

    /** Everything told so far, once the stand-in main thread has sent what was posted to it. */
    private fun events() = main.settle().let { told.events.toList() }

    private fun states() = events().mapNotNull { it.status?.state }

    /** Ticks the play's pacer at [micros] and waits for the frame it chose, when it chose one, to be drawn. */
    private fun vsync(
        micros: Long,
        drawsFrame: Boolean = true,
    ): Boolean {
        val before = taken()
        val more = pacers.vsync(micros)
        if (drawsFrame) eventually("the frame chosen at $micros is drawn") { taken() > before }
        return more
    }

    /**
     * The stand-in main thread, held: it can send nothing until the gate opens, and every event posted meanwhile
     * waits behind it. [told]'s sink names each event in [heard] as Dart's side hears it; a test writes the word
     * of a call's answer there where it hears the answer, and the order across the two is what the call has to keep.
     */
    private fun holdMain(heard: MutableList<String>): Gate {
        val held = Gate()
        main.begin { held.pass() }
        held.awaitArrival()
        // Armed only once the main thread stands at the gate: a send queued before the gate has run by now and
        // is no part of what the held send is weighed against, while every send posted from here waits behind
        // the gate and is heard where the test weighs it.
        told.heard = heard
        return held
    }

    /** Makes [call] on a thread of its own, and writes `answer` into [heard] where the answer arrives. */
    private fun <T> answeredHeard(
        heard: MutableList<String>,
        call: () -> T,
    ): CompletableFuture<T> = CompletableFuture.supplyAsync { call().also { heard.add("answer") } }

    /** Weighs the answer still on its way while the main thread holds: over a whole settling it has not come. */
    private fun answerWaitsForMain(answering: CompletableFuture<*>) =
        assertFalse(
            "the answer reached Dart's side while the main thread held the events back",
            runCatching { answering.get(SETTLE_MILLIS, TimeUnit.MILLISECONDS) }.isSuccess,
        )

    /**
     * Lets the held main thread send what it held, waits for that, and weighs the order heard: every event came,
     * then the answer; the call's own answer comes back for the test to weigh further.
     */
    private fun <T> releaseAndWeigh(
        held: Gate,
        heard: MutableList<String>,
        answering: CompletableFuture<T>,
    ): T {
        held.open()
        val answer = answering.answer()
        main.settle()
        assertEquals(listOf("event", "answer"), heard.toList())
        return answer
    }

    // ---- making one

    @Test fun `a preview is made with a texture of its own on the main thread, and nothing is sized or drawn yet`() {
        val preview = created(540, 960)
        assertEquals(FakeSurfaces.FIRST_TEXTURE, preview.textureId)
        assertEquals(PreviewFeedMessage.FRAME, preview.feed)
        assertEquals(size(540, 960), preview.size)
        assertEquals(listOf(PREVIEW_MAIN), surfaces.madeOn)
        assertEquals(listOf("callback"), surface.calls)
        assertEquals(listOf(PREVIEW_MAIN), surface.mainCalls)
        assertTrue(events().isEmpty())
        assertNull(pigeon { host.shownPreview(preview.preview) }.shown)
    }

    @Test fun `an engine whose plugin answers no preview requests is refused by name`() {
        EngineRegistry.register("no-preview") { _, _, _ -> NoPreviewEngine() }
        val plain = pigeon { host.startEngine("no-preview", options) }
        val error = failure { host.createPreview(SESSION, plain, size(1, 1)) }
        val words = "the engine under handle $plain offers no preview: its plugin answers no preview requests"
        assertEquals("unsupported", error.code)
        assertEquals(words, error.message)
        assertEquals(mapOf("detail" to words), error.details)
        assertTrue(surfaces.made.isEmpty())
    }

    @Test fun `a host with no texture registry refuses a preview by name`() {
        val bare = host()
        val handle = pigeon { bare.startEngine(STAND_IN_NOUN, options) }
        val error = failure { bare.createPreview(SESSION, handle, size(1, 1)) }
        assertEquals("unsupported", error.code)
        assertEquals("this host has no texture registry to make a preview's texture in", error.message)
    }

    @Test fun `an engine that is not running, and a preview that is not held, are refused by name`() {
        assertEquals("no engine is running under handle 999999", failure { host.createPreview(SESSION, 999_999, size(1, 1)) }.message)
        val calls =
            listOf<suspend () -> Unit>(
                { host.showPreview(GONE, 1, source(), 0.0) },
                { host.playPreview(GONE, 1, source(), play()) },
                { host.awaitPlayEnd(GONE, 1) },
                { host.stopPlay(GONE, 1) },
                { host.stopPreview(GONE, 1) },
                { host.shownPreview(GONE) },
                { host.sizePreview(GONE, size(1, 1)) },
                { host.endPreview(GONE) },
            )
        for (call in calls) {
            val error = failure(call)
            assertEquals("unknown-preview", error.code)
            assertEquals("no preview is held under id $GONE", error.message)
        }
    }

    // ---- one frame

    @Test fun `a request is drawn at the size in use and answered with what was put into the texture`() {
        val preview = created(540, 960)
        clock.set(START_MICROS + 5_000)
        val shown = show(preview, 1.5, token = 7)
        assertEquals(PreviewShownMessage(7, 1.5, START_MICROS + 5_000, 1), shown)
        // The texture is sized before the frame is written, and written once.
        assertEquals(listOf("callback", "size", "load", "post"), surface.calls)
        assertEquals(listOf(PixelSize(540, 960)), surface.sizes)
        assertEquals(listOf(Posted(PixelSize(540, 960), PixelSize(540, 960), 1.5)), surface.posts)
        val events = events()
        assertEquals(listOf(PreviewStateMessage.READY), events.mapNotNull { it.status?.state })
        assertEquals(PreviewFeedMessage.FRAME, events.mapNotNull { it.status }.single().feed)
        assertEquals(listOf(shown), events.mapNotNull { it.shown })
        assertEquals(1L, events.mapNotNull { it.stats }.single().drawn)
        assertTrue(events.all { it.preview == preview.preview })
        // The frame shown is held, so no request is let go of.
        assertEquals(PreviewAnswerMessage(shown, emptyList()), pigeon { host.shownPreview(preview.preview) })
    }

    @Test fun `the size in use is the asked size, scaled down to where the fitted content is at its own pixels`() {
        // asked, the content, the size in use, the frame the stand-in fits inside what was asked
        val cases =
            listOf(
                listOf(540 to 960, 1080 to 1920, 540 to 960, 540 to 960),
                listOf(1080 to 1920, 1080 to 1920, 1080 to 1920, 1080 to 1920),
                listOf(2160 to 3840, 1080 to 1920, 1080 to 1920, 1080 to 1920),
                listOf(2000 to 2000, 1080 to 1920, 1920 to 1920, 1080 to 1920),
                listOf(400 to 400, 1080 to 1920, 400 to 400, 225 to 400),
                listOf(3840 to 2160, 1080 to 1920, 3413 to 1920, 1080 to 1920),
                listOf(4000 to 1000, 1920 to 1080, 4000 to 1000, 1778 to 1000),
                listOf(8000 to 9000, 1920 to 1080, 1920 to 2160, 1920 to 1080),
                listOf(1 to 1, 1080 to 1920, 1 to 1, 1 to 1),
                listOf(30_000 to 17_895, 1080 to 1920, 3219 to 1920, 1080 to 1920),
            )
        for ((asked, content, inUse, frame) in cases) {
            val preview = created(asked.first, asked.second)
            // Before a frame says how large the content is, the size in use is the size asked.
            assertEquals(size(asked.first, asked.second), preview.size)
            show(preview, 0.0, source = source(content.first, content.second))
            val expected = PixelSize(inUse.first, inUse.second)
            assertEquals("$asked for $content", listOf(expected), surface.sizes)
            // A frame of a pixel has no rows to say its time in, so the time is left out of what is compared.
            assertEquals("$asked for $content", expected to PixelSize(frame.first, frame.second), surface.posts.single().let { it.size to it.frame })
            val sizes = events().filter { it.preview == preview.preview }.mapNotNull { it.size }
            assertEquals("$asked for $content", if (inUse == asked) emptyList() else listOf(size(inUse.first, inUse.second)), sizes)
        }
    }

    /** What a preview refused for its size says: the size asked, and both limits, by their numbers. */
    private fun tooLarge(
        width: Int,
        height: Int,
    ) = "a preview of $width x $height pixels is refused: no side may be over 30000 pixels and no preview over 536870912 pixels in all"

    @Test fun `a size over the limit in a side or in all is refused by name before a surface is asked for`() {
        for ((width, height) in
            listOf(
                30_001 to 1,
                1 to 30_001,
                Int.MAX_VALUE to 1,
                (1 shl 30) to 1,
                16_777_216 to 256,
                30_000 to 17_896,
                23_171 to 23_171,
                30_000 to 30_000,
            )) {
            val refused = failure { host.createPreview(SESSION, engine, size(width, height)) }
            assertEquals("$width x $height", "invalidParams", refused.code)
            assertEquals(tooLarge(width, height), refused.message)
            assertEquals(mapOf("detail" to tooLarge(width, height)), refused.details)
            // No texture was made for it, so nothing was sized or written.
            assertTrue("$width x $height", surfaces.made.isEmpty())
        }
        // A preview that has its surface is refused a new size the same way, and keeps the size it had.
        val preview = created(540, 960)
        show(preview, 1.0)
        val before = surface.calls.toList()
        for ((width, height) in listOf(30_001 to 1, 30_000 to 17_896, Int.MAX_VALUE to Int.MAX_VALUE)) {
            val refused = failure { host.sizePreview(preview.preview, size(width, height)) }
            assertEquals("invalidParams", refused.code)
            assertEquals(tooLarge(width, height), refused.message)
        }
        assertEquals(before, surface.calls.toList())
        show(preview, 2.0)
        assertEquals(listOf(PixelSize(540, 960)), surface.sizes)
    }

    @Test fun `the largest frames the engine renders are taken and not refused`() {
        for ((asked, inUse) in
            listOf(
                (30_000 to 17_895) to (3219 to 1920),
                (23_170 to 23_170) to (1920 to 1920),
                (30_000 to 1) to (30_000 to 1),
                (1 to 30_000) to (1 to 30_000),
            )) {
            val preview = created(asked.first, asked.second)
            assertEquals(size(asked.first, asked.second), preview.size)
            show(preview, 1.0)
            assertEquals("$asked", PixelSize(inUse.first, inUse.second), surfaces.made.last().sizes.single())
            // Taken again at a new size, the largest in a side and in all.
            assertEquals(size(3219, 1920), pigeon { host.sizePreview(preview.preview, size(30_000, 17_895)) })
        }
    }

    @Test fun `the limit is the one Dart states`() {
        assertEquals(30_000, MAX_PREVIEW_SIDE)
        assertEquals(1 shl 29, MAX_PREVIEW_PIXELS)
    }

    @Test fun `a content that changes size moves the size in use behind the same texture`() {
        val preview = created(2160, 3840)
        show(preview, 1.0)
        show(preview, 2.0, source = source(720, 1280))
        assertEquals(listOf(PixelSize(1080, 1920), PixelSize(720, 1280)), surface.sizes)
        assertEquals(Posted(PixelSize(720, 1280), PixelSize(720, 1280), 2.0), surface.posts.last())
        assertEquals(listOf(size(1080, 1920), size(720, 1280)), events().mapNotNull { it.size })
        assertEquals(1, surfaces.made.size)
        // Buffers are made once for each frame size, and said once.
        assertEquals(2, trace.notes.count { it.startsWith("buffers made for a frame of") })
    }

    @Test fun `a request the engine refuses fails as the engine's own kind and leaves the status as it was`() {
        val preview = created()
        val error = failure { host.showPreview(preview.preview, 1, source(fail = "notFound"), 0.0) }
        assertEquals("notFound", error.code)
        assertEquals(mapOf("detail" to "the detail"), error.details)
        assertTrue(states().isEmpty())
        show(preview, 1.0)
        failure { host.showPreview(preview.preview, 9, source(fail = "gpu"), 0.0) }
        assertEquals(listOf(PreviewStateMessage.READY), states())
        assertEquals(1, surface.posts.size)
    }

    @Test fun `a plugin that answers no content size, and an engine that answers the wrong bytes, fail in words`() {
        val answers =
            listOf(
                ScriptedEngine(params = { PreviewParams("{}", 0, 9) }) to "the plugin answered a preview's content as 0 x 9 pixels",
                ScriptedEngine(picture = { FrameBytes(2u, 2u, PixelFormat.BGRA8_PREMULTIPLIED, ByteArray(15)) }) to
                    "the engine answered a preview frame that is not 2 x 2 pixels of premultiplied BGRA: 15 bytes of BGRA8_PREMULTIPLIED",
                ScriptedEngine(picture = { FrameBytes(2u, 2u, PixelFormat.RGBA8_STRAIGHT, ByteArray(16)) }) to
                    "the engine answered a preview frame that is not 2 x 2 pixels of premultiplied BGRA: 16 bytes of RGBA8_STRAIGHT",
                // Sizes whose product wraps a 64-bit number to the bytes' own count are no frame of those bytes.
                ScriptedEngine(picture = { FrameBytes(1u shl 31, 1u shl 31, PixelFormat.BGRA8_PREMULTIPLIED, ByteArray(0)) }) to
                    "the engine answered a preview frame that is not 2147483648 x 2147483648 pixels of premultiplied BGRA: " +
                    "0 bytes of BGRA8_PREMULTIPLIED",
                ScriptedEngine(picture = { FrameBytes(UInt.MAX_VALUE, UInt.MAX_VALUE, PixelFormat.BGRA8_PREMULTIPLIED, ByteArray(0)) }) to
                    "the engine answered a preview frame that is not 4294967295 x 4294967295 pixels of premultiplied BGRA: " +
                    "0 bytes of BGRA8_PREMULTIPLIED",
            )
        for ((scripted, words) in answers) {
            val noun = "scripted-${nouns.incrementAndGet()}"
            EngineRegistry.register(noun) { _, _, _ -> scripted }
            val preview = created(of = pigeon { host.startEngine(noun, options) })
            val error = failure { host.showPreview(preview.preview, 1, source(), 0.0) }
            assertEquals("internal", error.code)
            assertEquals(words, error.message)
            assertTrue(surface.posts.isEmpty())
        }
    }

    // ---- latest wins

    @Test fun `a newer request replaces the one waiting, and never the one being drawn`() {
        val preview = created()
        val rendering = Gate().also { surface.loadGate = it }
        val first = showing(preview, 1.0)
        rendering.awaitArrival()
        // Whichever of the two reaches the preview first, the one asked last is the one that waits.
        val second = showing(preview, 2.0)
        val third = showing(preview, 3.0)
        assertNull(second.answer())
        rendering.open()
        assertEquals(1.0, first.answer()!!.seconds, 0.0)
        assertEquals(3.0, third.answer()!!.seconds, 0.0)
        assertEquals(listOf(1.0, 3.0), surface.posts.map { it.seconds })
        // The request that was replaced was never built, let alone rendered.
        assertEquals(2, made.previewsAsked.get())
        main.advance(STATS_MILLIS)
        assertEquals(1L, events().mapNotNull { it.stats }.last().replaced)
        assertEquals(2L, events().mapNotNull { it.stats }.last().drawn)
    }

    @Test fun `a request that reaches the native side after a newer one is not drawn over it`() {
        val preview = created()
        assertEquals(2.0, show(preview, 2.0, token = 9)!!.seconds, 0.0)
        // The late request answers with no frame, and is let go of in that answer: nothing of the preview holds it.
        assertEquals(PreviewAnswerMessage(null, listOf(3L)), pigeon { host.showPreview(preview.preview, 3, source(), 1.0) })
        assertEquals(listOf(2.0), surface.posts.map { it.seconds })
        assertEquals(3.0, show(preview, 3.0, token = 10)!!.seconds, 0.0)
    }

    // ---- the generation

    @Test fun `a cleanup does not wait for a render, the frame it overtook is not written, and it is drawn on the return`() {
        val preview = created()
        val rendering = Gate().also { surface.loadGate = it }
        val asked = showing(preview, 1.0)
        rendering.awaitArrival()
        // Returns while the render is still held: a cleanup waits for a write, never for a render.
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertEquals(listOf(PreviewStateMessage.LOST), states())
        surface.loadGate = null
        rendering.open()
        eventually("the frame is given up") { trace.notes.any { it.startsWith("a frame was not written") } }
        assertTrue(surface.posts.isEmpty())
        assertFalse(asked.isDone)
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(1.0, asked.answer()!!.seconds, 0.0)
        assertEquals(listOf(1.0), surface.posts.map { it.seconds })
        assertEquals(listOf(PreviewStateMessage.LOST, PreviewStateMessage.READY), states())
        assertTrue(trace.notes.contains("the surface is back: 0 writes began while it was gone"))
        assertTrue(trace.notes.any { it.startsWith("cleanup waited") && !it.endsWith("gave up") })
        assertTrue(trace.notes.any { it.startsWith("the first write after the surface came back took") })
        // No write held the surface: only a write the cleanup meets is noted as one.
        assertTrue(trace.notes.none { it.startsWith("a write or a new size held the surface") })
    }

    @Test fun `a cleanup that meets a write waits for that write, and none begins after it`() {
        val preview = created()
        show(preview, 1.0)
        val writing = Gate().also { surface.postGate = it }
        val asked = showing(preview, 2.0)
        writing.awaitArrival()
        val cleanup = main.begin { surface.watching!!.onSurfaceCleanup() }
        // Well inside the limit a cleanup gives a write.
        Thread.sleep(BRIEFLY_MILLIS)
        assertFalse("the cleanup returned while a write was under way", cleanup.isDone)
        surface.postGate = null
        writing.open()
        cleanup.get(WAIT_SECONDS, TimeUnit.SECONDS)
        assertTrue(trace.notes.any { it.startsWith("a write or a new size held the surface as it was taken or let go") && !it.endsWith("given up") })
        // The write that was under way landed on a surface the platform had already taken, and its buffer goes with
        // that surface: the answer that would report it waits for the surface, as every ask not written waits.
        assertFalse("the frame that landed as the surface went answered from the surface that was going", asked.isDone)
        val waiting = showing(preview, 3.0)
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(listOf(1.0, 2.0), surface.posts.map { it.seconds })
        assertFalse(waiting.isDone)
        // A frame that landed as the surface went does not make the preview ready again.
        assertEquals(PreviewStateMessage.LOST, states().last())
        // The newer request took the going frame's place, so it is answered as one never written is.
        assertNull(asked.answer())
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(3.0, waiting.answer()!!.seconds, 0.0)
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `a cleanup gives a write up after its limit, and may come again and again`() {
        val preview = created()
        show(preview, 1.0)
        val writing = Gate().also { surface.postGate = it }
        val asked = showing(preview, 2.0)
        writing.awaitArrival()
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertTrue(trace.notes.any { it.startsWith("cleanup waited") && it.endsWith("gave up") })
        surface.postGate = null
        writing.open()
        // The write landed through the give-up on a surface the platform holds gone: it answers nobody, and waits
        // for the surface's return to draw it and answer it for real.
        Thread.sleep(SETTLE_MILLIS)
        assertFalse("a frame that landed on a surface given up was answered", asked.isDone)
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(2.0, asked.answer()!!.seconds, 0.0)
        main.call { surface.watching!!.onSurfaceCleanup() }
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertEquals(
            listOf(PreviewStateMessage.READY, PreviewStateMessage.LOST, PreviewStateMessage.READY, PreviewStateMessage.LOST),
            states(),
        )
    }

    @Test fun `a frame that lands as the surface is given up waits, and the return that draws it again answers it`() {
        val preview = created()
        val writing = Gate().also { surface.postGate = it }
        val asked = showing(preview, 1.0)
        writing.awaitArrival()
        // The platform takes the surface through the write: the write's guard passed before the take moved the
        // generation, and the take gives the write up at its own limit. The buffer it put into the surface goes
        // with that surface, so the texture holds nothing, and nothing may answer or tell this frame.
        main.call { surface.watching!!.onSurfaceCleanup() }
        surface.postGate = null
        writing.open()
        eventually("the write that was given up lands on the surface") { surface.posts.size == 1 }
        assertFalse(
            "a frame lost with the surface it was written into was answered",
            runCatching { asked.get(SETTLE_MILLIS, TimeUnit.MILLISECONDS) }.isSuccess,
        )
        assertTrue(trace.notes.any { it.startsWith("a frame landed as the surface was taken") })
        assertEquals(listOf(PreviewStateMessage.LOST), states())
        assertTrue(events().none { it.shown != null })
        assertEquals(0L, taken())
        // The surface comes back and the request is drawn again for real: that frame is the answer's frame.
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(1.0, asked.answer()!!.seconds, 0.0)
        assertEquals(listOf(1.0, 1.0), surface.posts.map { it.seconds })
        assertEquals(1L, taken())
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `a frame that lands as the surface is given up is refused when its engine has ended`() {
        val preview = created()
        val writing = Gate().also { surface.postGate = it }
        val asked = showing(preview, 1.0)
        writing.awaitArrival()
        // The platform takes the surface through the write: the write's guard passed before the take moved the
        // generation, and the take gives the write up at its own limit.
        main.call { surface.watching!!.onSurfaceCleanup() }
        // The engine ends while the given-up write is still under way. The end answers the requests that wait
        // for a draw: this one does not wait yet, and nothing answers it at the end itself.
        pigeon { host.shutDown(engine) }
        assertFalse(asked.isDone)
        // The write lands on the surface the platform has given up. Nothing can draw this frame again, so the
        // ask is refused as the end refuses the requests it finds waiting, and not left waiting for nothing.
        surface.postGate = null
        writing.open()
        eventually("the write that was given up lands on the surface") { surface.posts.size == 1 }
        val refused = runCatching { asked.answer() }.exceptionOrNull()!!.cause as FlutterError
        assertEquals("not-started", refused.code)
        assertEquals("no engine is running under handle $engine", refused.message)
        // The frame that went with the surface is told to nobody, and the preview counts it as nothing.
        assertTrue(trace.notes.any { it.startsWith("a frame landed as the surface was taken") })
        assertTrue(events().none { it.shown != null })
        assertEquals(0L, taken())
        // The surface coming back draws nothing again, and a newer show meets the end's own refusal at once.
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(listOf(1.0), surface.posts.map { it.seconds })
        assertEquals("not-started", failure { host.showPreview(preview.preview, tokens.incrementAndGet(), source(), 2.0) }.code)
        // A second end says nothing more: the ask left its waiting at the first.
        pigeon { host.shutDown(engine) }
        assertEquals(listOf(PreviewStateMessage.LOST, PreviewStateMessage.UNAVAILABLE), states())
    }

    @Test fun `a frame that never lands because the surface was taken is refused when its engine has ended`() {
        val preview = created()
        val rendering = Gate().also { surface.loadGate = it }
        val asked = showing(preview, 1.0)
        rendering.awaitArrival()
        // The platform takes the surface while the frame is rendered and not yet written: a write that has not
        // reached the surface holds nothing back. The engine ends while that frame is still on its way.
        main.call { surface.watching!!.onSurfaceCleanup() }
        pigeon { host.shutDown(engine) }
        assertFalse(asked.isDone)
        // The frame finds the generation moved and writes nothing. Nothing can draw it again, so the ask is
        // refused as the end refuses the requests it finds waiting, and not left waiting for nothing.
        surface.loadGate = null
        rendering.open()
        eventually("the frame is given up") { trace.notes.any { it.startsWith("a frame was not written") } }
        val refused = runCatching { asked.answer() }.exceptionOrNull()!!.cause as FlutterError
        assertEquals("not-started", refused.code)
        assertEquals("no engine is running under handle $engine", refused.message)
        assertTrue(surface.posts.isEmpty())
        assertEquals(0L, taken())
        // The surface coming back draws nothing again: its engine is gone.
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertTrue(surface.posts.isEmpty())
        assertEquals(listOf(PreviewStateMessage.LOST, PreviewStateMessage.UNAVAILABLE), states())
    }

    @Test fun `a draw that begins once the surface is gone again writes nothing, and the next return draws it and tells Dart`() {
        val draws = heldDraws()
        val preview = created()
        show(preview, 1.0)
        main.call { surface.watching!!.onSurfaceCleanup() }
        // The surface comes back, and is taken again before the picture it draws again has begun.
        draws.hold()
        main.call { surface.watching!!.onSurfaceAvailable() }
        main.call { surface.watching!!.onSurfaceCleanup() }
        draws.release()
        eventually("the draw that began while the surface was gone has ended") {
            surface.posts.size == 2 || trace.notes.any { it.startsWith("a frame was not written") }
        }
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(listOf(1.0), surface.posts.map { it.seconds })
        assertEquals(PreviewStateMessage.LOST, states().last())
        clock.set(T1)
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the picture is drawn again") { surface.posts.size == 2 }
        assertEquals(listOf(1.0, 1.0), surface.posts.map { it.seconds })
        eventually("the return is told") { events().mapNotNull { it.shown }.last().presentedMicros == T1 }
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `a draw that begins as the surface is taken leaves the next return to draw the picture and tell Dart`() {
        val draws = heldDraws()
        val preview = created()
        show(preview, 1.0)
        main.call { surface.watching!!.onSurfaceCleanup() }
        draws.hold()
        main.call { surface.watching!!.onSurfaceAvailable() }
        // Either may come first, and a draw that does writes what it may: what both orders owe is the return's picture.
        val begun = CountDownLatch(1)
        val taking =
            main.begin {
                begun.countDown()
                surface.watching!!.onSurfaceCleanup()
            }
        begun.await()
        draws.release()
        taking.get()
        eventually("the draw has ended") {
            surface.posts.size == 2 || trace.notes.any { it.startsWith("a frame was not written") }
        }
        val before = surface.posts.size
        clock.set(T1)
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the picture is drawn again") { surface.posts.size == before + 1 }
        eventually("the return is told") { events().mapNotNull { it.shown }.last().presentedMicros == T1 }
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `a draw still building its frame when the surface is taken writes nothing, and the return draws it`() {
        val building = Gate()
        val frames = AtomicInteger()
        val noun = "scripted-${nouns.incrementAndGet()}"
        EngineRegistry.register(noun) { _, _, _ ->
            ScriptedEngine(
                params = { PreviewParams("{}", 2, 2).also { building.pass() } },
                picture = { ScriptedEngine().frame("{}", PixelFormat.BGRA8_PREMULTIPLIED).also { frames.incrementAndGet() } },
            )
        }
        val preview = created(of = pigeon { host.startEngine(noun, options) })
        val asked = showing(preview, 1.0)
        building.awaitArrival()
        main.call { surface.watching!!.onSurfaceCleanup() }
        building.open()
        eventually("the draw has found the surface gone") { trace.notes.any { it.startsWith("a frame was not written") } }
        // The engine is asked to render nothing that could not be written, and the surface that is gone is not sized.
        assertEquals(0, frames.get())
        assertTrue(surface.posts.isEmpty() && surface.sizes.isEmpty())
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(1.0, asked.answer()!!.seconds, 0.0)
        assertEquals(1, surface.posts.size)
    }

    @Test fun `a cleanup that meets a draw sizing the surface leaves its frame unwritten, and the return draws it`() {
        val preview = created()
        val sizing = Gate().also { surface.sizeGate = it }
        val asked = showing(preview, 1.0)
        sizing.awaitArrival()
        main.call { surface.watching!!.onSurfaceCleanup() }
        surface.sizeGate = null
        sizing.open()
        eventually("the draw has ended") { surface.posts.isNotEmpty() || trace.notes.any { it.startsWith("a frame was not written") } }
        assertTrue(surface.posts.isEmpty())
        assertEquals(listOf(PreviewStateMessage.LOST), states())
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(1.0, asked.answer()!!.seconds, 0.0)
        assertEquals(listOf(1.0), surface.posts.map { it.seconds })
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `while the surface is gone the newest request waits, and the surface coming back draws it`() {
        val preview = created()
        show(preview, 1.0)
        main.call { surface.watching!!.onSurfaceCleanup() }
        val older = showing(preview, 2.0)
        val newer = showing(preview, 4.0)
        assertNull(older.answer())
        Thread.sleep(SETTLE_MILLIS)
        assertFalse(newer.isDone)
        assertEquals(listOf(1.0), surface.posts.map { it.seconds })
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(4.0, newer.answer()!!.seconds, 0.0)
        assertEquals(listOf(1.0, 4.0), surface.posts.map { it.seconds })
    }

    @Test fun `a surface that comes back with nothing asked is drawn again as it was, and one never drawn is as it was made`() {
        val drawn = created()
        show(drawn, 1.5)
        val drawnSurface = surface
        val fresh = created()
        val freshSurface = surface
        main.call { drawnSurface.watching!!.onSurfaceCleanup() }
        main.call { freshSurface.watching!!.onSurfaceCleanup() }
        main.call { drawnSurface.watching!!.onSurfaceAvailable() }
        main.call { freshSurface.watching!!.onSurfaceAvailable() }
        eventually("the picture is drawn again") { drawnSurface.posts.size == 2 }
        assertEquals(listOf(1.5, 1.5), drawnSurface.posts.map { it.seconds })
        assertTrue(freshSurface.posts.isEmpty())
        eventually("both are told") { states().size == 5 }
        assertEquals(
            listOf(PreviewStateMessage.READY, PreviewStateMessage.LOST, PreviewStateMessage.READY),
            events().filter { it.preview == drawn.preview }.mapNotNull { it.status?.state },
        )
        assertEquals(
            listOf(PreviewStateMessage.LOST, PreviewStateMessage.STARTING),
            events().filter { it.preview == fresh.preview }.mapNotNull { it.status?.state },
        )
        // The picture drawn again is reported again, as the same request put at a later moment.
        assertEquals(listOf(1L, 2L), events().filter { it.preview == drawn.preview }.mapNotNull { it.shown?.drawn })
    }

    @Test fun `a new size overtakes a render, which is not written at the old size and is drawn again at the new`() {
        val preview = created(540, 960)
        show(preview, 1.0)
        val rendering = Gate().also { surface.loadGate = it }
        val asked = showing(preview, 2.0)
        rendering.awaitArrival()
        assertEquals(size(270, 480), pigeon { host.sizePreview(preview.preview, size(270, 480)) })
        surface.loadGate = null
        rendering.open()
        assertEquals(2.0, asked.answer()!!.seconds, 0.0)
        assertEquals(
            listOf(Posted(PixelSize(540, 960), PixelSize(540, 960), 1.0), Posted(PixelSize(270, 480), PixelSize(270, 480), 2.0)),
            surface.posts.toList(),
        )
        assertEquals(listOf(PixelSize(540, 960), PixelSize(270, 480)), surface.sizes)
        assertTrue(trace.notes.any { it.startsWith("a frame was not written") })
    }

    @Test fun `a new size at rest draws the last request again at it, and the same size again draws nothing`() {
        val preview = created(540, 960)
        show(preview, 1.0)
        assertEquals(size(270, 480), pigeon { host.sizePreview(preview.preview, size(270, 480)) })
        eventually("the picture is drawn again") { surface.posts.size == 2 }
        assertEquals(Posted(PixelSize(270, 480), PixelSize(270, 480), 1.0), surface.posts.last())
        pigeon { host.sizePreview(preview.preview, size(270, 480)) }
        // A size asked above the content changes what is asked and not what is in use: nothing is drawn for it.
        assertEquals(size(1080, 1920), pigeon { host.sizePreview(preview.preview, size(1080, 1920)) })
        eventually("the picture is drawn at the content's own size") { surface.posts.size == 3 }
        assertEquals(size(1080, 1920), pigeon { host.sizePreview(preview.preview, size(2160, 3840)) })
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(3, surface.posts.size)
        assertEquals(listOf(PixelSize(540, 960), PixelSize(270, 480), PixelSize(1080, 1920)), surface.sizes)
    }

    @Test fun `a size asked before anything is drawn sizes nothing until the first frame says how large the content is`() {
        val preview = created(540, 960)
        assertEquals(size(4000, 4000), pigeon { host.sizePreview(preview.preview, size(4000, 4000)) })
        assertTrue(surface.sizes.isEmpty())
        show(preview, 1.0)
        assertEquals(listOf(PixelSize(1920, 1920)), surface.sizes)
    }

    @Test fun `ending a preview overtakes a render, lets the texture go on the main thread and answers the request null`() {
        val preview = created()
        val rendering = Gate().also { surface.loadGate = it }
        val asked = showing(preview, 1.0)
        rendering.awaitArrival()
        pigeon { host.endPreview(preview.preview) }
        assertTrue(surface.released)
        assertNull(surface.watching)
        assertEquals(listOf(PREVIEW_MAIN, PREVIEW_MAIN, PREVIEW_MAIN), surface.mainCalls)
        surface.loadGate = null
        rendering.open()
        assertNull(asked.answer())
        assertTrue(surface.posts.isEmpty())
        assertTrue(events().isEmpty())
        assertEquals("unknown-preview", failure { host.showPreview(preview.preview, 5, source(), 0.0) }.code)
    }

    @Test fun `ending a preview answers the request that waits null at once, and the one being drawn when it is done`() {
        val preview = created()
        val rendering = Gate().also { surface.loadGate = it }
        val drawn = showing(preview, 1.0)
        rendering.awaitArrival()
        val replaced = showing(preview, 2.0)
        val waiting = showing(preview, 3.0)
        assertNull(replaced.answer())
        pigeon { host.endPreview(preview.preview) }
        assertNull(waiting.answer())
        assertFalse(drawn.isDone)
        surface.loadGate = null
        rendering.open()
        assertNull(drawn.answer())
    }

    // ---- a surface lost without notice

    @Test fun `a write that fails is tried once more on a fresh surface, and a second failure loses the preview until a frame draws`() {
        val preview = created()
        val gone = IllegalStateException("Surface has already been released.")
        surface.postFailures.add(gone)
        assertEquals(1.0, show(preview, 1.0)!!.seconds, 0.0)
        assertTrue(trace.notes.contains("a write failed and is tried once more on a fresh surface: $gone"))
        surface.postFailures.addAll(listOf(gone, gone))
        val error = failure { host.showPreview(preview.preview, tokens.incrementAndGet(), source(), 2.0) }
        val words = "the native side failed: io.github.christopherlinnett.dartcraft.SurfaceLost: the preview's surface could not be written: $gone"
        assertEquals("internal", error.code)
        assertEquals(words, error.message)
        val lost = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.LOST, lost.state)
        assertEquals("internal", lost.failure!!.kind)
        assertEquals(words, lost.failure!!.message)
        assertEquals(words, lost.failure!!.detail)
        assertEquals(3.0, show(preview, 3.0)!!.seconds, 0.0)
        val ready = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.READY, ready.state)
        assertNull(ready.failure)
    }

    // ---- a play

    @Test fun `a play counts frames from the vsync it started at, and answers that vsync once its first frame is in the texture`() {
        val preview = created()
        val started = played(preview, play(from = 1.0))
        assertFalse(started.isDone)
        assertTrue(vsync(T0))
        assertEquals(T0, started.answer().startMicros)
        // Half a frame later nothing new is chosen, since frames are counted towards zero; a frame later the next
        // one is.
        assertTrue(vsync(T0 + 16_667, drawsFrame = false))
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(1, made.previewsAsked.get())
        assertTrue(vsync(T0 + 33_334))
        assertTrue(vsync(T0 + 1_000_000))
        assertEquals(listOf(1.0, 1.033, 2.0), surface.posts.map { it.seconds })
        assertEquals(3, made.previewsAsked.get())
        val shown = events().mapNotNull { it.shown }
        assertEquals(listOf(1.0, 31.0 / 30, 2.0), shown.map { it.seconds })
        assertTrue(shown.all { it.token == tokens.get() })
    }

    @Test fun `a play chooses its frames as the playback clock does, at any rate, to an end it holds or wraps at`() {
        // how it plays, then the moment after the start in microseconds and the frame's time, pair by pair
        val plays =
            listOf(
                play(from = 0.49) to listOf(0L to 15.0 / 30, 100_000L to 18.0 / 30),
                play(rate = 0.5) to listOf(0L to 0.0, 66_667L to 1.0 / 30, 1_000_000L to 0.5),
                play(rate = 2.0) to listOf(0L to 0.0, 1_000_000L to 2.0),
                play(from = 2.0, rate = -1.0) to listOf(0L to 2.0, 33_334L to 59.0 / 30, 1_000_000L to 1.0, 9_000_000L to 0.0),
                play(until = 1.0) to listOf(0L to 0.0, 966_667L to 29.0 / 30, 1_000_000L to 1.0),
                play(from = 1.0, until = 2.0, loop = true) to listOf(0L to 1.0, 966_667L to 59.0 / 30, 1_000_000L to 1.0, 2_500_000L to 1.5),
                play(from = 2.0, rate = -1.0, until = 1.0, loop = true) to listOf(0L to 2.0, 966_667L to 31.0 / 30, 1_000_000L to 2.0),
                play(from = 2.0, until = 1.0) to listOf(0L to 2.0, 1_000_000L to 3.0),
            )
        for ((how, moments) in plays) {
            val preview = created()
            val started = played(preview, how)
            for ((after, _) in moments) vsync(T0 + after)
            started.answer()
            // A frame says its time to the millisecond.
            assertEquals("$how", moments.map { Math.round(it.second * MILLIS_IN_A_SECOND) / MILLIS_IN_A_SECOND }, surface.posts.map { it.seconds })
            pigeon { host.endPreview(preview.preview) }
        }
    }

    @Test fun `a play asks for each frame at that frame's own time to the last bit, at every rate a composition has`() {
        val engine = ScriptedEngine()
        EngineRegistry.register("timed") { _, _, _ -> engine }
        val timed = pigeon { host.startEngine("timed", options) }
        for (fps in listOf(24_000.0 / 1001, 24.0, 30_000.0 / 1001, 30.0, 60.0)) {
            // One microsecond into the n-th frame of a play at a speed, which no rounding of a clock moves out of it.
            fun into(
                frame: Long,
                speed: Double,
            ) = (frame * MICROS_IN_A_SECOND / (fps * speed)).toLong() + 1
            // How it plays, then the frames of the play that are ticked and the frame of the composition each chooses.
            val hour = (3600 * fps).toLong()
            val plays =
                listOf(
                    Triple(play(framesPerSecond = fps), listOf(0L, 1, 2, 3, 7, 100, 1001, hour)) { n: Long -> n },
                    Triple(play(from = 7 / fps, framesPerSecond = fps), listOf(0L, 1, 1001, hour)) { n: Long -> 7 + n },
                    Triple(play(framesPerSecond = fps, rate = 2.0), listOf(0L, 1, 1001, hour)) { n: Long -> n },
                    Triple(play(framesPerSecond = fps, rate = 0.5), listOf(0L, 1, 1001, hour)) { n: Long -> n },
                    Triple(play(from = 7 / fps, framesPerSecond = fps, until = 107 / fps), listOf(0L, 99, 100)) { n: Long -> 7 + n },
                    Triple(play(from = 7 / fps, framesPerSecond = fps, until = 107 / fps, loop = true), listOf(0L, 99, 100, 250)) { n: Long ->
                        7 + n % 100
                    },
                )
            for ((how, ticked, chosen) in plays) {
                val preview = created(of = timed)
                played(preview, how)
                val before = engine.seconds.size
                for (n in ticked) vsync(T0 + if (n == 0L) 0 else into(n, how.rate))
                assertEquals("$how", ticked.map { chosen(it) / fps }, engine.seconds.drop(before))
                pigeon { host.endPreview(preview.preview) }
            }
        }
    }

    @Test fun `a play at the furthest numbers Dart lets through is paced as any other`() {
        val engine = ScriptedEngine()
        EngineRegistry.register("furthest") { _, _, _ -> engine }
        val furthest = pigeon { host.startEngine("furthest", options) }
        // How it plays, then what it asks for at the start and, at a million frames a second, an hour later.
        val plays =
            listOf(
                play(from = 1e12, framesPerSecond = 1.0, rate = 1e6) to listOf(1e12, 1e12 + 3.6e9),
                play(from = 1e12, framesPerSecond = 1.0, rate = -1e6, until = -1e12) to listOf(1e12, 1e12 - 3.6e9),
                play(from = 1e12 - 1e9, framesPerSecond = 1.0, rate = 1e6, until = 1e12, loop = true) to listOf(1e12 - 1e9, 1e12 - 4e8),
                play(from = -1e12, framesPerSecond = 1.0, rate = 1e6, until = 1e12) to listOf(0.0),
            )
        for ((how, seconds) in plays) {
            val preview = created(of = furthest)
            played(preview, how)
            val before = engine.seconds.size
            for (hour in seconds.indices) vsync(T0 + hour * 3_600_000_000L)
            assertEquals("$how", seconds, engine.seconds.drop(before))
            pigeon { host.endPreview(preview.preview) }
        }
    }

    @Test fun `a start or an end between two frames is the nearer, and a half the further from zero, to the last bit`() {
        val engine = ScriptedEngine()
        EngineRegistry.register("halves") { _, _, _ -> engine }
        val halves = pigeon { host.startEngine("halves", options) }
        fun playedHalves(how: PreviewPlayMessage) = created(of = halves).also { played(it, how) }
        for ((at, nearest) in listOf(
            0.49999999999999994 to 0.0,
            0.5 to 1.0,
            1.5 to 2.0,
            2.5 to 3.0,
            999_999_999_999.5 to 1e12,
            -0.49999999999999994 to 0.0,
            -0.5 to -1.0,
            -2.5 to -3.0,
        )) {
            // A play of a frame a second from there, and what it shows ten seconds later.
            val from = playedHalves(play(from = at, framesPerSecond = 1.0))
            vsync(T0)
            vsync(T0 + 10_000_000)
            assertEquals("from $at", nearest + 10, engine.seconds.last(), 0.0)
            pigeon { host.endPreview(from.preview) }
            // And one to there, which wants no more vsyncs where the frame it is at already is drawn.
            val until = playedHalves(play(framesPerSecond = 1.0, rate = if (nearest < 0) -1.0 else 1.0, until = at))
            vsync(T0)
            assertEquals("until $at", nearest > 0, vsync(T0, drawsFrame = false))
            if (nearest > 0) {
                vsync(T0 + 10_000_000)
                assertEquals("until $at", minOf(10.0, nearest), engine.seconds.last(), 0.0)
            }
            pigeon { host.endPreview(until.preview) }
        }
    }

    @Test fun `a play that reaches an end it holds wants no more vsyncs once its frame there is drawn, and one that loops or has no end always does`() {
        val held = created()
        played(held, play(until = 1.0))
        assertTrue(vsync(T0))
        assertTrue(vsync(T0 + 500_000))
        assertTrue(vsync(T0 + 1_000_000))
        assertFalse(vsync(T0 + 2_000_000, drawsFrame = false))
        assertEquals(listOf(0.0, 0.5, 1.0), surface.posts.map { it.seconds })
        val looping = created()
        played(looping, play(until = 1.0, loop = true))
        assertTrue(vsync(T0))
        assertTrue(vsync(T0 + 1_000_000, drawsFrame = false))
        assertTrue(vsync(T0 + 9_000_000, drawsFrame = false))
    }

    @Test fun `stop ends the pacer, answers the last frame drawn and is final`() {
        val preview = created()
        played(preview)
        vsync(T0)
        vsync(T0 + 100_000)
        val last = pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown
        assertEquals(0.1, last!!.seconds, 0.0)
        assertTrue(pacers.started.single().stopped)
        // A vsync that was already on its way finds the play over.
        assertFalse(vsync(T0 + 200_000, drawsFrame = false))
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(2, surface.posts.size)
        assertEquals(last, pigeon { host.shownPreview(preview.preview) }.shown)
        assertEquals(last, pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown)
    }

    @Test fun `a stop with nothing playing answers the last frame drawn, as it was told, and waits for none that is being drawn`() {
        val preview = created()
        // Nothing drawn and nothing asked: no frame, and nothing to let go of.
        assertEquals(PreviewAnswerMessage(null, emptyList()), pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) })
        val drawn = show(preview, 1.0)
        val rendering = Gate().also { surface.loadGate = it }
        val next = showing(preview, 2.0)
        rendering.awaitArrival()
        assertEquals(drawn, pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown)
        assertEquals(drawn, pigeon { host.shownPreview(preview.preview) }.shown)
        surface.loadGate = null
        rendering.open()
        assertEquals(2L, next.answer()!!.drawn)
        assertEquals(next.answer(), pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown)
    }

    @Test fun `a play that a stop, a newer play, the loss of its surface or an end comes before never starts, and says which`() {
        val ends =
            listOf<Pair<String, (PreviewMessage) -> Unit>>(
                "it was stopped" to { pigeon { host.stopPreview(it.preview, tokens.incrementAndGet()) } },
                "a newer play replaced it" to { played(it) },
                "the platform took the surface" to { main.call { surface.watching!!.onSurfaceCleanup() } },
                "the preview has ended" to { pigeon { host.endPreview(it.preview) } },
                "the engine has ended" to { pigeon { host.shutDown(engine) } },
            )
        for ((why, end) in ends) {
            val preview = created()
            val starting = played(preview)
            end(preview)
            val ended = runCatching { starting.answer() }.exceptionOrNull()!!.cause as FlutterError
            assertEquals("preview-play-ended", ended.code)
            assertEquals("the play ended before its first frame was drawn: $why", ended.message)
            assertNull(pigeon { runCatching { host.shownPreview(preview.preview) }.getOrNull()?.shown })
        }
    }

    /**
     * Asks for the end of the play of [token], as Dart does once its start is answered. Where the play goes on, the call
     * waits for its end when this returns.
     */
    private fun endOf(
        preview: PreviewMessage,
        token: Long,
        on: CraftBridgeHost = host,
    ): CompletableFuture<Unit> = onTheHostsDispatcher { on.awaitPlayEnd(preview.preview, token) }.asCompletableFuture()

    @Test fun `a play's end is answered once it is over, whatever ended it, and at once to who asks for it later`() {
        val ends =
            listOf<Pair<String, (PreviewMessage) -> Unit>>(
                "a stop" to { pigeon { host.stopPreview(it.preview, tokens.incrementAndGet()) } },
                "its own stop" to { pigeon { host.stopPlay(it.preview, tokens.get()) } },
                "a newer play" to { played(it) },
                "a trip off the screen" to { main.call { surface.watching!!.onSurfaceCleanup() } },
                "the engine's end" to { pigeon { host.shutDown(engine) } },
                "its preview's end" to { pigeon { host.endPreview(it.preview) } },
            )
        for ((why, end) in ends) {
            engine = pigeon { host.startEngine(STAND_IN_NOUN, options) }
            val preview = created()
            val token = tokens.incrementAndGet()
            val started = played(preview, token = token)
            assertTrue(vsync(T0))
            started.answer()
            val ended = endOf(preview, token)
            // The play goes on, and its end with it: the frame after the one it was asked at is drawn.
            assertTrue(vsync(T0 + FRAME_MICROS))
            assertFalse(why, ended.isDone)
            end(preview)
            ended.answer()
            if (why != "its preview's end") endOf(preview, token).answer()
        }
    }

    @Test fun `a play's end is answered to everyone who asks for it, however the asking and the end meet`() {
        val ends =
            listOf<Pair<String, suspend (PreviewMessage) -> Unit>>(
                "a stop" to { host.stopPreview(it.preview, tokens.incrementAndGet()) },
                "its own stop" to { host.stopPlay(it.preview, tokens.get()) },
                "a newer play" to { playing(it) },
                "a refused frame" to { pacers.vsync(T0 + 2 * FRAME_MICROS) },
                "a trip off the screen" to { main.call { surface.watching!!.onSurfaceCleanup() } },
                "its preview's end" to { host.endPreview(it.preview) },
            )
        repeat(CYCLES) { cycle ->
            val (why, end) = ends[cycle % ends.size]
            engine = pigeon { host.startEngine(STAND_IN_NOUN, options) }
            val preview = created()
            val token = tokens.incrementAndGet()
            val started = played(preview, token = token, source = source(64, 64, fail = "notFound", failAfter = 2))
            assertTrue(vsync(T0))
            started.answer()
            val ending = AtomicBoolean()
            pigeon {
                withTimeout(TimeUnit.SECONDS.toMillis(WAIT_SECONDS)) {
                    // No play has this number, so none of it is under way.
                    host.awaitPlayEnd(preview.preview, UNASKED)

                    fun ask(start: CoroutineStart = CoroutineStart.DEFAULT) =
                        async(Dispatchers.IO, start) {
                            runCatching { host.awaitPlayEnd(preview.preview, token) }.exceptionOrNull().also {
                                assertTrue("$why: answered while the play went on", ending.get())
                            }
                        }
                    // Each waits for the end before anything can end the play or its preview.
                    val before = List(2) { ask(CoroutineStart.UNDISPATCHED) }
                    // The play goes on for a frame, in which an answer that waits for nothing comes.
                    assertTrue(vsync(T0 + FRAME_MICROS))
                    ending.set(true)
                    val meanwhile = List(2) { ask() }
                    end(preview)
                    assertEquals(why, listOf(null, null), before.awaitAll())
                    // One that asks once its preview is gone is told that, which says as much.
                    val refused = meanwhile.awaitAll().filterNotNull()
                    assertTrue("$why: $refused", refused.all { why == "its preview's end" && (it as FlutterError).code == "unknown-preview" })
                }
                if (why != "its preview's end") host.endPreview(preview.preview)
            }
        }
    }

    @Test fun `a refusal of another request leaves the play under way, whether it loses the preview or not`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val started = played(preview, token = 2, on = asking)
        assertTrue(vsync(T0))
        started.answer()
        val ended = endOf(preview, 2, asking)
        // A show the GPU refuses loses the preview, and the play's next frame finds it again.
        door.presentFailures.add(GpuException("the device failed", "the device failed", GpuRefusal.DEVICE_ERROR))
        assertEquals("gpu", failure { asking.showPreview(preview.preview, 3, source(), 3.0) }.code)
        assertEquals(PreviewStateMessage.LOST, statusOf(preview).state)
        assertTrue(vsync(T0 + FRAME_MICROS))
        assertEquals(PreviewStateMessage.READY, statusOf(preview).state)
        // Nor does the play end where the picture drawn again at a new size is refused.
        door.presentFailures.add(InvalidParamsException("`frame`: an unknown comp", "the request is refused"))
        pigeon { asking.sizePreview(preview.preview, size(270, 480)) }
        eventually("the refusal is told") { statusOf(preview).failure != null }
        assertTrue(vsync(T0 + 2 * FRAME_MICROS))
        assertNull(statusOf(preview).failure)
        assertFalse(pacers.started.single().stopped)
        assertFalse(ended.isDone)
        pigeon { asking.stopPreview(preview.preview, 4) }
        ended.answer()
    }

    @Test fun `a play that stands at its end has not ended until it is stopped, and an older play has`() {
        val preview = created()
        val older = tokens.incrementAndGet()
        val first = played(preview, token = older)
        assertTrue(vsync(T0))
        first.answer()
        val token = tokens.incrementAndGet()
        val started = played(preview, play(until = 0.0), token = token)
        vsync(T0)
        started.answer()
        assertFalse(vsync(T0 + FRAME_MICROS, drawsFrame = false))
        val ended = endOf(preview, token)
        endOf(preview, older).answer()
        assertNotNull(pigeon { host.stopPreview(preview.preview, token) }.shown)
        assertFalse("a stop older than the play ends nothing of it", ended.isDone)
        pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }
        ended.answer()
    }

    @Test fun `a play's end is answered after the status it ended with has been told, however late it is asked for`() {
        val ends =
            listOf<Triple<String, PreviewStateMessage, (PreviewMessage) -> Unit>>(
                Triple("a refused frame", PreviewStateMessage.READY) { pacers.vsync(T0 + FRAME_MICROS) },
                Triple("a refused frame, with a newer play begun since", PreviewStateMessage.READY) {
                    val pacer = pacers.started.last()
                    pacers.vsync(T0 + FRAME_MICROS)
                    eventually("the refusal ends the play") { pacer.stopped }
                    played(it)
                },
                Triple("a trip off the screen", PreviewStateMessage.LOST) { surface.watching!!.onSurfaceCleanup() },
                Triple("the engine's end", PreviewStateMessage.UNAVAILABLE) { pigeon { host.shutDown(engine) } },
            )
        for ((why, state, end) in ends) {
            engine = pigeon { host.startEngine(STAND_IN_NOUN, options) }
            val preview = created()
            val token = tokens.incrementAndGet()
            val started = played(preview, token = token, source = source(fail = "notFound", failAfter = 1))
            assertTrue(vsync(T0))
            started.answer()
            main.settle()
            val heard = CopyOnWriteArrayList<String>()
            val held = holdMain(heard)
            val pacer = pacers.started.last()
            try {
                end(preview)
                eventually("$why ends the play") { pacer.stopped }
                // Asked for only now, as Dart asks once it has read the start's answer: the status is on its way still.
                val ended = answeredHeard(heard) { pigeon { host.awaitPlayEnd(preview.preview, token) } }
                answerWaitsForMain(ended)
                releaseAndWeigh(held, heard, ended)
                assertEquals(why, state, statusOf(preview).state)
                assertEquals(why, state == PreviewStateMessage.READY, statusOf(preview).failure != null)
            } finally {
                held.open()
            }
        }
    }

    @Test fun `a play stopped while its first frame is being drawn starts at that frame, which the stop answers`() {
        for (stop in listOf<suspend (Long) -> PreviewAnswerMessage>({ host.stopPreview(it, 2) }, { host.stopPlay(it, 1) })) {
            val preview = created()
            val starting = played(preview, token = 1)
            val rendering = Gate().also { surface.loadGate = it }
            pacers.vsync(T0)
            rendering.awaitArrival()
            val stopped = CompletableFuture.supplyAsync { pigeon { stop(preview.preview) } }
            eventually("the stop ends the play") { pacers.started.last().stopped }
            surface.loadGate = null
            rendering.open()
            // The frame lands, so the preview holds the play: its answer says it started, where a refusal would say not.
            assertEquals(T0, starting.answer().startMicros)
            val answer = stopped.answer()
            assertEquals(1L, answer.shown!!.token)
            assertEquals(emptyList<Long>(), answer.released)
            // It was over before it started, and its end is answered all the same.
            endOf(preview, 1).answer()
        }
    }

    @Test fun `a frame of a play that a new size overtakes is drawn again at the new size while the play goes on`() {
        val preview = created(540, 960)
        played(preview)
        vsync(T0)
        val rendering = Gate().also { surface.loadGate = it }
        pacers.vsync(T0 + 100_000)
        rendering.awaitArrival()
        assertEquals(size(270, 480), pigeon { host.sizePreview(preview.preview, size(270, 480)) })
        surface.loadGate = null
        rendering.open()
        // Without another vsync: the frame the play chose is the one drawn again, not the one before it.
        eventually("the overtaken frame is drawn again") { surface.posts.size == 2 }
        assertEquals(Posted(PixelSize(270, 480), PixelSize(270, 480), 0.1), surface.posts.last())
        assertFalse(pacers.started.single().stopped)
    }

    @Test fun `stop waits for the frame of the play that is being drawn, which is told to nobody`() {
        val preview = created()
        played(preview)
        vsync(T0)
        val rendering = Gate().also { surface.loadGate = it }
        pacers.vsync(T0 + 100_000)
        rendering.awaitArrival()
        val stopped = CompletableFuture.supplyAsync { pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown }
        Thread.sleep(SETTLE_MILLIS)
        assertFalse(stopped.isDone)
        surface.loadGate = null
        rendering.open()
        assertEquals(0.1, stopped.answer()!!.seconds, 0.0)
        assertEquals(listOf(0.0), events().mapNotNull { it.shown?.seconds })
    }

    @Test fun `a stop of a play already over answers the frame of it that is still being drawn, once that has landed and is told`() {
        val stops =
            listOf<Pair<String, suspend (Long) -> PreviewAnswerMessage>>(
                "a stop of whatever plays" to { host.stopPreview(it, 4) },
                "the play's own stop" to { host.stopPlay(it, 1) },
            )
        val ends =
            listOf<Pair<String, (PreviewMessage) -> Unit>>(
                "a stop" to { CompletableFuture.supplyAsync { pigeon { host.stopPreview(it.preview, 2) } } },
                "a newer play" to { played(it, token = 3) },
            )
        for ((what, stop) in stops) {
            for ((why, end) in ends) {
                val preview = created()
                played(preview, token = 1)
                vsync(T0)
                val pacer = pacers.started.last()
                val rendering = Gate().also { surface.loadGate = it }
                pacers.vsync(T0 + 100_000)
                rendering.awaitArrival()
                end(preview)
                eventually("$why ends the play") { pacer.stopped }
                // A second after the last statistics the next go at once, and they are all this frame tells.
                clock.addAndGet(1_000_000)
                val heard = CopyOnWriteArrayList<String>()
                val held = holdMain(heard)
                try {
                    val again = answeredHeard(heard) { pigeon { stop(preview.preview) }.shown }
                    Thread.sleep(SETTLE_MILLIS)
                    assertFalse("$what, after $why, waited for no frame", again.isDone)
                    surface.loadGate = null
                    rendering.open()
                    eventually("the frame lands") { shownReport()!!.seconds == 0.1 }
                    answerWaitsForMain(again)
                    assertEquals("$what, after $why", 0.1, releaseAndWeigh(held, heard, again)!!.seconds, 0.0)
                } finally {
                    held.open()
                }
            }
        }
    }

    @Test fun `a stop answers when the surface is taken from under the frame it waits for`() {
        val preview = created()
        played(preview)
        vsync(T0)
        val rendering = Gate().also { surface.loadGate = it }
        pacers.vsync(T0 + 100_000)
        rendering.awaitArrival()
        val stopped = CompletableFuture.supplyAsync { pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown }
        Thread.sleep(SETTLE_MILLIS)
        main.call { surface.watching!!.onSurfaceCleanup() }
        surface.loadGate = null
        rendering.open()
        // With the app away for good the stop still answers, with the last frame that was drawn.
        assertEquals(0.0, stopped.answer()!!.seconds, 0.0)
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the last frame drawn is drawn again") { surface.posts.size == 2 }
        assertEquals(listOf(0.0, 0.0), surface.posts.map { it.seconds })
    }

    @Test fun `a play that does not report its frames tells none, and still answers the newest when asked`() {
        val preview = created()
        played(preview, play(reportShown = false))
        vsync(T0)
        vsync(T0 + 100_000)
        assertTrue(events().mapNotNull { it.shown }.isEmpty())
        assertEquals(0.1, pigeon { host.shownPreview(preview.preview) }.shown!!.seconds, 0.0)
    }

    @Test fun `a frame of a play is late when it is put more than a play frame, or a display frame if longer, after its vsync`() {
        val preview = created()
        played(preview, play(framesPerSecond = 30.0))
        // The display ticks every 16.667 ms here, and a frame of the play lasts two ticks.
        clock.set(T0 + 1_000)
        vsync(T0)
        vsync(T0 + 16_667, drawsFrame = false)
        // 33.4 ms after its vsync at thirty frames a second: late. 33.3 ms: not.
        clock.set(T0 + 33_334 + 33_400)
        vsync(T0 + 33_334)
        vsync(T0 + 50_001, drawsFrame = false)
        clock.set(T0 + 66_668 + 33_300)
        vsync(T0 + 66_668)
        pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }
        // At two hundred frames a second a play frame is 5 ms, and the display's own period is the longer.
        played(preview, play(framesPerSecond = 200.0))
        clock.set(T1 + 1_000)
        vsync(T1)
        clock.set(T1 + 16_667 + 16_000)
        vsync(T1 + 16_667)
        clock.set(T1 + 33_334 + 17_000)
        vsync(T1 + 33_334)
        main.advance(STATS_MILLIS)
        val stats = events().mapNotNull { it.stats }.last()
        assertEquals(6L, stats.drawn)
        assertEquals(2L, stats.late)
        // A request that is no play's is never late, however long it took.
        clock.set(T0 + 9_000_000)
        show(preview, 1.0)
        main.advance(STATS_MILLIS)
        assertEquals(2L, events().mapNotNull { it.stats }.last().late)
    }

    @Test fun `a play ends when the surface is taken and does not start again, and its last frame is drawn again`() {
        val preview = created()
        played(preview)
        vsync(T0)
        vsync(T0 + 100_000)
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertTrue(pacers.started.single().stopped)
        assertFalse(vsync(T0 + 200_000, drawsFrame = false))
        val refused = failure { host.playPreview(preview.preview, tokens.incrementAndGet(), source(), play()) }
        assertEquals("preview-lost", refused.code)
        assertEquals("the preview has no surface to play on until the app is back on the screen", refused.message)
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the last frame is drawn again") { surface.posts.size == 3 }
        assertEquals(listOf(0.0, 0.1, 0.1), surface.posts.map { it.seconds })
        assertEquals(1, pacers.started.size)
    }

    @Test fun `a frame a play chose as the surface was taken displaces no request that waits, and is not drawn on the return`() {
        val preview = created()
        played(preview)
        vsync(T0)
        // The pacer chooses its next frame on its own thread a moment before the main thread takes the surface.
        val choosing = CompletableFuture.supplyAsync { pacers.vsync(T0 + 100_000) }
        Thread.sleep(BRIEFLY_MILLIS)
        main.call { surface.watching!!.onSurfaceCleanup() }
        val asked = showing(preview, 3.0)
        choosing.answer()
        Thread.sleep(SETTLE_MILLIS)
        val before = surface.posts.map { it.seconds }
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(3.0, asked.answer()!!.seconds, 0.0)
        assertEquals(before + 3.0, surface.posts.map { it.seconds })
    }

    @Test fun `a frame a play chose before a trip and that begins after it is not drawn, and the return draws the texture's picture and tells it`() {
        val draws = heldDraws()
        val preview = created()
        played(preview)
        vsync(T0)
        draws.hold()
        pacers.vsync(T0 + 100_000)
        main.call { surface.watching!!.onSurfaceCleanup() }
        clock.set(T1)
        main.call { surface.watching!!.onSurfaceAvailable() }
        draws.release()
        eventually("a frame is drawn on the return") { surface.posts.size == 2 }
        assertEquals(listOf(0.0, 0.0), surface.posts.map { it.seconds })
        eventually("the return is told") { events().mapNotNull { it.shown }.last().presentedMicros == T1 }
        assertEquals(PreviewStateMessage.READY, states().last())
    }

    @Test fun `a frame a play chose and that begins after its stop or after a newer play is not drawn`() {
        val draws = heldDraws()
        val preview = created()
        played(preview)
        vsync(T0)
        draws.hold()
        pacers.vsync(T0 + 100_000)
        val stopped = CompletableFuture.supplyAsync { pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown }
        eventually("the play has ended") { pacers.started.single().stopped }
        draws.release()
        assertEquals(0.0, stopped.answer()!!.seconds, 0.0)
        assertEquals(listOf(0.0), surface.posts.map { it.seconds })
        played(preview, play(from = 2.0))
        vsync(T0)
        draws.hold()
        pacers.vsync(T0 + 100_000)
        played(preview, play(from = 4.0))
        pacers.vsync(T0)
        draws.release()
        eventually("the newer play's first frame is drawn") { surface.posts.last().seconds == 4.0 }
        assertEquals(listOf(0.0, 2.0, 4.0), surface.posts.map { it.seconds })
    }

    @Test fun `a newer play ends the one before, and a play that arrives after the stop or the play asked after it does not start`() {
        val preview = created()
        played(preview, token = 5)
        vsync(T0)
        played(preview, play(from = 2.0), token = 6)
        assertTrue(pacers.started.first().stopped)
        val late = failure { host.playPreview(preview.preview, 4, source(), play()) }
        assertEquals("preview-play-ended", late.code)
        assertEquals("the play was stopped or replaced before it started", late.message)
        pigeon { host.stopPreview(preview.preview, 9) }
        assertEquals("preview-play-ended", failure { host.playPreview(preview.preview, 8, source(), play()) }.code)
        assertEquals(2, pacers.started.size)
    }

    @Test fun `a play's own stop ends that play and no other, however late it comes`() {
        val preview = created()
        for (token in 1L..2L) {
            val started = played(preview, token = token)
            assertTrue(vsync(T0))
            started.answer()
        }
        val ended = endOf(preview, 2)

        fun stops(token: Long) = pigeon { host.stopPlay(preview.preview, token) }.shown!!.token
        // The older play is over, and the newer one plays on.
        assertEquals(2L, stops(1))
        assertTrue(vsync(T0 + FRAME_MICROS))
        assertFalse(ended.isDone)
        repeat(2) { assertEquals(2L, stops(2)) }
        ended.answer()
        assertTrue(pacers.started.last().stopped)
    }

    @Test fun `a play whose own stop came first ends the play before it, as it would have, and does not start`() {
        val preview = created()
        assertNull(pigeon { host.stopPlay(preview.preview, 2) }.shown)
        // The stop is of the play on its way alone: the one before that starts, and plays until it comes, though the stop
        // is asked again meanwhile.
        val older = played(preview, token = 1)
        assertTrue(vsync(T0))
        older.answer()
        val ended = endOf(preview, 1)
        assertEquals(1L, pigeon { host.stopPlay(preview.preview, 2) }.shown!!.token)
        assertTrue(vsync(T0 + FRAME_MICROS))
        assertFalse(ended.isDone)
        val stopped = failure { host.playPreview(preview.preview, 2, source(), play()) }
        assertEquals("preview-play-ended", stopped.code)
        assertEquals("the play was stopped or replaced before it started", stopped.message)
        ended.answer()
        assertTrue(pacers.started.single().stopped)
        val newer = played(preview, token = 3)
        assertTrue(vsync(T0))
        newer.answer()
        // One that comes after a play asked after it takes no place, so it ends nothing and the newer plays on.
        pigeon { host.stopPlay(preview.preview, 4) }
        val newest = played(preview, token = 5)
        assertTrue(vsync(T0))
        newest.answer()
        assertEquals("preview-play-ended", failure { host.playPreview(preview.preview, 4, source(), play()) }.code)
        assertFalse(pacers.started.last().stopped)
        assertTrue(vsync(T0 + FRAME_MICROS))
    }

    @Test fun `a stop that reaches the preview after a play asked after it leaves that play playing`() {
        val preview = created()
        played(preview, token = 5)
        vsync(T0)
        // Asked before the play, and answered on a thread that reached the preview after the play's.
        pigeon { host.stopPreview(preview.preview, 4) }
        assertFalse(pacers.started.single().stopped)
        assertTrue(vsync(T0 + 100_000))
        assertEquals(listOf(0.0, 0.1), surface.posts.map { it.seconds })
    }

    @Test fun `a play whose first frame the engine refuses fails as the engine's kind, and one whose later frame fails ends`() {
        val preview = created()
        val refused = played(preview, source = source(fail = "notFound"))
        pacers.vsync(T0)
        val error = runCatching { refused.answer() }.exceptionOrNull()!!.cause as FlutterError
        assertEquals("notFound", error.code)
        assertTrue(pacers.started.single().stopped)
        assertTrue(states().isEmpty())
        val ended = played(preview, play(until = 0.0))
        pigeon { host.endPreview(preview.preview) }
        val words = (runCatching { ended.answer() }.exceptionOrNull()!!.cause as FlutterError).message
        assertEquals("the play ended before its first frame was drawn: the preview has ended", words)
    }

    @Test fun `a play whose engine refuses its fifth frame ends, and the status carries the refusal until a frame draws`() {
        val preview = created()
        val started = played(preview, source = source(fail = "gpu", failAfter = 4))
        for (frame in 0 until 4) assertTrue(vsync(T0 + frame * FRAME_MICROS))
        started.answer()
        assertEquals(listOf(PreviewStateMessage.READY), states())
        assertNull(events().mapNotNull { it.status }.single().failure)
        // The fifth frame is the first the engine refuses: the play is over, and Dart is told why through the status.
        pacers.vsync(T0 + 4 * FRAME_MICROS)
        eventually("the refusal is told") { events().mapNotNull { it.status }.size == 2 }
        assertTrue(pacers.started.single().stopped)
        val told = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.READY, told.state)
        assertEquals("gpu", told.failure!!.kind)
        assertEquals("gpu: the detail", told.failure!!.message)
        assertEquals("the detail", told.failure!!.detail)
        assertEquals(4, surface.posts.size)
        // A preview that can still draw clears it with the next frame.
        show(preview, 9.0)
        assertEquals(listOf(PreviewStateMessage.READY, PreviewStateMessage.READY, PreviewStateMessage.READY), states())
        assertNull(events().mapNotNull { it.status }.last().failure)
    }

    @Test fun `the refusal in a preview's status is held to the failure limit, with its kind`() {
        val preview = created()
        val long = "x".repeat(MAX_FAILURE_TEXT_BYTES * 2)
        val started = played(preview, source = json("""{"width":1080,"height":1920,"cost":0,"fail":{"kind":"gpu","detail":"$long"},"failAfter":1}"""))
        assertTrue(vsync(T0))
        started.answer()
        pacers.vsync(T0 + FRAME_MICROS)
        eventually("the refusal is told") { events().mapNotNull { it.status }.size == 2 }
        val failure = events().mapNotNull { it.status }.last().failure!!
        assertEquals("gpu", failure.kind)
        assertEquals(MAX_FAILURE_TEXT_BYTES.toLong(), failure.message.utf8Length())
        assertEquals(MAX_FAILURE_TEXT_BYTES.toLong(), failure.detail!!.utf8Length())
    }

    @Test fun `the refusal that ended a play is told even when a newer frame is drawn before the main thread sends it`() {
        val preview = created()
        val started = played(preview, source = source(fail = "gpu", failAfter = 1))
        assertTrue(vsync(T0))
        started.answer()
        assertEquals(listOf(PreviewStateMessage.READY), states())
        // The main thread is busy while the play's second frame is refused and a show asked meanwhile is drawn.
        val held = Gate()
        // A throw from here on lets the main thread through no less than the test ending does: it must not
        // stay waiting on the gate whatever the test found.
        try {
            main.begin { held.pass() }
            held.awaitArrival()
            pacers.vsync(T0 + FRAME_MICROS)
            eventually("the play ends") { pacers.started.single().stopped }
            // The call asked meanwhile answers once the send it waits on goes, so it goes on its own thread and
            // its drawn frame is what moves the test on to weighing the send.
            val drawn = taken()
            val redrawn = showing(preview, 9.0)
            eventually("the show's frame is drawn") { taken() > drawn }
            held.open()
            val told = events().mapNotNull { it.status }
            assertEquals(listOf(null, "gpu", null), told.map { it.failure?.kind })
            assertEquals(List(3) { PreviewStateMessage.READY }, told.map { it.state })
            assertEquals(9.0, redrawn.answer()!!.seconds, 0.0)
        } finally {
            held.open()
        }
    }

    @Test fun `a picture the engine refuses as it is drawn again is the status's error in the state the preview had, asked again only when the surface changes, and a frame clears it`() {
        val preview = created()
        show(preview, 1.0, source = source(fail = "gpu", failAfter = 1))
        assertEquals(1, made.previewsAsked.get())
        // A new size draws the picture again and the engine refuses it: nobody asked, so the status says so.
        pigeon { host.sizePreview(preview.preview, size(270, 480)) }
        eventually("the refusal is told") { events().mapNotNull { it.status }.last().failure != null }
        val told = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.READY, told.state)
        assertEquals("gpu", told.failure!!.kind)
        // Refused, it is not asked for again at once.
        assertEquals(2, made.previewsAsked.get())
        // The surface's next change asks once more, and the refusal is told over the surface's own `lost`, which it
        // keeps: nothing has been drawn on the surface that came back.
        main.call { surface.watching!!.onSurfaceCleanup() }
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the return asks again") { made.previewsAsked.get() == 3 }
        eventually("the second refusal is told") { events().mapNotNull { it.status }.last().failure != null }
        assertEquals(PreviewStateMessage.LOST, states().last())
        assertEquals("gpu", events().mapNotNull { it.status }.last().failure!!.kind)
        // The next frame drawn clears it, and nothing was asked between.
        assertNotNull(show(preview, 2.0))
        assertEquals(4, made.previewsAsked.get())
        assertEquals(PreviewStateMessage.READY, states().last())
        assertNull(events().mapNotNull { it.status }.last().failure)
    }

    @Test fun `a frame the engine refuses to a show leaves the status as it was, and so does a play whose first frame it refuses`() {
        val preview = created()
        show(preview, 1.0)
        failure { host.showPreview(preview.preview, tokens.incrementAndGet(), source(fail = "gpu"), 0.0) }
        val refused = played(preview, source = source(fail = "gpu"))
        pacers.vsync(T0)
        runCatching { refused.answer() }
        assertEquals(listOf(PreviewStateMessage.READY), states())
    }

    // ---- what Dart is told

    @Test fun `the statistics are told at once, then at most once a second, and once more when drawing has stopped`() {
        val preview = created()
        show(preview, 1.0)
        assertEquals(listOf(1L), events().mapNotNull { it.stats?.drawn })
        clock.addAndGet(300_000)
        show(preview, 2.0)
        show(preview, 3.0)
        assertEquals(listOf(1L), events().mapNotNull { it.stats?.drawn })
        // What is left of the second since the last time, and one timer however many frames come in it.
        assertEquals(listOf(700L), main.delays)
        clock.addAndGet(700_000)
        main.advance(700)
        assertEquals(listOf(1L, 3L), events().mapNotNull { it.stats?.drawn })
        clock.addAndGet(2_000_000)
        show(preview, 4.0)
        assertEquals(listOf(1L, 3L, 4L), events().mapNotNull { it.stats?.drawn })
    }

    @Test fun `the render time told is the median of the last second's frames`() {
        val preview = created()
        // A frame takes what the clock is moved by while it is being written.
        fun frame(
            at: Long,
            millis: Long,
        ) {
            clock.set(START_MICROS + at)
            val writing = Gate().also { surface.postGate = it }
            val asked = showing(preview, 0.0)
            writing.awaitArrival()
            clock.addAndGet(millis * MICROS_IN_A_MILLI)
            surface.postGate = null
            writing.open()
            asked.answer()
        }
        frame(0, 10)
        frame(100_000, 30)
        frame(200_000, 20)
        clock.set(START_MICROS + 900_000)
        main.advance(STATS_MILLIS)
        // A second and a half in, the last frame is the only one of its second.
        frame(1_500_000, 7)
        main.advance(STATS_MILLIS)
        assertEquals(listOf(10.0, 20.0, 7.0), events().mapNotNull { it.stats?.renderMillis })
    }

    @Test fun `what a preview tells is sent on the main thread, the newest of each kind, one send for whatever came meanwhile`() {
        val first = created()
        val second = created()
        val held = Gate()
        // A throw from here on lets the main thread through no less than the test ending does: it must not
        // stay waiting on the gate whatever the test found.
        try {
            main.begin { held.pass() }
            held.awaitArrival()
            // No call answers while the main thread holds: each ask goes on its own thread, and the shown report
            // of the frame it drew is what moves the test on, so the asks stay one after another, every frame's
            // news is posted before the main thread is let go, and the answers wait.
            val a = showing(first, 1.0)
            eventually("the first preview's first frame is drawn and told") { taken(first) > 0 }
            val b = showing(first, 2.0)
            eventually("the first preview's second frame is drawn and told") { taken(first) > 1 }
            val c = showing(second, 5.0)
            eventually("the second preview's first frame is drawn and told") { taken(second) > 0 }
            val d = showing(first, 3.0)
            eventually("the first preview's third frame is drawn and told") { taken(first) > 2 }
            held.open()
            assertEquals(listOf(1.0, 2.0, 5.0, 3.0), listOf(a, b, c, d).map { it.answer()!!.seconds })
            val events = events()
            // One event for each preview, in the order they first had something to tell, each with its newest of each.
            assertEquals(listOf(first.preview, second.preview), events.map { it.preview })
            assertEquals(listOf(3.0, 5.0), events.map { it.shown!!.seconds })
            assertEquals(
                listOf(PreviewStateMessage.READY, PreviewStateMessage.READY),
                events.map { it.status!!.state },
            )
            assertEquals(1L, events.first().stats!!.drawn)
            assertTrue(told.threads.all { it == PREVIEW_MAIN })
        } finally {
            held.open()
        }
    }

    @Test fun `a preview lost and made ready again before one send is told lost and ready, in that order`() {
        // A `lost` waits for its send the way a failure does: Dart is to hear that the preview left the screen
        // even when it is ready again before the main thread has sent a word of it. Once during a play, once at rest.
        for (atRest in listOf(false, true)) {
            val preview = created()
            if (atRest) {
                show(preview, 2.0)
            } else {
                val started = played(preview)
                vsync(T0)
                started.answer()
            }
            val seen = states().size
            // The main thread is busy from the moment the platform takes the surface to the one the picture is
            // drawn again: everything the preview tells meanwhile waits for one send, and the redraw's answer
            // waits behind it like everything else.
            val held = Gate()
            // A throw from here on lets the main thread through no less than this round of the loop ending
            // does: it must not stay waiting on the gate whatever the test found.
            try {
                main.begin {
                    surface.watching!!.onSurfaceCleanup()
                    held.pass()
                }
                held.awaitArrival()
                if (!atRest) {
                    assertTrue("the play is over with the surface", pacers.started.last().stopped)
                }
                // The app asks for a frame while the surface is gone, and the surface comes back: the draw
                // waits for it, lands on its return, and the preview is ready again — all of it unheard,
                // because nothing can send.
                val redrawn = showing(preview, 5.0)
                surface.watching!!.onSurfaceAvailable()
                // The redrawn frame's own report is what proves its news told: a drawn frame writes what it has
                // to say and its report under one lock, so the report standing there says every post went by.
                eventually("the redrawn frame has been drawn and told") { shownReport()?.seconds == 5.0 }
                held.open()
                assertEquals(listOf(PreviewStateMessage.LOST, PreviewStateMessage.READY), states().drop(seen))
                assertEquals(5.0, events().last().shown!!.seconds, 0.0)
                // The redraw's answer waits on the send like everything else, and comes with it.
                redrawn.answer()
            } finally {
                held.open()
            }
        }
    }

    @Test fun `what is told while nobody listens is dropped, and what a preview that ended had still to tell is forgotten`() {
        val preview = created()
        sender.onCancel(null)
        show(preview, 1.0)
        main.settle()
        sender.onListen(null, told.sink)
        assertTrue(events().isEmpty())
        val held = Gate()
        // A throw from here on lets the main thread through no less than the test ending does: it must not
        // stay waiting on the gate whatever the test found.
        try {
            main.begin { held.pass() }
            held.awaitArrival()
            val redrawn = showing(preview, 2.0)
            eventually("the second frame is drawn") { taken() > 1 }
            // The end forgets what the preview had still to tell before it waits for the main thread to let its
            // texture go.
            val ending = CompletableFuture.runAsync { pigeon { host.endPreview(preview.preview) } }
            eventually("the preview is no longer held") { runCatching { pigeon { host.shownPreview(preview.preview) } }.isFailure }
            Thread.sleep(SETTLE_MILLIS)
            held.open()
            ending.answer()
            // The redraw's answer waits on the send like every other: the end forgot what it had to tell, so the
            // send that frees it has nothing left to say.
            assertEquals(2.0, redrawn.answer()!!.seconds, 0.0)
            assertTrue(events().isEmpty())
        } finally {
            held.open()
        }
    }

    @Test fun `a show's answer reaches Dart's side after the ready its frame told, the main thread held back until it is given`() {
        val preview = created()
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            val showing = answeredHeard(heard) { show(preview, 1.0) }
            eventually("the first frame is drawn") { taken() > 0 }
            answerWaitsForMain(showing)
            val shown = releaseAndWeigh(held, heard, showing)
            assertEquals(1.0, shown!!.seconds, 0.0)
            assertEquals(PreviewStateMessage.READY, told.events.last().status?.state)
            assertNotNull(told.events.last().shown)
        } finally {
            held.open()
        }
    }

    @Test fun `a play's start reaches Dart's side after the ready its first frame told, the main thread held back until it is given`() {
        val preview = created()
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            val starting =
                answeredHeard(heard) {
                    pigeon { host.playPreview(preview.preview, tokens.incrementAndGet(), source(), play()) }
                }
            eventually("the play's pacer starts") { pacers.started.size == 1 }
            vsync(T0)
            answerWaitsForMain(starting)
            val started = releaseAndWeigh(held, heard, starting)
            assertEquals(T0, started.startMicros)
            assertEquals(PreviewStateMessage.READY, told.events.last().status?.state)
            assertNotNull(told.events.last().shown)
        } finally {
            held.open()
        }
    }

    @Test fun `a stop's answer reaches Dart's side after the frame it stopped on was told, the main thread held back until it is given`() {
        val preview = created()
        played(preview)
        vsync(T0)
        vsync(T0 + FRAME_MICROS)
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            vsync(T0 + 2 * FRAME_MICROS)
            val lastFrame = taken()
            val stopping = answeredHeard(heard) { pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }.shown }
            answerWaitsForMain(stopping)
            val stopped = releaseAndWeigh(held, heard, stopping)
            assertEquals(lastFrame, stopped!!.drawn)
            assertNotNull(told.events.last().shown)
        } finally {
            held.open()
        }
    }

    @Test fun `a preview that is not there is refused while the main thread is held back, waiting on no send`() {
        val preview = created()
        played(preview)
        vsync(T0)
        val held = holdMain(mutableListOf())
        try {
            vsync(T0 + FRAME_MICROS)
            // The frame's news waits behind the gate: anything that waits on a send now would wait forever.
            // The unknown preview ran no call and has no news of its own: its refusal comes at once, whatever
            // another preview has on its way.
            val error = failureWithin { host.showPreview(GONE, tokens.incrementAndGet(), source(), 0.0) }
            assertEquals("unknown-preview", error.code)
            assertEquals("no preview is held under id $GONE", error.message)
        } finally {
            held.open()
        }
    }

    @Test fun `a reply that tells no event answers while another preview's send is held back, waiting on no other preview`() {
        val heldBack = created()
        val other = created()
        val playedToken = tokens.incrementAndGet()
        val started = played(other, token = playedToken)
        vsync(T0)
        started.answer()
        val held = holdMain(mutableListOf())
        try {
            // heldBack's newest news: it rides a send main cannot run, and that call's own answer comes only once
            // main is let go, so it runs on a thread of its own.
            val heldReply = showing(heldBack, 2.0)
            eventually("heldBack's frame is drawn and told") { taken(heldBack) > 0 }
            // `other` tells nothing now: a play refused on a stale token and a stop no play answers to post no
            // report of their own, so both should answer while main is still held, waiting on nothing any other
            // preview has on its way. Each wait is bounded: a refusal that waited wrongly on the held send fails
            // the test by name instead of holding threads the later tests need.
            assertEquals(
                "preview-play-ended",
                failureWithin { host.playPreview(other.preview, playedToken - 1, source(), play()) }.code,
            )
            val stopped = CompletableFuture.supplyAsync { pigeon { host.stopPreview(other.preview, playedToken) }.shown }.answer()
            assertEquals(1L, stopped!!.drawn)
            held.open()
            assertEquals(2.0, heldReply.answer()!!.seconds, 0.0)
        } finally {
            held.open()
        }
    }

    @Test fun `a stop that matches no play answers while its own preview's send is held back, waiting on no report another call left`() {
        val preview = created()
        val playedToken = tokens.incrementAndGet()
        val started = played(preview, token = playedToken)
        vsync(T0)
        started.answer()
        val held = holdMain(mutableListOf())
        try {
            // The play's newest news: a further frame is drawn and has told it while main holds back, and the
            // call that started the play was answered with long ago.
            vsync(T0 + FRAME_MICROS)
            // The stop matches no play: its token does not outrank the play's, or is an older play's own, so it posts
            // nothing. It should answer, with the frame last drawn, while the hold stands, waiting on nothing the play
            // left on its way. The wait is bounded: a stop that waited wrongly on the held send fails the test by name.
            for (stop in listOf<suspend () -> PreviewAnswerMessage>(
                { host.stopPreview(preview.preview, playedToken) },
                { host.stopPlay(preview.preview, playedToken - 1) },
            )) {
                assertEquals(2L, CompletableFuture.supplyAsync { pigeon(stop).shown }.answer()!!.drawn)
            }
        } finally {
            held.open()
        }
    }

    @Test fun `a show the engine refuses is refused after the size in use its draw told, the main thread held back until it is given`() {
        val preview = created()
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            // Content of 270 by 480 sets the size in use to its own pixels before the engine is asked for the frame,
            // and the engine then refuses the frame: the new size is all the call told.
            val refusing =
                answeredHeard(heard) {
                    failure { host.showPreview(preview.preview, tokens.incrementAndGet(), source(270, 480, fail = "gpu"), 1.0) }
                }
            eventually("the refused frame sizes the surface") { surface.sizes.isNotEmpty() }
            // A show asked while the refused one is being drawn is drawn only once that one has settled, and one asked
            // later after it: its frame standing says the refusal has been decided.
            val after = showing(preview, 2.0, source = source(270, 480))
            eventually("the show asked after it is drawn") { taken() > 0 }
            answerWaitsForMain(refusing)
            assertEquals("gpu", releaseAndWeigh(held, heard, refusing).code)
            assertEquals(size(270, 480), told.events.single().size)
            assertEquals(2.0, after.answer()!!.seconds, 0.0)
        } finally {
            held.open()
        }
    }

    @Test fun `a play's start whose first frame tells only its statistics reaches Dart's side after them, the main thread held back until it is given`() {
        val preview = created()
        show(preview, 1.0)
        // A second after the last statistics the next go at once. The status is ready already and the play reports
        // no frame, so the statistics are all its first frame tells.
        clock.addAndGet(STATS_MILLIS * MICROS_IN_A_MILLI)
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            val starting =
                answeredHeard(heard) {
                    pigeon { host.playPreview(preview.preview, tokens.incrementAndGet(), source(), play(reportShown = false)) }
                }
            eventually("the play's pacer starts") { pacers.started.size == 1 }
            vsync(T0)
            answerWaitsForMain(starting)
            assertEquals(T0, releaseAndWeigh(held, heard, starting).startMicros)
            val event = told.events.last()
            assertEquals(2L, event.stats!!.drawn)
            assertNull(event.status)
            assertNull(event.shown)
        } finally {
            held.open()
        }
    }

    @Test fun `a show a newer one replaced is answered after the statistics that count it, the main thread held back until it is given`() {
        val preview = created()
        val stale = tokens.incrementAndGet()
        show(preview, 1.0)
        // A second after the last statistics the next go at once.
        clock.addAndGet(STATS_MILLIS * MICROS_IN_A_MILLI)
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            val posts = main.posted.get()
            // Asked before the show already drawn, it reaches the preview after that one and is replaced at once: the
            // statistics that count it as replaced are all it tells.
            val replaced = answeredHeard(heard) { show(preview, 0.5, token = stale) }
            eventually("the statistics that count it are posted") { main.posted.get() > posts }
            // They are posted under the preview's lock, which the replace holds until it has answered the show: a
            // report read under that lock comes only once it has.
            shownReport()
            answerWaitsForMain(replaced)
            assertNull(releaseAndWeigh(held, heard, replaced))
            assertEquals(1L, told.events.last().stats!!.replaced)
        } finally {
            held.open()
        }
    }

    // ---- sessions, engines and the end

    @Test fun `the first preview of a new session ends every preview of the one before, and a second ends nothing`() {
        val earlier = created()
        val playingOne = created()
        val earlierSurfaces = surfaces.made.toList()
        played(playingOne)
        vsync(T0)
        val first = created(session = SESSION + 1)
        assertTrue(earlierSurfaces.all { it.released && it.watching == null })
        assertTrue(earlierSurfaces.all { it.mainCalls.all { thread -> thread == PREVIEW_MAIN } })
        assertTrue(pacers.started.single().stopped)
        assertTrue(trace.notes.contains("a new session ended 2 previews of the one before"))
        assertEquals("unknown-preview", failure { host.shownPreview(earlier.preview) }.code)
        val second = created(session = SESSION + 1)
        assertFalse(surfaces.made[2].released)
        assertEquals(1.0, show(first, 1.0)!!.seconds, 0.0)
        assertEquals(2.0, show(second, 2.0)!!.seconds, 0.0)
        assertEquals(1, trace.notes.count { it.startsWith("a new session ended") })
    }

    @Test fun `an engine that is shut down leaves its previews unavailable, and their plays over`() {
        val preview = created()
        show(preview, 1.0)
        played(preview)
        vsync(T0)
        val other = created(of = pigeon { host.startEngine(STAND_IN_NOUN, options) })
        pigeon { host.shutDown(engine) }
        assertEquals(PreviewStateMessage.UNAVAILABLE, events().filter { it.preview == preview.preview }.mapNotNull { it.status?.state }.last())
        assertTrue(pacers.started.single().stopped)
        val error = failure { host.showPreview(preview.preview, tokens.incrementAndGet(), source(), 2.0) }
        assertEquals("not-started", error.code)
        assertEquals("no engine is running under handle $engine", error.message)
        assertEquals("not-started", failure { host.playPreview(preview.preview, tokens.incrementAndGet(), source(), play()) }.code)
        // The newest report is still there to ask for, and the preview is still there to end.
        assertEquals(0.0, pigeon { host.shownPreview(preview.preview) }.shown!!.seconds, 0.0)
        assertEquals(3.0, show(other, 3.0)!!.seconds, 0.0)
        pigeon { host.endPreview(preview.preview) }
    }

    @Test fun `a hundred previews made, drawn, played and ended leave nothing of theirs behind`() {
        repeat(CYCLES) { cycle ->
            val preview = created()
            show(preview, 1.0)
            var ended: CompletableFuture<Unit>? = null
            if (cycle % 2 == 0) {
                val token = tokens.incrementAndGet()
                played(preview, token = token)
                vsync(T0)
                ended = endOf(preview, token)
            }
            pigeon { host.endPreview(preview.preview) }
            assertEquals("unknown-preview", failure { host.shownPreview(preview.preview) }.code)
            // Nobody waits on for the end of a play that is gone.
            ended?.answer()
        }
        // Every texture let go once, on the main thread, with nobody left to tell; every play's pacer stopped.
        assertEquals(CYCLES, surfaces.made.size)
        assertTrue(surfaces.made.all { surface -> surface.calls.count { it == "release" } == 1 && surface.watching == null })
        assertTrue(surfaces.made.all { surface -> surface.mainCalls.all { it == PREVIEW_MAIN } })
        assertEquals(CYCLES / 2, pacers.started.size)
        assertTrue(pacers.started.all { it.stopped })
    }

    @Test fun `a detach ends every preview at once, on the thread it is called on`() {
        created()
        val second = created()
        played(second)
        main.call { host.detach() }
        assertTrue(surfaces.made.all { it.released && it.watching == null })
        assertTrue(pacers.started.single().stopped)
        assertEquals("unknown-preview", failure { host.shownPreview(second.preview) }.code)
    }

    // ---- the feed

    @Test fun `every preview has the frame feed while there is no GPU feed, which is how the plugin makes its host`() {
        assertEquals(PreviewFeedMessage.FRAME, created().feed)
    }

    /** Holds that [preview] of the host [of], the one preview made, draws frames on a fresh surface of its one texture. */
    private fun assertDrawsFramesAfresh(
        preview: PreviewMessage,
        of: CraftBridgeHost,
    ) {
        assertEquals(PreviewFeedMessage.FRAME, preview.feed)
        assertEquals(1, surfaces.made.size)
        assertEquals(surface.textureId, preview.textureId)
        assertEquals(1.0, pigeon { of.showPreview(preview.preview, 1, source(), 1.0) }.shown!!.seconds, 0.0)
        // The surface that was offered is replaced before a frame goes near it.
        assertEquals(listOf("renew", "load", "post"), surface.calls.filter { it in setOf("renew", "load", "post", "release") })
    }

    @Test fun `an engine that refuses the attach gets the frame feed on a fresh surface of the texture it was offered`() {
        val offered = CopyOnWriteArrayList<PreviewSurface>()
        val refusing = GpuFeeds { _, surface -> null.also { offered.add(surface) } }
        val asking = host(previews = PreviewHost(surfaces, sender, main, pacers, refusing, { clock.get() }, trace))
        val handle = pigeon { asking.startEngine(STAND_IN_NOUN, options) }
        assertDrawsFramesAfresh(created(of = handle, on = asking), asking)
        assertSame(surface, offered.single())
    }

    @Test fun `an engine started without a GPU is never offered the attach, and one that takes it has the GPU feed`() {
        val offers = AtomicInteger()
        val drawn = CopyOnWriteArrayList<String>()
        val feed =
            object : PreviewFeed {
                override val kind = PreviewFeedMessage.GPU

                override val turn = PreviewTurn.UNLESS_BUSY

                override fun <T> locked(work: () -> T): T = work()

                override fun settle(millis: Long) = true

                override suspend fun draw(
                    params: String,
                    size: PixelSize,
                    current: () -> Boolean,
                ): FrameWritten? = FrameWritten(0L, shown = true).also { drawn.add(params) }
            }
        val taking = GpuFeeds { _, _ -> feed.also { offers.incrementAndGet() } }
        val asking = host(previews = PreviewHost(surfaces, sender, main, pacers, taking, { clock.get() }, trace))
        val onCpu = pigeon { asking.startEngine(STAND_IN_NOUN, StartMessage(folders = null, gpu = GpuChoiceMessage.CPU_ONLY)) }
        assertEquals(PreviewFeedMessage.FRAME, created(of = onCpu, on = asking).feed)
        assertEquals(0, offers.get())
        val withGpu = pigeon { asking.startEngine(STAND_IN_NOUN, options) }
        val preview = created(of = withGpu, on = asking)
        assertEquals(PreviewFeedMessage.GPU, preview.feed)
        assertEquals(1, offers.get())
        assertEquals(2, surfaces.made.size)
        // The feed that attached is the one that draws, for the preview's whole life.
        pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }
        assertEquals(1, drawn.size)
        assertTrue(surfaces.made[1].posts.isEmpty())
    }

    @Test fun `making a preview asks the engine nothing, so nothing asks it to find a device`() {
        val untouched = AtomicInteger()
        val engine = ScriptedEngine(params = { PreviewParams("{}", 2, 2).also { untouched.incrementAndGet() } }, picture = { throw AssertionError("a frame was asked") })
        EngineRegistry.register("untouched") { _, _, _ -> engine }
        val refusing = GpuFeeds { _, _ -> null }
        val asking = host(previews = PreviewHost(surfaces, sender, main, pacers, refusing, { clock.get() }, trace))
        created(of = pigeon { asking.startEngine("untouched", options) }, on = asking)
        assertEquals(0, untouched.get())
        // The seam cannot ask it either: the bridge's engine has no call that finds a device.
        assertEquals(
            setOf("request", "mcp", "recovery", "shutDown", "job", "frame", "getGpuPreview", "listenForTasks"),
            // What the compiler adds to an interface member that has a body is no member of the engine.
            BridgeEngine::class.java.declaredMethods.map { it.name }.filterNot { '$' in it }.toSet(),
        )
        assertEquals(setOf("attach"), EngineGpuPreview::class.java.declaredMethods.map { it.name }.filterNot { '$' in it }.toSet())
        assertEquals(setOf("holds", "present", "close"), GpuSlot::class.java.declaredMethods.map { it.name }.filterNot { '$' in it }.toSet())
    }

    // ---- the GPU feed over an engine's own GPU preview

    /** The failure of a call that must answer: one that never does fails its test instead of holding up the run. */
    private fun failureWithin(body: suspend () -> Unit): FlutterError = CompletableFuture.supplyAsync { failure(body) }.answer()

    /** A GPU engine of the test's own, registered under a noun of its own, and a host with the core's own GPU feeds. */
    private fun gpuDoor(door: BridgeEngine): Pair<CraftBridgeHost, String> {
        val noun = "gpu-door-${doorNouns.incrementAndGet()}"
        EngineRegistry.register(noun) { _, _, _ -> door }
        return host(previews = PreviewHost(surfaces, sender, main, pacers, ParentGpuFeeds(trace), { clock.get() }, trace)) to noun
    }

    /** A preview of the engine [noun] names on [asking], which has drawn its first frame and so holds its sized slot. */
    private fun drawnPreview(
        asking: CraftBridgeHost,
        noun: String,
        handle: Long = pigeon { asking.startEngine(noun, options) },
    ): PreviewMessage =
        created(of = handle, on = asking).also { assertNotNull(pigeon { asking.showPreview(it.preview, 1, source(), 1.0) }.shown) }

    /** The name Dart knows [reason] by: the parent's own, spelled as Swift spells it. */
    private fun nameInDart(reason: GpuRefusal): String =
        reason.name.lowercase().split('_').reduce { name, part -> name + part.replaceFirstChar(Char::uppercase) }

    /** The newest status told of [of]. */
    private fun statusOf(of: PreviewMessage) = events().filter { it.preview == of.preview }.mapNotNull { it.status }.last()

    /**
     * Makes [body]'s call on a thread of its own and answers once the engine holds the present it makes: the hold that
     * lets that present go on, and the call's answer to come.
     */
    private fun <T> heldAt(
        door: GpuStandIn,
        body: () -> T,
    ): Pair<HeldPresent, CompletableFuture<T>> {
        val holding = HeldPresent().also { held -> door.duringPresent = { held.pass() } }
        val calling = CompletableFuture.supplyAsync(body)
        holding.awaitArrival()
        return holding to calling
    }

    @Test fun `an engine that answers preview calls has the GPU feed in a slot of its own, and draws by present alone`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertEquals(PreviewFeedMessage.GPU, preview.feed)
        // A preview starts attached: its own surface's window, the one it was made with, in a slot of its own.
        assertEquals(1, door.slots.size)
        assertTrue(door.presents.isEmpty())
        assertEquals(1, surfaces.made.size)
        assertEquals(preview.textureId, surfaces.made.single().textureId)
        // The first frame gives the surface its size, which replaces its window: that window is attached in a new slot,
        // the slot of the window before is let go, and the frame is drawn into the new one.
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        assertEquals(2, door.slots.size)
        assertTrue(door.slots[0].closed)
        assertEquals(listOf(door.slots[1]), door.held)
        assertEquals(1, door.slots[1].presents.size)
        // From then on a frame is one present into that slot: nothing attaches, nothing lets go, no frame is asked.
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(2, door.slots[1].presents.size)
        assertEquals(2, door.slots.size)
        assertEquals(1, door.closes.get())
        assertEquals(0, door.frames.get())
        assertTrue(surfaces.made.single().posts.isEmpty())
        // Every call of the feed was asked on the turn that a long job answers at once.
        assertEquals(setOf(PreviewTurn.UNLESS_BUSY), door.turns.toSet())
        // The status names the feed that drew the frame shown.
        assertEquals(PreviewFeedMessage.GPU, events().mapNotNull { it.status }.last().feed)
    }

    @Test fun `a present whose surface showed nothing counts as replaced, not drawn`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        // The surface now holds every buffer to its own use: the present renders the frame and answers that the
        // surface showed nothing, as a present does when no buffer frees for it within its second.
        door.presentAnswers.add(Presented.SKIPPED)
        // A frame that reached no visible surface is no one's report: its request answers with no frame, as one a newer
        // request replaced does, and the picture the surface still shows keeps its own report.
        assertEquals(PreviewAnswerMessage(null, emptyList()), pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) })
        assertEquals(2, door.presents.size)
        val still = pigeon { asking.shownPreview(preview.preview) }.shown!!
        assertEquals(1L, still.token)
        assertEquals(1.0, still.seconds, 0.0)
        assertEquals(listOf(1L), events().mapNotNull { it.shown }.map { it.token })
        // The shown count stands at the frame the surface showed; nothing more is told at once: counts come with
        // the next send, once their second has passed.
        assertEquals(1L, taken())
        // The present after it is shown, and counts as drawn; the skipped frame stays counted as replaced.
        clock.addAndGet(1_000_000)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 3, source(), 3.0) }.shown)
        assertEquals(2L, taken())
        assertEquals(3L, shownReport()!!.token)
        // The second the skipped present waited for is over: its counts go with the send that now comes due.
        main.advance(1_000)
        // One send carries the counts as they stand, the skipped present's replacement among them.
        assertEquals(listOf(1L, 2L), events().mapNotNull { it.stats?.drawn })
        assertEquals(1L, events().mapNotNull { it.stats }.last().replaced)
    }

    @Test fun `a present that showed nothing after a refusal keeps the preview lost with it, and only a shown frame makes it ready`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        door.presentFailures.add(GpuException("the device failed", "the device failed", GpuRefusal.DEVICE_ERROR))
        assertEquals("gpu", failure { asking.showPreview(preview.preview, 2, source(), 2.0) }.code)
        val lost = statusOf(preview)
        assertEquals(PreviewStateMessage.LOST, lost.state)
        assertEquals("deviceError", lost.failure!!.reason)
        // The engine answers the next present and the surface shows nothing of it: the texture is as it was, and so is
        // what Dart is told of it.
        door.presentAnswers.add(Presented.SKIPPED)
        assertNull(pigeon { asking.showPreview(preview.preview, 3, source(), 3.0) }.shown)
        assertEquals(3, door.presentsBegun.get())
        assertEquals(lost, statusOf(preview))
        assertNotNull(pigeon { asking.showPreview(preview.preview, 4, source(), 4.0) }.shown)
        assertEquals(PreviewStateMessage.READY, statusOf(preview).state)
        assertNull(statusOf(preview).failure)
    }

    @Test fun `a preview none of whose presents showed anything is still starting, and its first shown frame makes it ready`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        door.presentAnswers.add(Presented.SKIPPED)
        assertNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        assertEquals(emptyList<PreviewStateMessage>(), states())
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(listOf(PreviewStateMessage.READY), states())
    }

    @Test fun `a picture drawn again on the return that shows nothing leaves the preview lost until a frame is shown`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        main.call { surface.watching!!.onSurfaceCleanup() }
        repeat(2) { door.presentAnswers.add(Presented.SKIPPED) }
        main.call { surface.watching!!.onSurfaceAvailable() }
        // The show waits for the picture drawn again, and shows nothing itself, so what is told by its answer is what
        // the picture left.
        assertNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(3, door.presents.size)
        assertEquals(PreviewStateMessage.LOST, statusOf(preview).state)
        assertNull(statusOf(preview).failure)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 3, source(), 3.0) }.shown)
        assertEquals(PreviewStateMessage.READY, statusOf(preview).state)
    }

    @Test fun `a play's refusal after a first frame that showed nothing is told while the preview is still starting`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        val played = CompletableFuture.supplyAsync { pigeon { asking.playPreview(preview.preview, 1, source(), play()) } }
        eventually("the pacer starts") { pacers.started.size == 1 }
        door.presentAnswers.add(Presented.SKIPPED)
        assertTrue(vsync(T0, drawsFrame = false))
        played.answer()
        // The surface is not what fails, so the refusal is no loss: the play it ended has no call left to tell it.
        door.presentFailures.add(InvalidParamsException("`frame`: an unknown comp", "the request is refused"))
        pacers.vsync(T0 + FRAME_MICROS)
        eventually("the play's refusal is told") { events().any { it.status?.failure != null } }
        val told = events().mapNotNull { it.status }.single()
        assertEquals(PreviewStateMessage.STARTING, told.state)
        assertEquals("invalidParams", told.failure!!.kind)
        assertTrue(pacers.started.single().stopped)
    }

    @Test fun `a play that ends as the one before it did has its end answered, and the status is not told again`() {
        val ends =
            listOf<Pair<String, (GpuStandIn, Long) -> Unit>>(
                "a refusal" to { door, at ->
                    door.presentFailures.add(InvalidParamsException("`frame`: an unknown comp", "the request is refused"))
                    pacers.vsync(at)
                },
                "a loss" to { door, at ->
                    door.presentFailures.add(GpuException("the device failed", "the device failed", GpuRefusal.DEVICE_ERROR))
                    pacers.vsync(at)
                },
                "a trip off the screen" to { _, _ -> main.call { surface.watching!!.onSurfaceCleanup() } },
            )
        for ((why, end) in ends) {
            val door = GpuStandIn()
            val (asking, noun) = gpuDoor(door)
            val preview = drawnPreview(asking, noun)
            val before = statusOf(preview)
            for (token in 2L..3L) {
                val at = T0 + token * 1_000_000
                val pacer = pacers.started.size
                val started = CompletableFuture.supplyAsync { pigeon { asking.playPreview(preview.preview, token, source(), play()) } }
                eventually("the pacer starts") { pacers.started.size == pacer + 1 }
                // Its first frame shows nothing, so the status the play before it ended with stands.
                door.presentAnswers.add(Presented.SKIPPED)
                pacers.vsync(at)
                started.answer()
                val ended = endOf(preview, token, asking)
                end(door, at + FRAME_MICROS)
                ended.answer()
                if (why == "a trip off the screen") {
                    val presents = door.presentsBegun.get()
                    door.presentAnswers.add(Presented.SKIPPED)
                    main.call { surface.watching!!.onSurfaceAvailable() }
                    eventually("the picture is drawn again") { door.presents.size > presents }
                }
            }
            val told = events().filter { it.preview == preview.preview }.mapNotNull { it.status }
            assertEquals("$why, told twice: $told", 2, told.size)
            assertEquals(before, told.first())
            assertEquals(why, if (why == "a refusal") PreviewStateMessage.READY else PreviewStateMessage.LOST, told.last().state)
        }
    }

    @Test fun `a play's start is answered after the status the play before it ended with, whatever its own first frame tells`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val first = played(preview, token = 2, on = asking)
        pacers.vsync(T0)
        first.answer()
        main.settle()
        val heard = CopyOnWriteArrayList<String>()
        val held = holdMain(heard)
        try {
            val pacer = pacers.started.last()
            door.presentFailures.add(InvalidParamsException("`frame`: an unknown comp", "the request is refused"))
            pacers.vsync(T0 + FRAME_MICROS)
            eventually("the refusal ends the play") { pacer.stopped }
            // The newer play's first frame shows nothing, so nothing of its own is told, and Dart takes its start for
            // the end of the play before it.
            door.presentAnswers.add(Presented.SKIPPED)
            val newer = answeredHeard(heard) { played(preview, token = 3, on = asking).answer() }
            eventually("the newer play's pacer starts") { pacers.started.last() !== pacer }
            pacers.vsync(T0 + 1_000_000)
            answerWaitsForMain(newer)
            assertEquals(T0 + 1_000_000, releaseAndWeigh(held, heard, newer).startMicros)
            assertNotNull(statusOf(preview).failure)
        } finally {
            held.open()
        }
    }

    @Test fun `an answer names each request the preview has let go of once, when it is neither shown nor drawn again`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)

        fun released(token: Long) = pigeon { asking.showPreview(preview.preview, token, source(), token.toDouble()) }.released
        assertEquals(emptyList<Long>(), released(1))
        // The surface shows nothing of the second: the first is still shown, and the second is the picture drawn again.
        door.presentAnswers.add(Presented.SKIPPED)
        assertEquals(emptyList<Long>(), released(2))
        assertEquals(emptyList<Long>(), pigeon { asking.shownPreview(preview.preview) }.released)
        // The fourth is shown and drawn again: the first and the second have left both places.
        assertEquals(listOf(1L, 2L), released(4))
        assertEquals(emptyList<Long>(), pigeon { asking.stopPreview(preview.preview, 5) }.released)
    }

    @Test fun `a show or a play the preview refuses never becomes its, so no answer names it`() {
        val preview = created()
        show(preview, 1.0, token = 1)
        // The engine refuses the frame of the second, and the first frame of the third.
        assertEquals("notFound", failure { host.showPreview(preview.preview, 2, source(fail = "notFound"), 2.0) }.code)
        val refused = played(preview, token = 3, source = source(fail = "notFound"))
        pacers.vsync(T0)
        assertEquals("notFound", (runCatching { refused.answer() }.exceptionOrNull()!!.cause as FlutterError).code)
        // The fourth reaches the preview after the stop asked after it. No answer before it or after it names one.
        assertEquals(emptyList<Long>(), pigeon { host.stopPreview(preview.preview, 5) }.released)
        assertEquals("preview-play-ended", failure { host.playPreview(preview.preview, 4, source(), play()) }.code)
        assertEquals(emptyList<Long>(), pigeon { host.shownPreview(preview.preview) }.released)
    }

    @Test fun `each play's answer lets go of the play before it, so what the preview holds does not grow with its plays`() {
        val preview = created()
        // Only each play's own answer is waited for: an answer to a question for the newest frame would let go too.
        val released =
            (1L..5L).map { token ->
                val starting = played(preview, play(from = token.toDouble()), token = token, source = source(width = 1000 + token.toInt()))
                pacers.vsync(T0 + token * 1_000_000)
                starting.answer().released
            }
        assertEquals(listOf(emptyList(), listOf(1L), listOf(2L), listOf(3L), listOf(4L)), released)
        assertEquals(emptyList<Long>(), pigeon { host.shownPreview(preview.preview) }.released)
    }

    @Test fun `the request whose present showed nothing is drawn again, and its shown redraw is reported`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(width = 1080, height = 1920), 1.0) }.shown)
        door.presentAnswers.add(Presented.SKIPPED)
        assertNull(pigeon { asking.showPreview(preview.preview, 2, source(width = 540, height = 960), 2.0) }.shown)
        // The surface still shows the first picture; the skipped request stands as the picture the preview draws
        // again, though it has no report of its own.
        assertEquals(1L, shownReport()!!.token)
        // A new size draws the last picture the app asked for again: the skipped request's own, under its token.
        pigeon { asking.sizePreview(preview.preview, size(270, 480)) }
        eventually("the redraw draws the skipped request's picture again") { shownReport()!!.token == 2L }
        val redrawn = shownReport()!!
        assertEquals(2.0, redrawn.seconds, 0.0)
        assertEquals(2L, redrawn.drawn)
        // The skipped present told no report of itself: the shown events name the two frames the surface showed.
        assertEquals(listOf(1L, 2L), events().mapNotNull { it.shown }.map { it.token })
    }

    @Test fun `a frame of a play whose present showed nothing starts the play and tells nothing of itself`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        val played =
            CompletableFuture.supplyAsync {
                pigeon { asking.playPreview(preview.preview, 3, source(), play(from = 1.0)) }
            }
        eventually("the pacer starts") { pacers.started.size == 1 }
        door.presentAnswers.add(Presented.SKIPPED)
        assertTrue(vsync(T0, drawsFrame = false))
        // The first frame reached no visible surface: it starts the play all the same, reports nothing, and leaves
        // the earlier picture's report standing.
        assertEquals(T0, played.answer().startMicros)
        assertEquals(2, door.presents.size)
        assertEquals(1L, shownReport()!!.token)
        assertEquals(listOf(1L), events().mapNotNull { it.shown }.map { it.token })
        assertTrue(vsync(T0 + 33_334))
        assertEquals(3L, shownReport()!!.token)
        assertEquals(listOf(1L, 3L), events().mapNotNull { it.shown }.map { it.token })
    }

    @Test fun `a play none of whose presents showed anything starts at its first frame and tells none of them`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        // From here on the surface shows nothing of any frame of the play, to its end.
        repeat(3) { door.presentAnswers.add(Presented.SKIPPED) }
        val played =
            CompletableFuture.supplyAsync {
                pigeon { asking.playPreview(preview.preview, 3, source(), play(until = 1.0)) }
            }
        eventually("the pacer starts") { pacers.started.size == 1 }
        assertTrue(vsync(T0, drawsFrame = false))
        eventually("the first frame is presented") { door.presents.size == 2 }
        assertTrue(vsync(T0 + 500_000, drawsFrame = false))
        eventually("the second frame is presented") { door.presents.size == 3 }
        // The play reaches the end it holds: once its frame there is presented its pacer wants no more vsyncs, and
        // nothing more is.
        assertTrue(vsync(T0 + 1_000_000, drawsFrame = false))
        eventually("the pacer wants no more") { !pacers.vsync(T0 + 2_000_000) }
        assertEquals(4, door.presents.size)
        // The play started at its first frame, which the native side took though the surface showed nothing of it.
        assertEquals(T0, played.answer().startMicros)
        // None of its frames is anyone's report: the earlier picture keeps its own, and no frame of the play is told.
        assertEquals(1L, shownReport()!!.token)
        assertEquals(listOf(1L), events().mapNotNull { it.shown }.map { it.token })
    }

    @Test fun `a wrapper of the engine written with by keeps the GPU feed`() {
        val door = GpuStandIn()
        val wrapper = object : BridgeEngine by door, PreviewRequests by door {}
        val (asking, noun) = gpuDoor(wrapper)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        assertEquals(PreviewFeedMessage.GPU, preview.feed)
        assertNotNull(pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown)
        assertEquals(1, door.presents.size)
        assertEquals(0, door.frames.get())
    }

    @Test fun `the GPU feed lets its slot go in the cleanup's own call, and attaches the surface in a new slot when it is back`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        drawnPreview(asking, noun)
        val drawn = door.held.single()
        main.call { surface.watching!!.onSurfaceCleanup() }
        // The slot was let go before the cleanup returned: its end is handed to the engine, and nothing waits for it.
        assertTrue(drawn.closed)
        assertTrue(door.held.isEmpty())
        assertEquals(PreviewStateMessage.LOST, states().last())
        main.call { surface.watching!!.onSurfaceAvailable() }
        eventually("the return is told") { states().last() == PreviewStateMessage.READY }
        // The picture is drawn again into a new slot of the surface's window, and into no other.
        val back = door.held.single()
        assertNotSame(drawn, back)
        assertEquals(1, back.presents.size)
        assertEquals(1, drawn.presents.size)
        assertEquals(0, door.frames.get())
    }

    @Test fun `a new size attaches the window that size made in a new slot, lets the one before go, and draws there`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val before = door.held.single()
        assertEquals(size(270, 480), pigeon { asking.sizePreview(preview.preview, size(270, 480)) })
        // At rest the size change sizes the surface and draws the last shown request again.
        eventually("the last request drawn again at the new size") { door.presents.size == 2 }
        assertEquals(listOf(PixelSize(540, 960), PixelSize(270, 480)), surfaces.made.single().sizes)
        assertTrue(before.closed)
        val after = door.held.single()
        assertNotSame(before, after)
        assertNotSame(before.window, after.window)
        assertEquals(1, after.presents.size)
        assertTrue(states().none { it == PreviewStateMessage.LOST })
    }

    @Test fun `a present refused for any reason the parent gives is answered by that refusal, with no retry, and the next frame draws`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val slots = door.slots.toList()
        var token = 1L
        for (reason in GpuRefusal.entries) {
            val presents = door.presentsBegun.get()
            val refusal = GpuException("the detail of $reason", "the words of $reason", reason)
            door.presentFailures.add(refusal)
            val refused = ++token
            val error = failure { asking.showPreview(preview.preview, refused, source(), refused.toDouble()) }
            // The engine's own refusal, in its kind and its words and with its reason: one present was asked, and
            // nothing was tried in its place, no other slot, no other window and no frame.
            assertEquals("gpu", error.code)
            assertEquals(refusal.message, error.message)
            assertEquals(mapOf("detail" to refusal.detail, "reason" to nameInDart(reason)), error.details)
            assertEquals(presents + 1, door.presentsBegun.get())
            assertEquals(slots, door.slots.toList())
            assertEquals(0, door.frames.get())
            // The preview is lost with that refusal until a frame draws: the next one, into the same slot, clears it.
            val lost = events().mapNotNull { it.status }.last()
            assertEquals(PreviewStateMessage.LOST, lost.state)
            assertEquals(refusal.message, lost.failure!!.message)
            assertEquals(nameInDart(reason), lost.failure!!.reason)
            assertTrue(trace.notes.any { "the words of $reason" in it })
            val next = ++token
            assertNotNull(pigeon { asking.showPreview(preview.preview, next, source(), next.toDouble()) }.shown)
            assertEquals(PreviewStateMessage.READY, states().last())
            assertEquals(slots, door.slots.toList())
        }
    }

    @Test fun `a GPU feed whose device is gone says lost with the engine's own kind, and draws through no other feed`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val slots = door.slots.size
        // The device goes with no word: every present into the slot is refused.
        door.presentBroken = GpuException("the consumer is gone", "the surface's consumer is gone", GpuRefusal.SURFACE_LOST)
        val error = failure { asking.showPreview(preview.preview, 2, source(), 2.0) }
        assertEquals("gpu", error.code)
        val lost = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.LOST, lost.state)
        assertEquals("gpu", lost.failure!!.kind)
        // One present was asked, and no frame was drawn in its place, in this feed or any other.
        assertEquals(1, door.presents.size)
        assertEquals(2, door.presentsBegun.get())
        assertEquals(slots, door.slots.size)
        assertEquals(0, door.frames.get())
        assertTrue(surfaces.made.single().posts.isEmpty())
        // The lost preview still lets its slot go when the platform takes its surface.
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertTrue(door.held.isEmpty())
    }

    @Test fun `a lost GPU feed's failure keeps the engine's kind with its text held to the limit`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
        pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }
        val long = "x".repeat(MAX_FAILURE_TEXT_BYTES * 2)
        door.presentBroken = GpuException(long, long)
        val error = failure { asking.showPreview(preview.preview, 2, source(), 2.0) }
        assertEquals("gpu", error.code)
        assertTrue(error.message!!.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
        val lost = events().mapNotNull { it.status }.last().failure!!
        assertEquals("gpu", lost.kind)
        assertTrue(lost.message.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
        assertTrue(lost.detail!!.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
    }

    @Test fun `a request the engine refuses fails that show alone, with the status as it was`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val slots = door.slots.toList()
        val held = door.held
        door.presentFailures.add(InvalidParamsException("`frame`: an unknown field", "the request is refused"))
        assertEquals("invalidParams", failure { asking.showPreview(preview.preview, 2, source(), 2.0) }.code)
        assertEquals(slots, door.slots.toList())
        assertEquals(held, door.held)
        assertEquals(PreviewStateMessage.READY, states().last())
        assertNotNull(pigeon { asking.showPreview(preview.preview, 3, source(), 3.0) }.shown)
    }

    @Test fun `a present refused as the surface is taken attaches nothing while it is gone, and the return draws it`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val slots = door.slots.size
        door.presentFailures.add(GpuException("the consumer is gone", "the surface's consumer is gone", GpuRefusal.SURFACE_LOST))
        door.duringPresent = { main.call { surface.watching!!.onSurfaceCleanup() } }
        val drawing = showing(preview, 2.0, 2, on = asking)
        // The refusal met a surface no longer the draw's: the frame is not written, and the draw has ended once it says so.
        eventually("the draw has ended unwritten") { trace.notes.any { it.startsWith("a frame was not written") } }
        assertEquals(PreviewStateMessage.LOST, states().last())
        assertNull(events().mapNotNull { it.status }.last().failure)
        assertEquals(slots, door.slots.size)
        assertTrue(door.held.isEmpty())
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertNotNull(drawing.answer())
        assertEquals(slots + 1, door.slots.size)
        assertEquals(2, door.presents.size)
    }

    @Test fun `an attach refused for a new window loses the preview with that refusal at once, and the next frame attaches again`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        door.refusesAttach = GpuException("no window yet", "the engine cannot take this window", GpuRefusal.SURFACE_REFUSED)
        val before = door.attachAttempts.get()
        // A new size replaces the window, so the picture drawn again attaches, and the engine refuses it.
        pigeon { asking.sizePreview(preview.preview, size(270, 480)) }
        eventually("the refusal lost the preview") { states().last() == PreviewStateMessage.LOST }
        // The window as it is, once: no other window is tried.
        assertEquals(1, door.attachAttempts.get() - before)
        val lost = events().mapNotNull { it.status }.last().failure!!
        assertEquals("gpu", lost.kind)
        assertEquals("the engine cannot take this window", lost.message)
        assertEquals("surfaceRefused", lost.reason)
        // Nothing is being drawn now: a frame asked next is drawn at once, by one attach of its own. A picture asked
        // for again and again would be drawing still, and this frame would wait for it, and count its attaches too.
        door.refusesAttach = null
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(2, door.attachAttempts.get() - before)
    }

    @Test fun `a surface no longer live as it is attached loses the preview with the engine's refusal, which has no reason of the GPU's`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        door.dropSlots()
        door.refusesAttach = deadWindow
        assertEquals("invalidParams", failure { asking.showPreview(preview.preview, 2, source(), 2.0) }.code)
        val lost = statusOf(preview)
        assertEquals(PreviewStateMessage.LOST, lost.state)
        assertEquals("invalidParams", lost.failure!!.kind)
        assertNull(lost.failure!!.reason)
    }

    @Test fun `a slot the engine let go is attached again by the next frame, which draws and tells of no loss`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val drawn = door.held.single()
        // The device was lost as the GPU started, and every slot with it, and the engine has another to attach to.
        door.dropSlots()
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        val now = door.held.single()
        assertNotSame(drawn, now)
        assertSame(drawn.window, now.window)
        assertEquals(1, now.presents.size)
        assertEquals(1, drawn.presents.size)
        assertNull(statusOf(preview).failure)
        assertTrue(states().none { it == PreviewStateMessage.LOST })
    }

    @Test fun `a slot the engine let go with its GPU is attached again by the next frame, whose refusal loses the preview until a frame draws`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val drawn = door.held.single()
        // The engine gives its GPU up, and every slot with it, and has no device to attach to meanwhile.
        door.dropSlots()
        door.refusesAttach = GpuException("no device", "the engine renders on the CPU", GpuRefusal.NO_DEVICE)
        val attaches = door.attachAttempts.get()
        assertEquals("the engine renders on the CPU", failure { asking.showPreview(preview.preview, 2, source(), 2.0) }.message)
        // The engine answered that the slot holds its surface no more, so the draw attached the window anew, once, and
        // presented nothing into the slot let go.
        assertEquals(attaches + 1, door.attachAttempts.get())
        assertEquals(1, drawn.presents.size)
        assertTrue(drawn.closed)
        assertEquals(PreviewStateMessage.LOST, states().last())
        // The GPU is back: the next frame attaches the window in a new slot and draws there.
        door.refusesAttach = null
        assertNotNull(pigeon { asking.showPreview(preview.preview, 3, source(), 3.0) }.shown)
        assertEquals(PreviewStateMessage.READY, states().last())
        val back = door.held.single()
        assertNotSame(drawn, back)
        assertSame(drawn.window, back.window)
        assertEquals(1, back.presents.size)
    }

    @Test fun `a picture whose request a GPU engine refuses as it is drawn again is the error of a ready status, and the next frame clears it`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        // The surface is fine and the engine refuses the request itself, so nothing is tried in its place.
        door.presentBroken = InvalidParamsException("`frame`: an unknown comp", "the request is refused")
        pigeon { asking.sizePreview(preview.preview, size(270, 480)) }
        eventually("the refusal is told") { events().mapNotNull { it.status }.last().failure != null }
        val told = events().mapNotNull { it.status }.last()
        assertEquals(PreviewStateMessage.READY, told.state)
        assertEquals("invalidParams", told.failure!!.kind)
        assertEquals(2, door.presentsBegun.get())
        door.presentBroken = null
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(3, door.presentsBegun.get())
        assertNull(events().mapNotNull { it.status }.last().failure)
    }

    /** What an engine with no device refuses an attach with, which puts the preview on the frame feed. */
    private val noDevice = GpuException("no device", "the engine has no device", GpuRefusal.NO_DEVICE)

    /** What an engine refuses the attach of a surface with that is no longer live. */
    private val deadWindow = InvalidParamsException("the surface is not a live window", "the surface is not a live window")

    /**
     * Waits until the frame at [seconds] has been asked for twice more while the engine runs its long job: once more
     * after a refusal. So what asks for it has reached the preview, which a call on a thread of its own may not have.
     */
    private fun askedAgain(
        door: GpuStandIn,
        seconds: Double,
    ) {
        fun asked() = door.seconds.count { it == seconds }
        val before = asked()
        eventually("the frame at $seconds is asked for again while the job runs") { asked() >= before + 2 }
    }

    @Test fun `a frame asked for during a long job is drawn once the job has ended, the newest in the place of those before it`() {
        // Refused at its request, where the engine answers that, and at its slot, where a plugin's requests ask
        // nothing.
        for (answers in listOf(true, false)) {
            val door = GpuStandIn().apply { answersRequests = answers }
            val (asking, noun) = gpuDoor(door)
            val preview = drawnPreview(asking, noun)
            val before = door.taken.size
            val newest =
                door.duringJob {
                    val first = showing(preview, 2.0, 2, on = asking)
                    askedAgain(door, 2.0)
                    assertFalse(first.isDone)
                    showing(preview, 3.0, 3, on = asking).also {
                        assertNull(first.answer())
                        askedAgain(door, 3.0)
                        assertFalse(it.isDone)
                    }
                }
            assertEquals(3.0, newest.answer()!!.seconds, 0.0)
            // Until the job had ended the engine heard of requests at most, each refused, and it drew one frame after.
            val present = "present ${door.held.single().number}"
            val heard = door.taken.drop(before).dropWhile { it == "request" }
            assertEquals(listOfNotNull("job ended", "request".takeIf { answers }, present), heard)
            assertTrue(events().mapNotNull { it.status }.all { it.failure == null })
            assertEquals(setOf(PreviewTurn.UNLESS_BUSY), door.turns.toSet())
        }
    }

    @Test fun `a stop and an end asked during a long job are answered while it runs, on either feed`() {
        for (feed in PreviewFeedMessage.entries) {
            // Of a plugin's requests that ask the engine nothing, the `frame` feed's frame is the first call to meet the
            // job, and it takes no turn: it waits the job out, and a stop with it.
            val door = GpuStandIn().apply { answersRequests = true }
            if (feed == PreviewFeedMessage.FRAME) door.refusesAttach = noDevice
            val (asking, noun) = gpuDoor(door)
            val preview = drawnPreview(asking, noun)
            assertEquals(feed, preview.feed)
            val started = played(preview, token = 2, on = asking)
            assertTrue(vsync(T0))
            started.answer()
            door.duringJob { job ->
                assertTrue(pacers.vsync(T0 + FRAME_MICROS))
                val stopping = CompletableFuture.supplyAsync { pigeon { asking.stopPreview(preview.preview, 3) }.shown }
                assertEquals(0.0, stopping.answer()!!.seconds, 0.0)
                val waiting = showing(preview, 2.0, 4, on = asking)
                askedAgain(door, 2.0)
                CompletableFuture.supplyAsync { pigeon { asking.endPreview(preview.preview) } }.answer()
                assertNull(waiting.answer())
                assertFalse(job.isCompleted)
            }
        }
    }

    /** How many frames [of] counts as replaced. The counts are told once a second, so a second passes first. */
    private fun replacedOf(of: PreviewMessage): Long {
        main.advance(STATS_MILLIS)
        return events().filter { it.preview == of.preview }.mapNotNull { it.stats }.last().replaced
    }

    /**
     * Tells the pacer of the vsync at [micros], whose frame of a play on [preview] a long job of [door] refuses as
     * busy, and holds the play to wanting the next and the preview to counting the frame as skipped.
     */
    private fun refusedAt(
        door: GpuStandIn,
        preview: PreviewMessage,
        micros: Long,
    ) {
        val refused = door.refusedBusy.get()
        val skipped = replacedOf(preview)
        assertTrue(pacers.vsync(micros))
        eventually("the frame chosen at $micros is skipped") { replacedOf(preview) == skipped + 1 }
        assertEquals(refused + 1, door.refusedBusy.get())
    }

    @Test fun `a play goes on through a long job of the engine's, its frames skipped, and draws the one its clock has come to once the job has ended`() {
        // Refused at its request, where the engine answers that, and at its slot, where a plugin's requests ask
        // nothing.
        for (answers in listOf(true, false)) {
            val door = GpuStandIn().apply { answersRequests = answers }
            val (asking, noun) = gpuDoor(door)
            val preview = drawnPreview(asking, noun)
            val started = played(preview, token = 2, on = asking)
            assertTrue(vsync(T0))
            started.answer()
            val ended = endOf(preview, 2, on = asking)
            val presents = door.presents.size
            door.duringJob {
                // The second vsync is of the first one's frame: the engine drew none of it, so it is chosen again.
                for (at in listOf(FRAME_MICROS, FRAME_MICROS + FRAME_MICROS / 2, 2 * FRAME_MICROS)) refusedAt(door, preview, T0 + at)
            }
            assertEquals(presents, door.presents.size)
            assertTrue(vsync(T0 + 10 * FRAME_MICROS))
            assertEquals(10.0 / 30, shownReport()!!.seconds, 0.0)
            assertFalse(ended.isDone)
            assertNull(statusOf(preview).failure)
            pigeon { asking.stopPreview(preview.preview, 3) }
            ended.answer()
        }
    }

    @Test fun `a play that reaches the end it holds during a long job asks for its frame there until the engine draws it, and no more after`() {
        val door = GpuStandIn().apply { answersRequests = true }
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val started = played(preview, play(until = 1.0), token = 2, on = asking)
        assertTrue(vsync(T0))
        started.answer()
        val presents = door.presents.size
        door.duringJob { for (at in listOf(1_000_000L, 2_000_000L)) refusedAt(door, preview, T0 + at) }
        eventually("the pacer wants no more") { !pacers.vsync(T0 + 3_000_000) }
        assertEquals(1.0, shownReport()!!.seconds, 0.0)
        assertEquals(presents + 1, door.presents.size)
        assertNull(statusOf(preview).failure)
    }

    @Test fun `a play asked during a long job starts with the first frame the engine draws once the job has ended, and one stopped before that never does`() {
        val door = GpuStandIn().apply { answersRequests = true }
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val started =
            door.duringJob {
                val stopped = played(preview, token = 2, on = asking)
                refusedAt(door, preview, T0)
                pigeon { asking.stopPreview(preview.preview, 3) }
                val error = runCatching { stopped.answer() }.exceptionOrNull()!!.cause as FlutterError
                assertEquals("preview-play-ended", error.code)
                played(preview, token = 4, on = asking).also {
                    refusedAt(door, preview, T0)
                    assertFalse(it.isDone)
                }
            }
        assertTrue(vsync(T0 + 5 * FRAME_MICROS))
        assertEquals(T0, started.answer().startMicros)
        assertEquals(5.0 / 30, shownReport()!!.seconds, 0.0)
    }

    @Test fun `a frame that a stopped play left with the engine is counted nowhere when it is refused as busy`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val started = played(preview, token = 2, on = asking)
        assertTrue(vsync(T0))
        started.answer()
        door.presentFailures.add(BusyException("export", "the engine is running export"))
        val present = Gate().also { gate -> door.duringPresent = { gate.pass() } }
        assertTrue(pacers.vsync(T0 + FRAME_MICROS))
        present.awaitArrival()
        val stopping = CompletableFuture.supplyAsync { pigeon { asking.stopPreview(preview.preview, 3) } }
        // The play is over while the engine has its frame, for which the stop's own answer waits.
        endOf(preview, 2, on = asking).answer()
        assertFalse(stopping.isDone)
        present.open()
        stopping.answer()
        assertTrue(door.presentFailures.isEmpty())
        assertEquals(0L, replacedOf(preview))
        assertNull(statusOf(preview).failure)
    }

    @Test fun `a picture drawn again while the engine runs a long job is drawn once it has ended, or the show asked meanwhile in its place`() {
        for (asksToo in listOf(false, true)) {
            val door = GpuStandIn().apply { answersRequests = true }
            val (asking, noun) = gpuDoor(door)
            val preview = drawnPreview(asking, noun)
            val presents = door.presentsBegun.get()
            val drawing =
                door.duringJob {
                    pigeon { asking.sizePreview(preview.preview, size(270, 480)) }
                    askedAgain(door, 1.0)
                    // The show has to take the picture's place while the job runs: one that came later would find the
                    // picture drawn, and be a present of its own.
                    if (asksToo) showing(preview, 2.0, 2, on = asking).also { askedAgain(door, 2.0) } else null
                }
            assertEquals(if (asksToo) 2.0 else null, drawing?.answer()?.seconds)
            eventually("the texture's picture is drawn") { door.presentsBegun.get() > presents }
            assertEquals(presents + 1, door.presentsBegun.get())
            assertEquals(PixelSize(270, 480), surface.sizes.last())
            assertNull(statusOf(preview).failure)
        }
    }

    @Test fun `a frame feed asks no frame of an engine that runs a long job, and draws the one asked for once the job has ended`() {
        val door = GpuStandIn().apply { answersRequests = true }
        door.refusesAttach = noDevice
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        assertEquals(PreviewFeedMessage.FRAME, preview.feed)
        val drawing =
            door.duringJob {
                showing(preview, 2.0, 2, on = asking).also {
                    askedAgain(door, 2.0)
                    assertEquals(1, door.frames.get())
                }
            }
        assertEquals(2.0, drawing.answer()!!.seconds, 0.0)
        assertEquals(2, door.frames.get())
    }

    @Test fun `a present the engine holds is waited for as long as it takes, and its frame is the show's answer`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val (holding, drawing) = heldAt(door) { pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown }
        try {
            // The engine takes well over a second to answer this present.
            Thread.sleep(HELD_MILLIS)
        } finally {
            holding.open()
        }
        // What it answers is the show's answer: nothing of the feed's own gave up on it meanwhile.
        assertEquals(2.0, drawing.answer()!!.seconds, 0.0)
        assertEquals(PreviewStateMessage.READY, states().last())
        assertTrue(states().none { it == PreviewStateMessage.LOST })
    }

    @Test fun `ending a preview whose present the engine holds lets its texture go at once, and the present's slot goes as it ends`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val ending = surface
        val drawn = door.held.single()
        val (holding, drawing) = heldAt(door) { pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown }
        try {
            CompletableFuture.supplyAsync { pigeon { asking.endPreview(preview.preview) } }.answer()
            // The texture is gone while the engine still draws into the slot: the slot is the draw's to let go.
            assertTrue(ending.released)
            assertFalse(drawn.closed)
        } finally {
            holding.open()
        }
        // The draw lets its slot go as it ends, and its request answers with no frame, as the end answers it.
        assertNull(drawing.answer())
        assertTrue(drawn.closed)
        assertTrue(door.held.isEmpty())
        assertEquals(0, ending.windowsAskedAfterRelease.get())
    }

    /** A preview of [noun]'s engine made while [door] runs a long job, sized anew then, and a frame asked of it. */
    private fun madeDuringAJob(
        door: GpuStandIn,
        asking: CraftBridgeHost,
        noun: String,
    ): Pair<PreviewMessage, CompletableFuture<PreviewShownMessage?>> {
        val handle = pigeon { asking.startEngine(noun, options) }
        return door.duringJob { job ->
            val preview = CompletableFuture.supplyAsync { created(of = handle, on = asking) }.answer()
            CompletableFuture.supplyAsync { pigeon { asking.sizePreview(preview.preview, size(270, 480)) } }.answer()
            val drawing = showing(preview, 1.0, 1, on = asking)
            askedAgain(door, 1.0)
            assertFalse(job.isCompleted)
            assertTrue(door.slots.isEmpty())
            assertEquals(PreviewFeedMessage.GPU, preview.feed)
            preview to drawing
        }
    }

    @Test fun `a GPU preview made while the engine runs a long job is answered at once, and attached by its first frame once the job has ended`() {
        for (answers in listOf(true, false)) {
            val door = GpuStandIn().apply { answersRequests = answers }
            val (asking, noun) = gpuDoor(door)
            val (preview, drawing) = madeDuringAJob(door, asking, noun)
            assertEquals(1.0, drawing.answer()!!.seconds, 0.0)
            assertEquals(PreviewFeedMessage.GPU, statusOf(preview).feed)
            assertEquals(PixelSize(270, 480), surface.sizes.last())
            assertEquals(1, door.held.single().presents.size)
            // From then on it is the GPU feed of a preview made at any other time: a new size attaches once more, and
            // the platform's taking of the surface lets the slot go.
            pigeon { asking.sizePreview(preview.preview, size(540, 960)) }
            assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
            assertEquals(1, door.held.size)
            main.call { surface.watching!!.onSurfaceCleanup() }
            assertTrue(door.held.isEmpty())
            assertEquals(0, door.frames.get())
        }
    }

    @Test fun `a GPU preview made while the engine runs a long job draws frames on a fresh surface of its texture where the engine then refuses the surface`() {
        val door = GpuStandIn().apply { answersRequests = true }
        door.refusesAttach = noDevice
        val (asking, noun) = gpuDoor(door)
        val made = surfaces.made.size
        val (preview, drawing) = madeDuringAJob(door, asking, noun)
        assertEquals(1.0, drawing.answer()!!.seconds, 0.0)
        assertEquals(PreviewFeedMessage.FRAME, statusOf(preview).feed)
        assertNull(statusOf(preview).failure)
        // Dart has the texture's id by then, so the surface changes under it, before anything is written.
        assertEquals(made + 1, surfaces.made.size)
        assertEquals(listOf("renew", "load", "post"), surface.calls.filter { it in setOf("renew", "load", "post") })
        // Decided once: the engine is not offered the surface again.
        assertNotNull(pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown)
        assertEquals(1, door.attachAttempts.get())
        assertEquals(1, surface.calls.count { it == "renew" })
    }

    /**
     * What [making] a preview began, whose first attach the engine held while [meanwhile] was done to it, and then
     * answered: with a slot, or with [refusal].
     */
    private fun <T> heldAtItsFirstAttach(
        door: GpuStandIn,
        refusal: Exception?,
        making: () -> T,
        meanwhile: (T) -> Unit,
    ): T {
        val attaching = HeldPresent().also { held -> door.duringAttach = { held.pass() } }
        val made = making()
        attaching.awaitArrival()
        try {
            meanwhile(made)
            door.refusesAttach = refusal
        } finally {
            attaching.open()
        }
        return made
    }

    @Test fun `ending a preview whose first attach the engine holds lets its texture go at once, and asks nothing more of it whatever the attach answers`() {
        for (refusal in listOf(null, deadWindow)) {
            val door = GpuStandIn()
            val (asking, noun) = gpuDoor(door)
            val (_, drawing) =
                heldAtItsFirstAttach(door, refusal, { madeDuringAJob(door, asking, noun) }) { (preview, _) ->
                    CompletableFuture.supplyAsync { pigeon { asking.endPreview(preview.preview) } }.answer()
                    assertTrue(surface.released)
                }
            assertNull(drawing.answer())
            // The slot of an attach that came too late goes as the attach ends, and a refused one holds none.
            assertEquals(if (refusal == null) 1 else 0, door.slots.size)
            assertTrue(door.held.isEmpty())
            assertEquals("release", surface.calls.last())
            assertEquals(0, door.presentsBegun.get() + door.frames.get())
        }
    }

    @Test fun `a first attach refused for a surface the platform took meanwhile decides no feed, and the GPU draws once the surface is back`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val (preview, drawing) =
            heldAtItsFirstAttach(door, deadWindow, { madeDuringAJob(door, asking, noun) }) {
                main.call { surface.watching!!.onSurfaceCleanup() }
            }
        eventually("the draw has ended unwritten") { trace.notes.any { it.startsWith("a frame was not written") } }
        door.refusesAttach = null
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(1.0, drawing.answer()!!.seconds, 0.0)
        assertEquals(PreviewFeedMessage.GPU, statusOf(preview).feed)
        assertEquals(0, door.frames.get())
        assertFalse("renew" in surface.calls)
    }

    @Test fun `a surface the platform takes while its preview is being made decides no feed, and the GPU draws once it is back`() {
        for (refusal in listOf(deadWindow, null)) {
            val door = GpuStandIn()
            val (asking, noun) = gpuDoor(door)
            val handle = pigeon { asking.startEngine(noun, options) }
            val making =
                heldAtItsFirstAttach(door, refusal, { CompletableFuture.supplyAsync { created(of = handle, on = asking) } }) {
                    // The platform takes a surface whether or not somebody watches it.
                    main.call { surface.watching?.onSurfaceCleanup() }
                }
            val preview = making.answer()
            assertEquals(PreviewFeedMessage.GPU, preview.feed)
            // The slot of an attach that came too late holds a surface that has gone.
            assertTrue(door.held.isEmpty())
            assertEquals(PreviewStateMessage.LOST, statusOf(preview).state)
            door.refusesAttach = null
            main.call { surface.watching!!.onSurfaceAvailable() }
            assertEquals(1.0, pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown!!.seconds, 0.0)
            assertEquals(PreviewFeedMessage.GPU, statusOf(preview).feed)
            assertEquals(1, door.held.size)
            assertEquals(0, door.frames.get())
            assertFalse("renew" in surface.calls)
        }
    }

    @Test fun `a surface taken before its engine is asked is not offered to it, and the GPU draws once it is back`() {
        for (refusal in listOf(deadWindow, null)) {
            val door = GpuStandIn().apply { refusesAttach = refusal }
            // The platform takes each surface in the moment somebody watches it, which is before the engine is asked.
            val taken =
                PreviewSurfaces {
                    val made = surfaces.make()
                    object : PreviewSurface by made {
                        override fun setCallback(callback: PreviewSurface.Callback?) {
                            made.setCallback(callback)
                            callback?.onSurfaceCleanup()
                        }
                    }
                }
            val asking = host(previews = PreviewHost(taken, sender, main, pacers, ParentGpuFeeds(trace), { clock.get() }, trace))
            val preview = created(of = pigeon { asking.startEngine(gpuDoor(door).second, options) }, on = asking)
            assertEquals(PreviewFeedMessage.GPU, preview.feed)
            assertEquals(0, door.attachAttempts.get())
            door.refusesAttach = null
            main.call { surface.watching!!.onSurfaceAvailable() }
            assertEquals(1.0, pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }.shown!!.seconds, 0.0)
            assertEquals(PreviewFeedMessage.GPU, statusOf(preview).feed)
            assertEquals(1, door.held.size)
            assertEquals(0, door.frames.get())
            assertFalse("renew" in surface.calls)
        }
    }

    @Test fun `an attach the engine fails for another reason fails the create and lets its texture go`() {
        val door = GpuStandIn()
        door.refusesAttach = InternalErrorException("the engine has ended", "the engine has ended")
        val (asking, noun) = gpuDoor(door)
        val handle = pigeon { asking.startEngine(noun, options) }
        assertEquals("internal", failure { asking.createPreview(SESSION, handle, size(540, 960)) }.code)
        assertEquals(1, surfaces.made.size)
        assertTrue(surfaces.made.single().released)
    }

    @Test fun `a cleanup on the main thread waits no longer than its limit for a present the engine holds, whose draw lets the slot go as it ends`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val preview = drawnPreview(asking, noun)
        val drawn = door.held.single()
        val (holding, drawing) = heldAt(door) { pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown }
        try {
            val began = System.nanoTime()
            main.begin { surface.watching!!.onSurfaceCleanup() }.get(WAIT_SECONDS, TimeUnit.SECONDS)
            val millis = (System.nanoTime() - began) / NANOS_IN_A_MILLI
            assertTrue("$millis ms", millis < MAIN_THREAD_BOUND_MILLIS)
            assertEquals(PreviewStateMessage.LOST, states().last())
            assertTrue(trace.notes.any { "lets the engine's slot go as it ends" in it })
            // The draw holds the slot: the cleanup let nothing go under it.
            assertFalse(drawn.closed)
        } finally {
            holding.open()
        }
        // The present answers: its draw finds its surface gone and lets the slot go as it ends, and the frame waits for
        // the surface, whose return draws it into a new slot.
        eventually("the draw let its slot go") { drawn.closed }
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertNotNull(drawing.answer())
        assertNotSame(drawn, door.held.single())
    }

    @Test fun `a detach of the Flutter engine lets every preview's slot go, waiting for no engine beyond each cleanup's limit`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val handle = pigeon { asking.startEngine(noun, options) }
        val previews = List(PREVIEWS_AT_A_DETACH) { drawnPreview(asking, noun, handle) }
        val slots = door.held
        assertEquals(PREVIEWS_AT_A_DETACH, slots.size)
        // The engine holds a present of the first preview through the whole detach.
        val (holding, drawing) = heldAt(door) { runCatching { pigeon { asking.showPreview(previews.first().preview, 2, source(), 2.0) }.shown } }
        try {
            val began = System.nanoTime()
            main.call { asking.detach() }
            val millis = (System.nanoTime() - began) / NANOS_IN_A_MILLI
            assertTrue("$millis ms", millis < MAIN_THREAD_BOUND_MILLIS)
            // Every other preview's slot is let go by the detach itself, and every texture with it.
            assertEquals(slots.take(1), door.held)
            assertTrue(surfaces.made.all { it.released })
        } finally {
            holding.open()
        }
        drawing.answer()
        eventually("the held present's draw let its slot go") { door.held.isEmpty() }
    }

    @Test fun `a preview whose engine ends or whose host detaches while it is being made is refused, and nothing of it is left`() {
        val ends =
            listOf<(CraftBridgeHost, Long) -> Unit>(
                { asking, handle -> pigeon { asking.shutDown(handle) } },
                { asking, _ -> main.call { asking.detach() } },
            )
        for (end in ends) {
            for (refusal in listOf(deadWindow, null)) {
                val door = GpuStandIn()
                val (asking, noun) = gpuDoor(door)
                val handle = pigeon { asking.startEngine(noun, options) }
                val making =
                    heldAtItsFirstAttach(
                        door,
                        refusal,
                        { CompletableFuture.supplyAsync { failure { asking.createPreview(SESSION, handle, size(540, 960)) } } },
                    ) { end(asking, handle) }
                assertEquals("not-started", making.answer().code)
                assertEquals(1, surface.calls.count { it == "release" })
                assertNull(surface.watching)
                assertTrue(door.held.isEmpty())
            }
        }
    }

    @Test fun `a frame that lands as its engine ends leaves the preview unavailable, and so does a surface that comes and goes after it`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val handle = pigeon { asking.startEngine(noun, options) }
        val preview = created(of = handle, on = asking)
        pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }
        val present = Gate().also { gate -> door.duringPresent = { gate.pass() } }
        val drawing = CompletableFuture.supplyAsync { runCatching { pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown } }
        present.awaitArrival()
        pigeon { asking.shutDown(handle) }
        assertEquals(PreviewStateMessage.UNAVAILABLE, states().last())
        present.open()
        drawing.answer()
        // The frame that was under way as the engine ended says nothing of the engine's state any more.
        assertEquals(PreviewStateMessage.UNAVAILABLE, states().last())
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertEquals(PreviewStateMessage.UNAVAILABLE, states().last())
        main.call { surface.watching!!.onSurfaceAvailable() }
        assertEquals(PreviewStateMessage.UNAVAILABLE, states().last())
    }

    @Test fun `a frame that fails as its engine ends leaves the preview unavailable`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val handle = pigeon { asking.startEngine(noun, options) }
        val preview = created(of = handle, on = asking)
        pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }
        val present = Gate().also { gate -> door.duringPresent = { gate.pass() } }
        val drawing = CompletableFuture.supplyAsync { runCatching { pigeon { asking.showPreview(preview.preview, 2, source(), 2.0) }.shown } }
        present.awaitArrival()
        pigeon { asking.shutDown(handle) }
        door.presentBroken = GpuException("the device is gone", "the device is gone")
        present.open()
        drawing.answer()
        assertEquals(PreviewStateMessage.UNAVAILABLE, states().last())
    }

    @Test fun `an engine that refuses the GPU attach draws frames on a fresh surface, and the refusal reaches the log`() {
        for (refusal in listOf(
            GpuException("no device to preview on", "the GPU has no device to preview on"),
            deadWindow,
            UnsupportedException("no library for windows", "no library for windows"),
        )) {
            surfaces.made.clear()
            trace.notes.clear()
            val door = GpuStandIn()
            door.refusesAttach = refusal
            val (asking, noun) = gpuDoor(door)
            val preview = created(of = pigeon { asking.startEngine(noun, options) }, on = asking)
            // The frame feed draws: a refused attach sends the preview to frames for its whole life, and once, in the log.
            assertDrawsFramesAfresh(preview, asking)
            assertEquals(0, door.slots.size)
            assertEquals(1, trace.notes.count { "refused the preview attach" in it })
        }
    }

    @Test fun `an engine that has no GPU preview draws frames, and the log says why once`() {
        val frameless = ScriptedEngine()
        val (asking, noun) = gpuDoor(frameless)
        // No GPU preview is a refusal like any other.
        assertDrawsFramesAfresh(created(of = pigeon { asking.startEngine(noun, options) }, on = asking), asking)
        assertEquals(1, trace.notes.count { "has no GPU preview" in it })
    }

    @Test fun `a CPU-only engine with a GPU preview is never offered it, and frames draw`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val onCpu = pigeon { asking.startEngine(noun, StartMessage(folders = null, gpu = GpuChoiceMessage.CPU_ONLY)) }
        val preview = created(of = onCpu, on = asking)
        assertEquals(PreviewFeedMessage.FRAME, preview.feed)
        assertEquals(0, door.slots.size)
        assertTrue(trace.notes.none { "refused" in it || "has no GPU preview" in it })
    }

    @Test fun `two previews of one engine each attach, draw and let go of their own slot`() {
        val door = GpuStandIn()
        val (asking, noun) = gpuDoor(door)
        val handle = pigeon { asking.startEngine(noun, options) }
        val first = drawnPreview(asking, noun, handle)
        val firstSurface = surface
        val second = drawnPreview(asking, noun, handle)
        val (firstSlot, secondSlot) = door.held
        assertNotSame(firstSlot.window, secondSlot.window)
        // Each preview's frames go into its own slot, with nothing attached or let go between them, however they come.
        val slots = door.slots.size
        for (token in 2L..5L) {
            val preview = if (token % 2 == 0L) first else second
            assertNotNull(pigeon { asking.showPreview(preview.preview, token, source(), token.toDouble()) }.shown)
        }
        assertEquals(slots, door.slots.size)
        assertEquals(listOf(firstSlot, secondSlot), door.held)
        assertEquals(3, firstSlot.presents.size)
        assertEquals(3, secondSlot.presents.size)
        // Neither waits for the other: while the engine holds a present of the first, the second draws.
        val (holding, held) = heldAt(door) { pigeon { asking.showPreview(first.preview, 6, source(), 6.0) }.shown }
        try {
            assertNotNull(showing(second, 7.0, 7, on = asking).answer())
            assertFalse(held.isDone)
            assertEquals(2, door.mostPresentsAtOnce.get())
        } finally {
            holding.open()
        }
        assertNotNull(held.answer())
        // The first's surface goes: its own slot is let go, and the second draws on in its own, attaching nothing.
        main.call { firstSurface.watching!!.onSurfaceCleanup() }
        assertTrue(firstSlot.closed)
        assertEquals(listOf(secondSlot), door.held)
        assertNotNull(pigeon { asking.showPreview(second.preview, 8, source(), 8.0) }.shown)
        assertEquals(slots, door.slots.size)
        assertEquals(PreviewStateMessage.LOST, statusOf(first).state)
        assertEquals(PreviewStateMessage.READY, statusOf(second).state)
        // The second ends: its own slot goes with it.
        pigeon { asking.endPreview(second.preview) }
        assertTrue(secondSlot.closed)
        assertTrue(door.held.isEmpty())
    }

    /** The stand-in engine the host under test started, which says how many preview requests it built. */
    private val made: StandInEngine get() = StandInEngine.newest!!

    private companion object {
        /** The door nouns are the process's, so their count is too: a noun is never two tests' engine. */
        val doorNouns = AtomicInteger()

        const val SESSION = 100L
        const val GONE = 999_999L
        const val START_MICROS = 1_000_000L
        const val T0 = 5_000_000L
        const val FRAME_MICROS = 33_334L
        const val T1 = 9_000_000L
        const val WAIT_SECONDS = 20L

        /** A number no test gives a play. */
        const val UNASKED = 1_000_000_000L
        const val SETTLE_MILLIS = 60L
        const val HELD_MILLIS = 1_500L
        const val MAIN_THREAD_BOUND_MILLIS = 1_000L
        const val PREVIEWS_AT_A_DETACH = 4
        const val NANOS_IN_A_MILLI = 1_000_000L
        const val STATS_MILLIS = 1000L
        const val BRIEFLY_MILLIS = 20L
        const val CYCLES = 100
        const val MILLIS_IN_A_SECOND = 1000.0
        const val MICROS_IN_A_MILLI = 1000L
        const val MICROS_IN_A_SECOND = 1_000_000.0
        val nouns = AtomicInteger()
    }
}
