package io.github.christopherlinnett.dartcraft

import android.view.Surface
import com.sun.jna.Pointer
import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.PreviewSlot
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.core.TaskHandler
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.NativeReply
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewAlpha
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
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
    // A frame's request is read here and never crosses to Dart, so it is asked for as the text it is read as.
    PreviewingEngine(this, EnginePreviewRequests { method, params -> request(method, params) })

/** The parent's engine as the bridge calls an engine, with its GPU preview. */
private open class ParentEngine(
    private val engine: Engine,
) : BridgeEngine {
    // The parent's door for a reply that is carried on as native memory: its text door would make the reply a
    // `String`, whole in the Java heap, before the bridge could read any of it.
    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = ParentReply(engine.requestToNative(method, params))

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

    override val gpuPreview: EngineGpuPreview = ParentGpuPreview(engine)

    override suspend fun listenForTasks(handler: TaskHandler?) = engine.listenForTasks(handler)
}

/** The parent's preview slots, each attached with the composition's alpha carried premultiplied. */
private class ParentGpuPreview(
    private val engine: Engine,
) : EngineGpuPreview {
    override suspend fun attach(
        window: PreviewWindow,
        turn: PreviewTurn,
    ): GpuSlot = ParentSlot(engine, engine.attachPreviewSlot(window.deviceSurface(), PreviewAlpha.PREMULTIPLIED, turn))
}

/** One slot of the parent's engine, through the handle the parent answered its attach with. */
private class ParentSlot(
    private val engine: Engine,
    private val handle: PreviewSlot,
) : GpuSlot {
    override suspend fun holds(turn: PreviewTurn): Boolean = engine.holdsPreview(handle, turn)

    override suspend fun present(
        params: String,
        turn: PreviewTurn,
    ): Presented = engine.presentShown(handle, params, turn)

    override fun close() = handle.close()
}

/**
 * The parent's reply in native memory, read where it lies. Its size and address are asked as they are needed, so
 * making this asks the reply nothing and cannot fail: the bridge, which closes what it was answered, is handed it
 * whatever the reply holds.
 */
private class ParentReply(
    private val reply: NativeReply,
) : EngineReply {
    override val size: Long get() = reply.size().toLong()

    /** Where the reply's bytes begin, which does not move while the reply is open: asked once, at the first read. */
    private val start by lazy { Pointer(reply.address().toLong()) }

    override fun read(
        offset: Long,
        into: ByteArray,
        length: Int,
    ) = start.read(offset, into, 0, length)

    override fun close() = reply.close()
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
