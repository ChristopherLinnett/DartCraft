package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FrameCopyClock
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.FrameMemory
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch

/** The frame call on the bridge's native side, with the stand-in engine and memory that counts. */
class FramesTest : HostTesting() {
    private val memory = CountingMemory()
    private val pixels = FrameFormatMessage.BGRA8PREMULTIPLIED

    /** The stand-in's frame, as its own description gives it. */
    private fun pattern(
        width: Int,
        height: Int,
    ): ByteArray {
        val bytes = ByteArray(width * height * 4)
        for (y in 0 until height) {
            for (x in 0 until width) {
                val at = (y * width + x) * 4
                bytes[at] = (x * 7 + 1).toByte()
                bytes[at + 1] = (y * 13 + 2).toByte()
                bytes[at + 2] = (x + y + 3).toByte()
                bytes[at + 3] = 0xff.toByte()
            }
        }
        byteArrayOf(25, 50, 100, 128.toByte()).copyInto(bytes)
        return bytes
    }

    // ---- the frame

    @Test fun `a frame is copied once into native memory, and answered as where it is`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val frame = pigeon { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals(5L, frame.width)
        assertEquals(3L, frame.height)
        assertEquals(60L, frame.byteLength)
        assertArrayEquals(pattern(5, 3), memory.blocks.getValue(frame.address))
        // The translucent pixel as the engine gave it: premultiplied, blue first.
        assertArrayEquals(byteArrayOf(25, 50, 100, 128.toByte()), memory.blocks.getValue(frame.address).copyOf(4))
        assertEquals(1, memory.blocks.size)
        assertEquals(1, memory.copiedOn.size)
        // The block is the delivery's now, and Dart's once Dart takes it: the host never frees it.
        assertEquals(emptyMap<Long, Int>(), memory.frees)
    }

    @Test fun `the engine is asked for premultiplied BGRA, for straight RGBA, or for a PNG, as Dart asked`() {
        val asked = CopyOnWriteArrayList<PixelFormat>()
        EngineRegistry.register("watched-frames") { _, _, _ ->
            val inner = StandInEngine()
            object : BridgeEngine by inner {
                override suspend fun frame(
                    params: String,
                    format: PixelFormat,
                ): FrameBytes {
                    asked.add(format)
                    return inner.frame(params, format)
                }
            }
        }
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine("watched-frames", options) }
        pigeon { host.frame(SESSION, handle, json("""{"width":2,"height":2}"""), pixels) }
        pigeon { host.frame(SESSION, handle, json("""{"width":2,"height":2}"""), FrameFormatMessage.RGBA8STRAIGHT) }
        pigeon { host.frame(SESSION, handle, json("""{"width":2,"height":2}"""), FrameFormatMessage.PNG) }
        assertEquals(listOf(PixelFormat.BGRA8_PREMULTIPLIED, PixelFormat.RGBA8_STRAIGHT, PixelFormat.PNG), asked)
    }

    @Test fun `a straight RGBA frame is copied as it is, with the size the engine gave`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val frame = pigeon { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), FrameFormatMessage.RGBA8STRAIGHT) }
        assertEquals(5L, frame.width)
        assertEquals(3L, frame.height)
        assertEquals(60L, frame.byteLength)
        // Nothing is converted on the way: the bytes are the ones the engine answered.
        assertArrayEquals(pattern(5, 3), memory.blocks.getValue(frame.address))
        assertEquals(1, memory.blocks.size)
        assertEquals(emptyMap<Long, Int>(), memory.frees)
    }

    @Test fun `a PNG is copied as it is, with the size the engine gave`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val frame = pigeon { host.frame(SESSION, handle, json("""{"width":640,"height":360}"""), FrameFormatMessage.PNG) }
        assertEquals(640L, frame.width)
        assertEquals(360L, frame.height)
        assertEquals(StandInEngine.STAND_IN_PNG.size.toLong(), frame.byteLength)
        assertArrayEquals(StandInEngine.STAND_IN_PNG, memory.blocks.getValue(frame.address))
    }

    @Test fun `the copy runs on neither the engine's thread nor the caller's`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.frame(SESSION, handle, json("""{"width":4,"height":4}"""), pixels) }
        // Held by how an IO worker's name begins: the engine's thread and the caller's are none.
        val on = memory.copiedOn.single()
        assertTrue("the copy ran on $on, which is no IO worker", on.startsWith(ioWorkerName))
    }

    // ---- the copy's time, for a program that measures

    @Test fun `the time the host holds is of the copy alone`() {
        val timed = WaitingMemory()
        val host = host(memory = timed)
        val before = FrameCopyClock.copies
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val frame = pigeon { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals(60L, frame.byteLength)
        assertEquals(1, timed.counted.copiedOn.size)
        assertEquals(before + 1, FrameCopyClock.copies)
        // The copy waits COPY_MILLIS and the allocation four times as long, so a span that left the copy out is
        // under COPY_MILLIS and one that took the allocation in with the copy is over both together: what is left
        // between the two bounds is a span that is the copy and nothing beside it.
        val nanos = FrameCopyClock.lastNanos
        assertTrue("the span is $nanos ns, which is less than the copy's own wait", nanos >= COPY_MILLIS * NANOS_IN_A_MILLI)
        assertTrue("the span is $nanos ns, which reaches into the allocation's wait beside the copy's", nanos < ALLOCATE_MILLIS * NANOS_IN_A_MILLI)
    }

    @Test fun `a frame that was never copied times nothing, whether the copy failed or there was no memory for it`() {
        val before = FrameCopyClock.copies
        val broken = WaitingMemory(CountingMemory().apply { copyFails = true })
        val host = host(memory = broken)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        assertEquals("internal", failure { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }.code)
        val without = WaitingMemory(CountingMemory().apply { full = true })
        val other = host(memory = without)
        val otherHandle = pigeon { other.startEngine(STAND_IN_NOUN, options) }
        assertEquals("no-memory", failure { other.frame(SESSION, otherHandle, json("""{"width":5,"height":3}"""), pixels) }.code)
        assertEquals(before, FrameCopyClock.copies)
    }

    // ---- every path that sends no answer frees the block itself, once

    @Test fun `a copy that fails after the allocation frees the block once`() {
        memory.copyFails = true
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals("internal", error.code)
        assertEquals("the native side failed: java.lang.IllegalStateException: the copy failed", error.message)
        assertEquals(1, memory.blocks.size)
        assertEquals(mapOf(memory.blocks.keys.single() to 1), memory.frees)
    }

    @Test fun `a call cancelled after the allocation frees the block once`() {
        memory.copyBegan = CountDownLatch(1)
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        runBlocking(Dispatchers.Unconfined) {
            val call = async(start = CoroutineStart.UNDISPATCHED) { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
            // The block exists and the copy is under way when the cancel lands; the copy then finishes.
            memory.copyBegan!!.await()
            call.cancel()
            memory.copyMayEnd.countDown()
            call.join()
            assertTrue(call.isCancelled)
        }
        assertEquals(1, memory.blocks.size)
        assertEquals(mapOf(memory.blocks.keys.single() to 1), memory.frees)
    }

    @Test fun `a frame rendered for a Flutter engine that detached meanwhile frees the block once`() {
        memory.copyBegan = CountDownLatch(1)
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error =
            failure {
                val call = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
                // The Flutter engine goes while the copy is under way: no Dart is left to take the block over.
                memory.copyBegan!!.await()
                host.detach()
                memory.copyMayEnd.countDown()
                call.await()
            }
        assertEquals("not-started", error.code)
        assertEquals("the Flutter engine this frame was rendered for has detached", error.message)
        assertEquals(1, memory.blocks.size)
        assertEquals(mapOf(memory.blocks.keys.single() to 1), memory.frees)
    }

    @Test fun `a frame whose Flutter engine detached while the engine rendered it frees the block once, and one asked for afterwards allocates nothing`() {
        val rendering = CountDownLatch(1)
        val render = CountDownLatch(1)
        EngineRegistry.register("renders-on-a-word") { _, _, _ ->
            val standIn = StandInEngine()
            object : BridgeEngine by standIn {
                override suspend fun frame(
                    params: String,
                    format: PixelFormat,
                ): FrameBytes {
                    rendering.countDown()
                    render.await()
                    return standIn.frame(params, format)
                }

                // The engine lives on after its Flutter engine has gone, long enough to answer the frame.
                override suspend fun shutDown() {}
            }
        }
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine("renders-on-a-word", options) }
        val error =
            failure {
                @Suppress("OPT_IN_USAGE")
                val call = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
                // The Flutter engine goes before the frame is even rendered: nothing is allocated yet.
                rendering.await()
                host.detach().join()
                assertEquals(0, memory.blocks.size)
                render.countDown()
                call.await()
            }
        assertEquals("not-started", error.code)
        assertEquals("the Flutter engine this frame was rendered for has detached", error.message)
        assertEquals(1, memory.blocks.size)
        assertEquals(mapOf(memory.blocks.keys.single() to 1), memory.frees)
        // A frame asked for now finds no engine: it is refused before anything is rendered or allocated.
        val after = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals("no engine is running under handle $handle", after.message)
        assertEquals(1, memory.blocks.size)
    }

    @Test fun `a frame on an engine whose plugin offers none is refused as unsupported, and allocates nothing`() {
        EngineRegistry.register("no-frames") { _, _, _ -> FirstFourOnly() }
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine("no-frames", options) }
        val error = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals("unsupported", error.code)
        assertEquals("this engine's plugin offers no frames", error.message)
        assertEquals(mapOf("detail" to "this engine's plugin offers no frames"), error.details)
        assertEquals(0, memory.blocks.size)
    }

    @Test fun `with no memory for the frame nothing is freed and the call says so`() {
        memory.full = true
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3}"""), pixels) }
        assertEquals("no-memory", error.code)
        assertEquals("there is no memory for a frame of 60 bytes", error.message)
        assertEquals(emptyMap<Long, Int>(), memory.frees)
    }

    // ---- what the engine answers wrongly, or refuses

    @Test fun `each bad size and each wrong format is refused before anything is allocated`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        for ((params, words) in listOf(
            """{"width":5,"height":3,"drop":4}""" to "a 5 by 3 frame of premultiplied BGRA in 56 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"drop":1}""" to "a 5 by 3 frame of premultiplied BGRA in 59 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"claimWidth":6}""" to "a 6 by 3 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"claimHeight":2}""" to "a 5 by 2 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"claimWidth":0}""" to "a 0 by 3 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"claimHeight":0}""" to "a 5 by 0 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"drop":60}""" to "a 5 by 3 frame of premultiplied BGRA in 0 bytes where premultiplied BGRA",
            // Bytes that are no whole number of pixels, though a count of whole pixels would fit the size.
            """{"width":4,"height":4,"drop":1,"claimWidth":5,"claimHeight":3}""" to
                "a 5 by 3 frame of premultiplied BGRA in 63 bytes where premultiplied BGRA",
            // Pixels that are no whole number of rows, though a count of whole rows would fit the height.
            """{"width":5,"height":3,"claimWidth":7,"claimHeight":2}""" to
                "a 7 by 2 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"answerAs":"rgba8Straight"}""" to "a 5 by 3 frame of straight RGBA in 60 bytes where premultiplied BGRA",
            """{"width":5,"height":3,"answerAs":"png"}""" to "a 5 by 3 frame of PNG in 60 bytes where premultiplied BGRA",
        )) {
            val error = failure { host.frame(SESSION, handle, json(params), pixels) }
            assertEquals(params, "bad-frame", error.code)
            assertEquals(params, "the engine answered $words was asked for", error.message)
        }
        for ((params, words) in listOf(
            """{"width":5,"height":3,"drop":4}""" to "a 5 by 3 frame of straight RGBA in 56 bytes",
            """{"width":5,"height":3,"drop":1}""" to "a 5 by 3 frame of straight RGBA in 59 bytes",
            """{"width":5,"height":3,"claimWidth":6}""" to "a 6 by 3 frame of straight RGBA in 60 bytes",
            """{"width":5,"height":3,"claimHeight":0}""" to "a 5 by 0 frame of straight RGBA in 60 bytes",
            """{"width":5,"height":3,"answerAs":"bgra8Premultiplied"}""" to "a 5 by 3 frame of premultiplied BGRA in 60 bytes",
            """{"width":5,"height":3,"answerAs":"png"}""" to "a 5 by 3 frame of PNG in 60 bytes",
        )) {
            val error = failure { host.frame(SESSION, handle, json(params), FrameFormatMessage.RGBA8STRAIGHT) }
            assertEquals(params, "bad-frame", error.code)
            assertEquals(params, "the engine answered $words where straight RGBA was asked for", error.message)
        }
        val png = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3,"answerAs":"bgra8Premultiplied"}"""), FrameFormatMessage.PNG) }
        assertEquals("the engine answered a 5 by 3 frame of premultiplied BGRA in 16 bytes where PNG was asked for", png.message)
        val empty = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3,"drop":16}"""), FrameFormatMessage.PNG) }
        assertEquals("the engine answered a 5 by 3 frame of PNG in 0 bytes where PNG was asked for", empty.message)
        val flat = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3,"claimHeight":0}"""), FrameFormatMessage.PNG) }
        assertEquals("the engine answered a 5 by 0 frame of PNG in 16 bytes where PNG was asked for", flat.message)
        val thin = failure { host.frame(SESSION, handle, json("""{"width":5,"height":3,"claimWidth":0}"""), FrameFormatMessage.PNG) }
        assertEquals("the engine answered a 0 by 3 frame of PNG in 16 bytes where PNG was asked for", thin.message)
        assertEquals(0, memory.blocks.size)
    }

    @Test fun `what the engine refuses a frame with crosses as its kind, and allocates nothing`() {
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.frame(SESSION, handle, json("""{"fail":{"kind":"notFound","detail":"no comp called main"}}"""), pixels) }
        assertEquals("notFound", error.code)
        assertEquals("notFound: no comp called main", error.message)
        assertEquals("not-started", failure { host.frame(SESSION, 404, json("{}"), pixels) }.code)
        assertEquals(0, memory.blocks.size)
    }
}

/** How long the waiting memory waits in its copy, in milliseconds. */
private const val COPY_MILLIS = 60L

/** How long it waits in its allocation: four times the copy's own wait. */
private const val ALLOCATE_MILLIS = 4 * COPY_MILLIS

private const val NANOS_IN_A_MILLI = 1_000_000L

/**
 * A memory that waits a known time in its copy, and a longer known time in its allocation, so that a timed span can
 * be told from a wider one. The waits are all it adds: what it copies it copies as [CountingMemory] does.
 */
private class WaitingMemory(
    /** The memory the blocks are held by, and what it counts. */
    val counted: CountingMemory = CountingMemory(),
) : FrameMemory by counted {
    override fun allocate(size: Long): Long {
        Thread.sleep(ALLOCATE_MILLIS)
        return counted.allocate(size)
    }

    override fun copy(
        bytes: ByteArray,
        address: Long,
        offset: Long,
    ) {
        Thread.sleep(COPY_MILLIS)
        counted.copy(bytes, address, offset)
    }
}
