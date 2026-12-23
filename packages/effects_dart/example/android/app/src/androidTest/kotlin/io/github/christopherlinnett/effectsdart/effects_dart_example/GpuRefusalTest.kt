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
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

/**
 * EffectCraft's own engine refusing a preview's frame because no surface is attached, on a device: the call Dart makes
 * fails with the reason the parent reads in the engine's refusal, and the status of the preview it lost carries it.
 *
 * The bridge attaches a preview's surface before every present that needs it, so the frame is presented into a slot of
 * the engine's that has been let go: the engine's own slot, attached to a real surface, and the bridge's own preview
 * over it. Only a slot's answer that it still holds its surface is the test's, or the preview would attach it again.
 *
 * It needs a device with a GPU the engine can use, so no stage of the gate runs it (the root `AGENTS.md`, "The native
 * side").
 */
class GpuRefusalTest {
    @Test fun aFramePresentedWithNoSurfaceAttachedIsRefusedWithTheReasonNoSurface() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val statuses = CopyOnWriteArrayList<Pair<PreviewStateMessage, String?>>()
        val sender = PreviewEventSender().also { it.onListen(null, sinkOf { event -> event.status?.let { statuses.add(it.state to it.failure?.reason) } }) }
        val host = CraftBridgeHost(context, previews = PreviewHost({ UndrawnSurface }, sender, gpu = ParentGpuFeeds()))
        ImageReader.newInstance(SIDE, SIDE, PixelFormat.RGBA_8888, IMAGES).use { reader ->
            EngineRegistry.register(NOUN) { app, folders, gpu ->
                val engine = EffectsEngine.start(app, folders, gpu)
                runBlocking { engine.comp.new(name = "refused".jsonValue, width = SIDE.toDouble().jsonValue, height = SIDE.toDouble().jsonValue) }
                val bridged = engine.core.asPreviewingBridgeEngine()
                object : BridgeEngine by bridged, PreviewRequests by bridged as PreviewRequests {
                    override val gpuPreview = SlotsLetGo(engine.core, reader.surface)
                }
            }
            runBlocking {
                val session = host.beginSession().session
                val handle = host.startEngine(NOUN, StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED))
                try {
                    val preview = host.createPreview(session, handle, PreviewSizeMessage(SIDE.toLong(), SIDE.toLong()))
                    assertEquals("the engine attaches on this device's GPU", PreviewFeedMessage.GPU, preview.feed)
                    val refused =
                        runCatching { host.showPreview(preview.preview, 1, "{}".toByteArray(), 0.0) }.exceptionOrNull() as? FlutterError
                            ?: throw AssertionError("the frame presented with no surface was not refused")
                    assertEquals("gpu", refused.code)
                    assertEquals("noSurface", (refused.details as Map<*, *>)["reason"])
                    // The show is answered once what it told is sent, so the status of its loss is here.
                    assertEquals(listOf(PreviewStateMessage.LOST to "noSurface"), statuses)
                    host.endPreview(preview.preview)
                } finally {
                    BlockDelivery.process.end(session)
                    host.shutDown(handle)
                }
            }
        }
    }
}

/** [engine]'s own GPU preview on [surface], each slot of which is let go as soon as the engine has attached it. */
private class SlotsLetGo(
    private val engine: Engine,
    private val surface: Surface,
) : EngineGpuPreview {
    override suspend fun attach(
        window: PreviewWindow,
        turn: PreviewTurn,
    ): GpuSlot {
        val slot = engine.attachPreviewSlot(surface, PreviewAlpha.PREMULTIPLIED, turn).also { it.close() }
        return object : GpuSlot {
            override suspend fun holds(turn: PreviewTurn): Boolean = true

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

/** The noun this test registers its starter under: the plugin's own is the plugin's, and is not asked here. */
private const val NOUN = "effects-no-surface"

/** The side of the composition, of the surface and of the preview, in pixels. */
private const val SIDE = 64

/** How many images the surface's reader holds, as the surface of a preview has more than one buffer. */
private const val IMAGES = 3
