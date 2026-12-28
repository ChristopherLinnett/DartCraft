package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.ffi.core.NativeReply
import io.github.christopherlinnett.craftbridge.ffi.core.NoHandle
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.dartcraft.asBridgeEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import io.github.christopherlinnett.craftbridge.ffi.core.Engine as BoundaryEngine

/** The core's adapter of the parent's own engine, over a boundary of the test's own. */
class ParentEngineTest {
    @Test fun `a request asks the parent's engine for its reply in native memory and never as text`() {
        val asked = CopyOnWriteArrayList<String>()
        val boundary =
            object : BoundaryEngine(NoHandle) {
                override suspend fun requestWithTurn(
                    method: String,
                    params: String,
                    turn: PreviewTurn,
                ): String {
                    asked.add("request")
                    return "{}"
                }

                override suspend fun requestToNativeWithTurn(
                    method: String,
                    params: String,
                    turn: PreviewTurn,
                    into: NativeReply,
                ) {
                    asked.add("requestToNative")
                }
            }
        val engine = Engine.fromBoundary(boundary).asBridgeEngine()
        val failure = runCatching { runBlocking { engine.request("info", "{}").close() } }.exceptionOrNull()
        // The parent makes the native reply a call answers into through its native library, which no JVM has: there the
        // call ends before the boundary is asked anything, where a device asks the native door.
        assertTrue("the request failed with $failure", failure == null || failure is LinkageError)
        assertEquals(if (failure == null) listOf("requestToNative") else emptyList<String>(), asked.toList())
    }
}
