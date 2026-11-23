package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.GpuFeeds
import io.github.christopherlinnett.dartcraft.MAX_FAILURE_TEXT_BYTES
import io.github.christopherlinnett.dartcraft.PixelSize
import io.github.christopherlinnett.dartcraft.PreviewEventSender
import io.github.christopherlinnett.dartcraft.PreviewFeed
import io.github.christopherlinnett.dartcraft.PreviewFeedMessage
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.PreviewMessage
import io.github.christopherlinnett.dartcraft.PreviewParams
import io.github.christopherlinnett.dartcraft.PreviewPlayMessage
import io.github.christopherlinnett.dartcraft.PreviewShownMessage
import io.github.christopherlinnett.dartcraft.PreviewSizeMessage
import io.github.christopherlinnett.dartcraft.PreviewStateMessage
import io.github.christopherlinnett.dartcraft.PreviewSurface
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.dartcraft.utf8Length
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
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
    ): PreviewMessage = pigeon { on.createPreview(session, of, size(width, height)) }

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
    ): PreviewShownMessage? = pigeon { host.showPreview(preview.preview, token, source, seconds) }

    /** The same call on a thread of its own, for a test that holds it somewhere. */
    private fun showing(
        preview: PreviewMessage,
        seconds: Double,
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
    ): CompletableFuture<PreviewShownMessage?> = CompletableFuture.supplyAsync { show(preview, seconds, token, source) }

    private fun playing(
        preview: PreviewMessage,
        how: PreviewPlayMessage = play(),
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
    ): CompletableFuture<Long> = CompletableFuture.supplyAsync { pigeon { host.playPreview(preview.preview, token, source, how) } }

    /** Starts a play and waits until its pacer is there to tick. */
    private fun played(
        preview: PreviewMessage,
        how: PreviewPlayMessage = play(),
        token: Long = tokens.incrementAndGet(),
        source: ByteArray = source(),
    ): CompletableFuture<Long> {
        val before = pacers.started.size
        return playing(preview, how, token, source).also { eventually("the pacer starts") { pacers.started.size == before + 1 } }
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
        val before = surface.posts.size
        val more = pacers.vsync(micros)
        if (drawsFrame) eventually("the frame chosen at $micros is drawn") { surface.posts.size > before }
        return more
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
        assertNull(pigeon { host.shownPreview(preview.preview) })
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
        assertEquals(listOf(shown), events.mapNotNull { it.shown })
        assertEquals(1L, events.mapNotNull { it.stats }.single().drawn)
        assertTrue(events.all { it.preview == preview.preview })
        assertEquals(shown, pigeon { host.shownPreview(preview.preview) })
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
                listOf(16_777_216 to 16_777_216, 1080 to 1920, 1920 to 1920, 1080 to 1920),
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
        assertNull(show(preview, 1.0, token = 3))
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
        // The write that was under way landed; a request made now waits for the surface.
        assertEquals(2.0, asked.answer()!!.seconds, 0.0)
        val waiting = showing(preview, 3.0)
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(listOf(1.0, 2.0), surface.posts.map { it.seconds })
        assertFalse(waiting.isDone)
        // A frame that landed as the surface went does not make the preview ready again.
        assertEquals(PreviewStateMessage.LOST, states().last())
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
        asked.answer()
        main.call { surface.watching!!.onSurfaceCleanup() }
        main.call { surface.watching!!.onSurfaceCleanup() }
        assertEquals(listOf(PreviewStateMessage.READY, PreviewStateMessage.LOST), states())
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
        assertEquals(T0, started.answer())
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

    @Test fun `a play that reaches an end it holds wants no more vsyncs, and one that loops or has no end always does`() {
        val held = created()
        played(held, play(until = 1.0))
        assertTrue(vsync(T0))
        assertTrue(vsync(T0 + 500_000))
        assertFalse(vsync(T0 + 1_000_000))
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
        val last = pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) }
        assertEquals(0.1, last!!.seconds, 0.0)
        assertTrue(pacers.started.single().stopped)
        // A vsync that was already on its way finds the play over.
        assertFalse(vsync(T0 + 200_000, drawsFrame = false))
        Thread.sleep(SETTLE_MILLIS)
        assertEquals(2, surface.posts.size)
        assertEquals(last, pigeon { host.shownPreview(preview.preview) })
        assertEquals(last, pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) })
    }

    @Test fun `stop waits for the frame of the play that is being drawn, which is told to nobody`() {
        val preview = created()
        played(preview)
        vsync(T0)
        val rendering = Gate().also { surface.loadGate = it }
        pacers.vsync(T0 + 100_000)
        rendering.awaitArrival()
        val stopped = CompletableFuture.supplyAsync { pigeon { host.stopPreview(preview.preview, tokens.incrementAndGet()) } }
        Thread.sleep(SETTLE_MILLIS)
        assertFalse(stopped.isDone)
        surface.loadGate = null
        rendering.open()
        assertEquals(0.1, stopped.answer()!!.seconds, 0.0)
        assertEquals(listOf(0.0), events().mapNotNull { it.shown?.seconds })
    }

    @Test fun `a play that does not report its frames tells none, and still answers the newest when asked`() {
        val preview = created()
        played(preview, play(reportShown = false))
        vsync(T0)
        vsync(T0 + 100_000)
        assertTrue(events().mapNotNull { it.shown }.isEmpty())
        assertEquals(0.1, pigeon { host.shownPreview(preview.preview) }!!.seconds, 0.0)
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
        main.begin { held.pass() }
        held.awaitArrival()
        pacers.vsync(T0 + FRAME_MICROS)
        eventually("the play ends") { pacers.started.single().stopped }
        show(preview, 9.0)
        held.open()
        val told = events().mapNotNull { it.status }
        assertEquals(listOf(null, "gpu", null), told.map { it.failure?.kind })
        assertEquals(List(3) { PreviewStateMessage.READY }, told.map { it.state })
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
        main.begin { held.pass() }
        held.awaitArrival()
        show(first, 1.0)
        show(first, 2.0)
        show(second, 5.0)
        show(first, 3.0)
        held.open()
        val events = events()
        // One event for each preview, in the order they first had something to tell, each with its newest of each.
        assertEquals(listOf(first.preview, second.preview), events.map { it.preview })
        assertEquals(listOf(3.0, 5.0), events.map { it.shown!!.seconds })
        assertEquals(listOf(PreviewStateMessage.READY, PreviewStateMessage.READY), events.map { it.status!!.state })
        assertEquals(1L, events.first().stats!!.drawn)
        assertTrue(told.threads.all { it == PREVIEW_MAIN })
    }

    @Test fun `what is told while nobody listens is dropped, and what a preview that ended had still to tell is forgotten`() {
        val preview = created()
        sender.onCancel(null)
        show(preview, 1.0)
        main.settle()
        sender.onListen(null, told.sink)
        assertTrue(events().isEmpty())
        val held = Gate()
        main.begin { held.pass() }
        held.awaitArrival()
        show(preview, 2.0)
        // The end forgets what the preview had still to tell before it waits for the main thread to let its
        // texture go.
        val ending = CompletableFuture.runAsync { pigeon { host.endPreview(preview.preview) } }
        eventually("the preview is no longer held") { runCatching { pigeon { host.shownPreview(preview.preview) } }.isFailure }
        Thread.sleep(SETTLE_MILLIS)
        held.open()
        ending.answer()
        assertTrue(events().isEmpty())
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
        assertEquals(0.0, pigeon { host.shownPreview(preview.preview) }!!.seconds, 0.0)
        assertEquals(3.0, show(other, 3.0)!!.seconds, 0.0)
        pigeon { host.endPreview(preview.preview) }
    }

    @Test fun `a hundred previews made, drawn, played and ended leave nothing of theirs behind`() {
        repeat(CYCLES) { cycle ->
            val preview = created()
            show(preview, 1.0)
            if (cycle % 2 == 0) {
                played(preview)
                vsync(T0)
            }
            pigeon { host.endPreview(preview.preview) }
            assertEquals("unknown-preview", failure { host.shownPreview(preview.preview) }.code)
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

    @Test fun `an engine that refuses the attach gets the frame feed on a fresh texture, and Dart sees one texture id`() {
        val offered = CopyOnWriteArrayList<PreviewSurface>()
        val refusing = GpuFeeds { _, surface -> null.also { offered.add(surface) } }
        val asking = host(previews = PreviewHost(surfaces, sender, main, pacers, refusing, { clock.get() }, trace))
        val handle = pigeon { asking.startEngine(STAND_IN_NOUN, options) }
        val preview = created(of = handle, on = asking)
        assertEquals(PreviewFeedMessage.FRAME, preview.feed)
        assertEquals(2, surfaces.made.size)
        assertSame(surfaces.made[0], offered.single())
        // The texture that was offered is let go, on the main thread, before the preview is answered.
        assertTrue(surfaces.made[0].released)
        assertEquals(listOf("release"), surfaces.made[0].calls)
        assertEquals(surfaces.made[1].textureId, preview.textureId)
        assertEquals(1.0, pigeon { asking.showPreview(preview.preview, 1, source(), 1.0) }!!.seconds, 0.0)
        assertEquals(1, surfaces.made[1].posts.size)
    }

    @Test fun `an engine started without a GPU is never offered the attach, and one that takes it has the GPU feed`() {
        val offers = AtomicInteger()
        val drawn = CopyOnWriteArrayList<String>()
        val feed =
            object : PreviewFeed {
                override val kind = PreviewFeedMessage.GPU

                override fun <T> locked(work: () -> T): T = work()

                override fun settle(millis: Long) = true

                override suspend fun draw(
                    params: String,
                    size: PixelSize,
                    current: () -> Boolean,
                ): Long? = 0L.also { drawn.add(params) }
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
            setOf("request", "mcp", "recovery", "shutDown", "job", "frame"),
            // What the compiler adds to an interface member that has a body is no member of the engine.
            BridgeEngine::class.java.declaredMethods.map { it.name }.filterNot { '$' in it }.toSet(),
        )
    }

    /** The stand-in engine the host under test started, which says how many preview requests it built. */
    private val made: StandInEngine get() = StandInEngine.newest!!

    private companion object {
        const val SESSION = 100L
        const val GONE = 999_999L
        const val START_MICROS = 1_000_000L
        const val T0 = 5_000_000L
        const val FRAME_MICROS = 33_334L
        const val T1 = 9_000_000L
        const val WAIT_SECONDS = 20L
        const val SETTLE_MILLIS = 60L
        const val STATS_MILLIS = 1000L
        const val BRIEFLY_MILLIS = 20L
        const val CYCLES = 100
        const val MILLIS_IN_A_SECOND = 1000.0
        const val MICROS_IN_A_MILLI = 1000L
        val nouns = AtomicInteger()
    }
}
