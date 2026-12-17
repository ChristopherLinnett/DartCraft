package io.github.christopherlinnett.dartcraft

import android.view.Surface
import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewAlpha
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery

/**
 * The parent's engine, as the bridge calls an engine: what a Craft plugin's starter answers for an engine it offers no
 * preview of. To be previewed, it is answered by [asPreviewingBridgeEngine], or by the overload that takes its preview
 * requests.
 */
fun Engine.asBridgeEngine(): BridgeEngine = ParentEngine(this)

/**
 * The parent's engine, as the bridge calls an engine and as a preview asks it for requests: what a Craft plugin's
 * starter answers, with the [previewRequests] it writes. The engine's GPU preview comes with it, so a plugin never
 * names it, and a wrapper of the answer written with Kotlin's `by` keeps it (see [BridgeEngine.gpuPreview]).
 */
fun Engine.asBridgeEngine(previewRequests: PreviewRequests): BridgeEngine = PreviewingEngine(this, previewRequests)

/**
 * The parent's engine, as the bridge calls an engine and as a preview asks it for requests: what a Craft plugin's
 * starter answers for an engine whose method table has a [PREVIEW_REQUEST_METHOD]. The requests are the engine's own,
 * so the plugin writes none, and the engine's GPU preview comes with it (see [asBridgeEngine]).
 */
fun Engine.asPreviewingBridgeEngine(): BridgeEngine =
    PreviewingEngine(this, EnginePreviewRequests { method, params -> request(method, params) })

/** The parent's engine as the bridge calls an engine, with its GPU preview. */
private open class ParentEngine(
    private val engine: Engine,
) : BridgeEngine {
    override suspend fun request(
        method: String,
        params: String,
    ): String = engine.request(method, params)

    override suspend fun mcp(line: String): String? = engine.mcp(line)

    override fun recovery(): Recovery = engine.recovery()

    override suspend fun shutDown() = engine.shutDown()

    override suspend fun job(
        method: String,
        params: String,
        onProgress: ProgressHandler,
    ): String = engine.requestWithProgress(method, params, onProgress)

    override suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes = engine.frame(params, format)

    override val gpuPreview = EnginePreview(ParentGpuCalls(engine))
}

/** The parent's preview calls, always with the composition's alpha carried premultiplied. */
private class ParentGpuCalls(
    private val engine: Engine,
) : EngineGpuCalls {
    override suspend fun holds(window: PreviewWindow): Boolean =
        engine.holdsPreview(window.deviceSurface(), PreviewAlpha.PREMULTIPLIED)

    override suspend fun attach(window: PreviewWindow) = engine.attachPreview(window.deviceSurface(), PreviewAlpha.PREMULTIPLIED)

    override suspend fun present(params: String): Presented = engine.presentShown(params)

    override suspend fun detach() = engine.detachPreview()
}

/** The parent's engine with its preview requests answered by the plugin's own [previewRequests]. */
private class PreviewingEngine(
    engine: Engine,
    previewRequests: PreviewRequests,
) : ParentEngine(engine),
    PreviewRequests by previewRequests

/**
 * The device's own surface inside a window. These calls are only reached through [asBridgeEngine], so a window from
 * anywhere else is a fault of the bridge's own, told as the internal kind.
 */
private fun PreviewWindow.deviceSurface(): Surface =
    (this as? PlatformWindow)?.surface ?: run {
        val words = "the preview was handed a window that is no surface of the device: $this"
        throw FlutterError("internal", words, mapOf("detail" to words))
    }
