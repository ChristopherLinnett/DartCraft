package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery

/** The parent's engine, as the bridge calls an engine: a Craft plugin's starter answers this. */
fun Engine.asBridgeEngine(): BridgeEngine = ParentEngine(this)

private class ParentEngine(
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
}
