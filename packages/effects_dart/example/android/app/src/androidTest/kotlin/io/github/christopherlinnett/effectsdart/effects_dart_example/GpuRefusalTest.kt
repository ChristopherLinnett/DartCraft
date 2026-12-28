package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.graphics.PixelFormat
import android.media.ImageReader
import android.view.Surface
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugin.common.EventChannel
import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.jsonValue
import io.github.christopherlinnett.craftbridge.effects.EffectsEngine
import io.github.christopherlinnett.craftbridge.effects.comp
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewAlpha
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.dartcraft.BlockDelivery
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineGpuPreview
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.GpuSlot
import io.github.christopherlinnett.dartcraft.ParentGpuFeeds
import io.github.christopherlinnett.dartcraft.PigeonEventSink
import io.github.christopherlinnett.dartcraft.PixelSize
import io.github.christopherlinnett.dartcraft.PreviewEventMessage
import io.github.christopherlinnett.dartcraft.PreviewEventSender
import io.github.christopherlinnett.dartcraft.PreviewFeedMessage
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.PreviewRequests
import io.github.christopherlinnett.dartcraft.PreviewSizeMessage
import io.github.christopherlinnett.dartcraft.PreviewStateMessage
import io.github.christopherlinnett.dartcraft.PreviewSurface
import io.github.christopherlinnett.dartcraft.PreviewWindow
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.dartcraft.asPreviewingBridgeEngine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList

/**
 * EffectCraft's own engine refusing a preview's frame, on a device: the call Dart makes fails with the refusal, as the
 * parent reads it.
 *
 * It needs a device with a GPU the engine can use, so no stage of the gate runs it (the root `AGENTS.md`, "The native
 * side").
 */
class GpuRefusalTest {
    /**
     * The status of the preview the refusal lost carries its reason. The bridge attaches a preview's surface before every
     * present that needs it, so the frame is presented into a slot of the engine's that has been let go: only the slot's
     * answer that it still holds its surface is the test's, or the preview would attach it again.
     */
    @Test fun aFramePresentedWithNoSurfaceAttachedIsRefusedWithTheReasonNoSurface() =
        previewed(slotsLetGo = true) {
            val refused = refusal()
            assertEquals("gpu", refused.code)
            assertEquals("noSurface", (refused.details as Map<*, *>)["reason"])
            // The show is answered once what it told is sent, so the status of its loss is here.
            assertEquals(listOf(PreviewStateMessage.LOST to "noSurface"), statuses)
        }

    /** The frame's request, its first call of the engine, is what meets the export, and the frame after it draws. */
    @Test fun aFrameAskedWhileTheEngineExportsIsRefusedAsBusyBeforeTheExportEnds() =
        previewed(slotsLetGo = false) {
            val output = File(InstrumentationRegistry.getInstrumentation().targetContext.filesDir, "busy.mp4")
            val begun = CompletableDeferred<Unit>()
            val exporting =
                scope.launch(Dispatchers.IO) {
                    engine.export(mapOf("output" to output.path.jsonValue, "format" to "h264".jsonValue)) { _, _, _ -> begun.complete(Unit) }
                }
            begun.await()
            assertEquals("busy", refusal().code)
            assertTrue("the frame was answered once the export had ended", exporting.isActive)
            assertEquals(emptyList<Pair<PreviewStateMessage, String?>>(), statuses)
            exporting.cancelAndJoin()
            assertNotNull("the frame asked after the export was not drawn", show().shown)
            assertEquals(listOf(PreviewStateMessage.READY to null), statuses)
        }
}

/** A preview on the GPU feed of an engine of its own, whose project holds one composition. */
private class Previewed(
    val scope: CoroutineScope,
    val engine: EffectsEngine,
    /** Each status told of the preview, with the reason of its failure. */
    val statuses: List<Pair<PreviewStateMessage, String?>>,
    private val host: CraftBridgeHost,
    private val preview: Long,
) {
    private var token = 0L

    /** Shows the composition's first frame. */
    suspend fun show() = host.showPreview(preview, ++token, "{}".toByteArray(), 0.0)

    /** What [show] is refused with. */
    suspend fun refusal(): FlutterError =
        runCatching { show() }.exceptionOrNull() as? FlutterError ?: throw AssertionError("the frame was not refused")
}

/** Runs [test] with a preview drawn into a surface of its own, each slot of which is let go at once where [slotsLetGo]. */
private fun previewed(
    slotsLetGo: Boolean,
    test: suspend Previewed.() -> Unit,
) {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val statuses = CopyOnWriteArrayList<Pair<PreviewStateMessage, String?>>()
    val sender = PreviewEventSender().also { it.onListen(null, sinkOf { event -> event.status?.let { statuses.add(it.state to it.failure?.reason) } }) }
    val host = CraftBridgeHost(context, previews = PreviewHost({ UndrawnSurface }, sender, gpu = ParentGpuFeeds()))
    ImageReader.newInstance(SIDE, SIDE, PixelFormat.RGBA_8888, IMAGES).use { reader ->
        val noun = "effects-refusing-$slotsLetGo"
        val starting = CompletableDeferred<EffectsEngine>()
        EngineRegistry.register(noun) { app, folders, gpu ->
            val engine = EffectsEngine.start(app, folders, gpu).also(starting::complete)
            runBlocking {
                engine.comp.new(name = "refused".jsonValue, width = SIDE.toDouble().jsonValue, height = SIDE.toDouble().jsonValue, duration = SECONDS)
            }
            val bridged = engine.core.asPreviewingBridgeEngine()
            object : BridgeEngine by bridged, PreviewRequests by bridged as PreviewRequests {
                override val gpuPreview = SlotsOn(engine.core, reader.surface, slotsLetGo)
            }
        }
        runBlocking {
            val session = host.beginSession().session
            val handle = host.startEngine(noun, StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED))
            try {
                val preview = host.createPreview(session, handle, PreviewSizeMessage(SIDE.toLong(), SIDE.toLong()))
                assertEquals("the engine attaches on this device's GPU", PreviewFeedMessage.GPU, preview.feed)
                Previewed(this, starting.await(), statuses, host, preview.preview).test()
                host.endPreview(preview.preview)
            } finally {
                BlockDelivery.process.end(session)
                host.shutDown(handle)
            }
        }
    }
}

/**
 * [engine]'s own GPU preview on [surface], each slot of which is let go as soon as the engine has attached it where
 * [letGo], and answers that it holds its surface still.
 */
private class SlotsOn(
    private val engine: Engine,
    private val surface: Surface,
    private val letGo: Boolean,
) : EngineGpuPreview {
    override suspend fun attach(
        window: PreviewWindow,
        turn: PreviewTurn,
    ): GpuSlot {
        val slot = engine.attachPreviewSlot(surface, PreviewAlpha.PREMULTIPLIED, turn).also { if (letGo) it.close() }
        return object : GpuSlot {
            override suspend fun holds(turn: PreviewTurn): Boolean = letGo || engine.holdsPreview(slot, turn)

            override suspend fun present(
                params: String,
                turn: PreviewTurn,
            ): Presented = engine.presentShown(slot, params, turn)

            override fun close() = slot.close()
        }
    }
}

/** A preview's texture that nothing is written into: the frame is refused before it would be. */
private object UndrawnSurface : PreviewSurface {
    private val only = object : PreviewWindow {}
    override val textureId = 1L

    override fun setCallback(callback: PreviewSurface.Callback?) = Unit

    override fun setSize(size: PixelSize) = Unit

    override fun load(frame: FrameBytes): Boolean = throw AssertionError("a frame was drawn for a preview on the GPU")

    override fun post(size: PixelSize) = throw AssertionError("a frame was written for a preview on the GPU")

    override fun window(): PreviewWindow = only

    override fun release() = Unit
}

/** What the bridge sends each preview event through, handing it to [hear]. */
private fun sinkOf(hear: (PreviewEventMessage) -> Unit) =
    PigeonEventSink<PreviewEventMessage>(
        object : EventChannel.EventSink {
            override fun success(event: Any?) = hear(event as PreviewEventMessage)

            override fun error(
                code: String?,
                message: String?,
                details: Any?,
            ) = throw AssertionError("the previews' stream failed: $code")

            override fun endOfStream() = throw AssertionError("the previews' stream ended")
        },
    )

/** The side of the composition, of the surface and of the preview, in pixels. */
private const val SIDE = 64

/** The composition's length: an export of it runs on while a frame is asked for. */
private const val SECONDS = 600.0

/** How many images the surface's reader holds, as the surface of a preview has more than one buffer. */
private const val IMAGES = 3
