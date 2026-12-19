package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FrameMemory
import io.github.christopherlinnett.dartcraft.MAX_REPLY_BYTES
import io.github.christopherlinnett.dartcraft.NATIVE_REPLY_BYTES
import io.github.christopherlinnett.dartcraft.ReplyMessage
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger

/** A reply above [NATIVE_REPLY_BYTES] crosses as native memory, which is freed exactly once. */
class NativeReplyTest : HostTesting() {
    private val encoded = AtomicInteger()

    private fun counting() =
        host {
            encoded.incrementAndGet()
            it.toByteArray(Charsets.UTF_8)
        }

    /** The stand-in's `big` of a reply of [size] bytes: its letters between two quotes. */
    private fun big(size: Int) = json("""{"bytes":${size - 2}}""")

    private fun ReplyMessage.inBytes() = bytes != null && address == 0L && byteLength == bytes!!.size.toLong()

    private fun ReplyMessage.inBlock() = bytes == null && address != 0L && hostMemory.blocks.containsKey(address)

    // ---- which form a reply crosses in

    @Test fun `a reply of exactly the size crosses as bytes and one byte more as native memory`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        val small = pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES)) }
        assertTrue(small.inBytes())
        assertEquals(NATIVE_REPLY_BYTES.toLong(), small.byteLength)
        val large = pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertTrue(large.inBlock())
        assertEquals(NATIVE_REPLY_BYTES + 1L, large.byteLength)
        // A request's reply is read out of the engine's and never encoded: whole below the size, as the bytes the
        // channel carries, and a piece at a time above it.
        val (whole, pieces) = WatchedEngine.newest!!.replies.map { it.reads.toList() }
        assertEquals(listOf(NATIVE_REPLY_BYTES), whole)
        assertTrue(pieces.size > 1)
        assertEquals(NATIVE_REPLY_BYTES + 1, pieces.sum())
        assertEquals(0, encoded.get())
    }

    @Test fun `every path a reply crosses by makes the same two forms`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }
        val line = "x".repeat(NATIVE_REPLY_BYTES - 3)
        val atSize = listOf(
            pigeon { host.mcp(SESSION, handle, json(line)) }!!,
            pigeon { host.runJob(SESSION, handle, job, "big", big(NATIVE_REPLY_BYTES)) },
            pigeon { host.awaitJob(SESSION, job) },
        )
        assertTrue(atSize.all { it.inBytes() && it.byteLength == NATIVE_REPLY_BYTES.toLong() })
        val longer = pigeon { host.reserveJob() }
        val over = listOf(
            pigeon { host.mcp(SESSION, handle, json(line + "x")) }!!,
            pigeon { host.runJob(SESSION, handle, longer, "big", big(NATIVE_REPLY_BYTES + 1)) },
            pigeon { host.awaitJob(SESSION, longer) },
        )
        assertTrue(over.all { it.inBlock() && it.byteLength == NATIVE_REPLY_BYTES + 1L })
    }

    @Test fun `the block holds the reply's bytes, whatever the characters and wherever a piece ends`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // Two, three and four bytes a character, the four-byte ones as pairs that the first piece boundary may meet: as
        // a request's reply, which is read out of the engine's bytes, and as an mcp line's, which is encoded from text.
        for (width in listOf("é", "日", "🎞", "a🎞", "é日🎞x")) {
            val text = """{"a":"${width.repeat(NATIVE_REPLY_BYTES / width.length)}"}"""
            // The stand-in answers a request with its parameters, and an mcp line with `re:` and the line.
            val replies =
                listOf(
                    pigeon { host.request(SESSION, handle, "echo", json(text)) } to text,
                    pigeon { host.mcp(SESSION, handle, json(text)) }!! to "re:$text",
                )
            for ((reply, expected) in replies) {
                val bytes = expected.toByteArray(Charsets.UTF_8)
                assertTrue(width, reply.inBlock())
                assertEquals(width, bytes.size.toLong(), reply.byteLength)
                assertArrayEquals(width, bytes, reply.bytes())
            }
        }
        assertEquals(0, encoded.get())
    }

    @Test fun `the block holds what the whole text's encoder writes, at every edge a piece can have`() {
        val edge = 32 * 1024
        val filler = "x".repeat(edge - 1)
        val tail = "y".repeat(NATIVE_REPLY_BYTES)
        val texts =
            listOf(
                filler + "\uD83C" + "a" + tail,
                filler + "\uD83C\uDF9E" + tail,
                "x".repeat(edge) + "\uDF9E" + tail,
                filler + "\uD83C" + "\u0C00" + tail,
                filler + "\uD83C" + "\uD83C\uDF9E" + tail,
                tail + "\uD83C",
                "\u0000".repeat(NATIVE_REPLY_BYTES + 7),
            )
        // An mcp line's reply is text, which the host encodes a piece at a time.
        var answer = ""
        EngineRegistry.register("fixed-text") { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override suspend fun mcp(line: String) = answer
            }
        }
        val host = counting()
        val handle = pigeon { host.startEngine("fixed-text", options) }
        for ((index, text) in texts.withIndex()) {
            answer = text
            val reply = pigeon { host.mcp(SESSION, handle, json("any")) }!!
            assertTrue("text $index", reply.inBlock())
            assertArrayEquals("text $index", text.toByteArray(Charsets.UTF_8), reply.bytes())
        }
    }

    @Test fun `a request's reply is read into the block whole, at every edge a piece can have`() {
        val piece = 32 * 1024
        val sizes =
            listOf(
                NATIVE_REPLY_BYTES,
                NATIVE_REPLY_BYTES + 1,
                NATIVE_REPLY_BYTES + piece - 1,
                NATIVE_REPLY_BYTES + piece,
                NATIVE_REPLY_BYTES + piece + 1,
                2 * NATIVE_REPLY_BYTES + 7,
            )
        var answer = ByteArray(0)
        EngineRegistry.register("fixed-bytes") { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override suspend fun request(
                    method: String,
                    params: String,
                ) = StandInReply(answer)
            }
        }
        val host = counting()
        val handle = pigeon { host.startEngine("fixed-bytes", options) }
        for (size in sizes) {
            // No two pieces alike, so a piece read from the wrong place, or read twice, shows.
            answer = ByteArray(size) { (it * KNUTH_MULTIPLIER ushr 24).toByte() }
            val reply = pigeon { host.request(SESSION, handle, "any", json("{}")) }
            assertEquals("$size bytes", size > NATIVE_REPLY_BYTES, reply.inBlock())
            assertArrayEquals("$size bytes", answer, reply.bytes())
        }
    }

    @Test fun `a large reply is copied in pieces and never made whole as bytes`() {
        val pieces = RecordingMemory(hostMemory)
        val host = host(memory = pieces)
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        val reply = pigeon { host.request(SESSION, handle, "big", big(8 * 1024 * 1024)) }
        assertEquals(8L * 1024 * 1024, reply.byteLength)
        assertEquals(reply.byteLength, pieces.copied.sum().toLong())
        // The engine's reply is read a piece at a time, and each piece is copied into the block as it was read: no read
        // and no copy is larger than 32 KiB, and the host's own encoder (a unit test counts it) does not run.
        assertEquals(pieces.copied.toList(), WatchedEngine.newest!!.replies.single().reads.toList())
        assertTrue(pieces.copied.max() <= 32 * 1024)
        assertTrue(pieces.copied.size > 100)
    }

    @Test fun `a reply over the limit allocates nothing, and none of it is read`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        failure { host.request(SESSION, handle, "big", big(MAX_REPLY_BYTES + 1)) }
        assertTrue(hostMemory.blocks.isEmpty())
        assertEquals(emptyList<Int>(), WatchedEngine.newest!!.replies.single().reads.toList())
    }

    // ---- a request's reply is the engine's until the host has read it

    /** How many times each reply the watched engine answered was closed, in the order it answered them. */
    private fun closes() = WatchedEngine.newest!!.replies.map { it.closes }

    @Test fun `a request's reply is closed once whether it crosses as bytes or as a block or is refused`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES)) }
        pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        failure { host.request(SESSION, handle, "big", big(MAX_REPLY_BYTES + 1)) }
        assertEquals(listOf(1, 1, 1), closes())
    }

    @Test fun `a request's reply is closed once when there is no block for it or its block cannot be filled`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        hostMemory.full = true
        assertEquals("no-memory", failure { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }.code)
        hostMemory.full = false
        hostMemory.copyFails = true
        assertEquals("internal", failure { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }.code)
        assertEquals(listOf(1, 1), closes())
    }

    @Test fun `a request's reply is closed once when its call ends with no answer`() {
        hostMemory.copyBegan = CountDownLatch(1)
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        runBlocking(Dispatchers.Unconfined) {
            val call = async(start = CoroutineStart.UNDISPATCHED) { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
            hostMemory.copyBegan!!.await()
            call.cancel()
            hostMemory.copyMayEnd.countDown()
            call.join()
            assertTrue(call.isCancelled)
        }
        // A session that is not the delivery's has no Dart to take the answer, as one whose isolate ended has none.
        val ended = failure { host.request(SESSION + 1, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertEquals("the Dart isolate this reply was made for has ended", ended.message)
        assertEquals(listOf(1, 1), closes())
    }

    // ---- the block is the host's until its answer is sent

    @Test fun `a reply that is sent is not freed by the host`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertEquals(setOf(reply.address), hostMemory.blocks.keys)
        assertTrue(hostMemory.frees.isEmpty())
    }

    @Test fun `with no memory for the reply nothing is freed and the call says so`() {
        hostMemory.full = true
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertEquals("no-memory", error.code)
        assertEquals("there is no memory for a reply of ${NATIVE_REPLY_BYTES + 1} bytes", error.message)
        assertTrue(hostMemory.blocks.isEmpty() && hostMemory.frees.isEmpty())
    }

    @Test fun `a copy that fails after the allocation frees the block once, on every path`() {
        hostMemory.copyFails = true
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val first = pigeon { host.reserveJob() }
        val calls: List<suspend () -> Unit> =
            listOf(
                { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) },
                { host.mcp(SESSION, handle, json("x".repeat(NATIVE_REPLY_BYTES))) },
                { host.runJob(SESSION, handle, first, "big", big(NATIVE_REPLY_BYTES + 1)) },
                { host.awaitJob(SESSION, first) },
            )
        for (call in calls) assertEquals("internal", failure(call).code)
        assertEquals(4, hostMemory.blocks.size)
        assertEquals(hostMemory.blocks.keys.associateWith { 1 }, hostMemory.frees)
    }

    @Test fun `a call cancelled after the allocation frees the block once`() {
        hostMemory.copyBegan = CountDownLatch(1)
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        runBlocking(Dispatchers.Unconfined) {
            val call = async(start = CoroutineStart.UNDISPATCHED) { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
            hostMemory.copyBegan!!.await()
            call.cancel()
            hostMemory.copyMayEnd.countDown()
            call.join()
            assertTrue(call.isCancelled)
        }
        assertEquals(mapOf(hostMemory.blocks.keys.single() to 1), hostMemory.frees)
    }

    @Test fun `a reply made for a Flutter engine that detached meanwhile frees the block once`() {
        hostMemory.copyBegan = CountDownLatch(1)
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error =
            failure {
                val call = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
                hostMemory.copyBegan!!.await()
                host.detach()
                hostMemory.copyMayEnd.countDown()
                call.await()
            }
        assertEquals("not-started", error.code)
        assertEquals("the Flutter engine this reply was made for has detached", error.message)
        assertEquals(mapOf(hostMemory.blocks.keys.single() to 1), hostMemory.frees)
    }

    @Test fun `an engine that ends after its reply was sent frees nothing of it`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(SESSION, handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        pigeon { host.shutDown(handle) }
        // The reply is no host's from the moment it was sent, and a job's answer is held as text, never as a block.
        assertTrue(reply.inBlock())
        assertTrue(hostMemory.frees.isEmpty())
    }

    // ---- a recovery report

    @Test fun `a recovery report of exactly the size crosses as its lists, and no block is made`() {
        val text = "x".repeat((NATIVE_REPLY_BYTES - 6) / 5)
        registerReport("report-at-size", text)
        val host = counting()
        val handle = pigeon { host.startEngine("report-at-size", options) }
        val report = pigeon { host.recovery(SESSION, handle) }
        assertNull(report.carried)
        assertEquals(listOf(text), report.removed)
        assertEquals(listOf(marked(text, 'u')), report.untouched)
        assertEquals(listOf(marked(text, 'j')), report.journal)
        assertEquals(text, report.refused.single().path)
        assertEquals(marked(text, 'f'), report.failed.single().path)
        assertEquals("why", report.failed.single().reason)
        assertTrue(hostMemory.blocks.isEmpty())
    }

    @Test fun `a recovery report above the size crosses whole as one block, which the host does not free`() {
        val text = "é".repeat(NATIVE_REPLY_BYTES / 10 + 1)
        registerReport("report-above", text)
        val host = counting()
        val handle = pigeon { host.startEngine("report-above", options) }
        val report = pigeon { host.recovery(SESSION, handle) }
        assertTrue(report.removed.isEmpty() && report.untouched.isEmpty() && report.refused.isEmpty())
        assertTrue(report.failed.isEmpty() && report.journal.isEmpty())
        val carried = report.carried!!
        assertTrue(carried.inBlock())
        val tree = JSONObject(carried.text())
        val texts = mapOf("removed" to text, "untouched" to marked(text, 'u'), "journal" to marked(text, 'j'))
        for ((name, expected) in texts) assertEquals(name, expected, tree.getJSONArray(name).getString(0))
        for ((name, path) in mapOf("refused" to text, "failed" to marked(text, 'f'))) {
            val note = tree.getJSONArray(name).getJSONObject(0)
            assertEquals(name, path, note.getString("path"))
            assertEquals("why", note.getString("reason"))
        }
        assertTrue(hostMemory.frees.isEmpty())
    }

    @Test fun `a recovery report whose copy fails frees its block once`() {
        registerReport("report-copy-fails", "x".repeat(NATIVE_REPLY_BYTES / 5 + 1))
        hostMemory.copyFails = true
        val host = counting()
        val handle = pigeon { host.startEngine("report-copy-fails", options) }
        assertEquals("internal", failure { host.recovery(SESSION, handle) }.code)
        assertEquals(mapOf(hostMemory.blocks.keys.single() to 1), hostMemory.frees)
    }

    /** Memory that tells how long each copy into it was. */
    private class RecordingMemory(
        private val inner: CountingMemory,
    ) : FrameMemory by inner {
        val copied = CopyOnWriteArrayList<Int>()

        override fun copy(
            bytes: ByteArray,
            address: Long,
            offset: Long,
        ) {
            copied.add(bytes.size)
            inner.copy(bytes, address, offset)
        }
    }
}

/**
 * Knuth's multiplier for hashing by multiplication, 2654435761 as a signed 32-bit number: the top bytes of the indexes
 * times it run through every value in no order a piece's length repeats, so the pieces of a reply made of them differ.
 */
private const val KNUTH_MULTIPLIER = -0x61C8864F
