package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FrameMemory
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
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val small = pigeon { host.request(handle, "big", big(NATIVE_REPLY_BYTES)) }
        assertTrue(small.inBytes())
        assertEquals(NATIVE_REPLY_BYTES.toLong(), small.byteLength)
        val large = pigeon { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertTrue(large.inBlock())
        assertEquals(NATIVE_REPLY_BYTES + 1L, large.byteLength)
        // Below the size the path is the one it always was: the reply was made bytes by the host's own encoder.
        assertEquals(1, encoded.get())
    }

    @Test fun `every path a reply crosses by makes the same two forms`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }
        val line = "x".repeat(NATIVE_REPLY_BYTES - 3)
        val atSize = listOf(
            pigeon { host.mcp(handle, json(line)) }!!,
            pigeon { host.runJob(handle, job, "big", big(NATIVE_REPLY_BYTES)) },
            pigeon { host.awaitJob(job) },
        )
        assertTrue(atSize.all { it.inBytes() && it.byteLength == NATIVE_REPLY_BYTES.toLong() })
        val longer = pigeon { host.reserveJob() }
        val over = listOf(
            pigeon { host.mcp(handle, json(line + "x")) }!!,
            pigeon { host.runJob(handle, longer, "big", big(NATIVE_REPLY_BYTES + 1)) },
            pigeon { host.awaitJob(longer) },
        )
        assertTrue(over.all { it.inBlock() && it.byteLength == NATIVE_REPLY_BYTES + 1L })
    }

    @Test fun `the block holds the reply's bytes, whatever the characters and wherever a piece ends`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // Two, three and four bytes a character, the four-byte ones as pairs that the first piece boundary may meet.
        for (width in listOf("é", "日", "🎞", "a🎞", "é日🎞x")) {
            val text = """{"a":"${width.repeat(NATIVE_REPLY_BYTES / width.length)}"}"""
            val expected = text.toByteArray(Charsets.UTF_8)
            val reply = pigeon { host.request(handle, "echo", json(text)) }
            assertTrue(width, reply.inBlock())
            assertEquals(width, expected.size.toLong(), reply.byteLength)
            assertArrayEquals(width, expected, reply.bytes())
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
        var answer = ""
        EngineRegistry.register("fixed-text") { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override suspend fun request(
                    method: String,
                    params: String,
                ) = answer
            }
        }
        val host = counting()
        val handle = pigeon { host.startEngine("fixed-text", options) }
        for ((index, text) in texts.withIndex()) {
            answer = text
            val reply = pigeon { host.request(handle, "any", json("{}")) }
            assertTrue("text $index", reply.inBlock())
            assertArrayEquals("text $index", text.toByteArray(Charsets.UTF_8), reply.bytes())
        }
    }

    @Test fun `a large reply is copied in pieces and never made whole as bytes`() {
        val pieces = RecordingMemory(hostMemory)
        val host = host(memory = pieces)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(handle, "big", big(8 * 1024 * 1024)) }
        assertEquals(8L * 1024 * 1024, reply.byteLength)
        assertEquals(reply.byteLength, pieces.copied.sum().toLong())
        // The encoder is never asked for the reply: the host's own (a unit test counts it) does not run, and no copy
        // is larger than a few thousand characters' worth.
        assertTrue(pieces.copied.max() <= 3 * 32 * 1024)
        assertTrue(pieces.copied.size > 100)
    }

    @Test fun `a reply over the limit allocates nothing`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        failure { host.request(handle, "big", big(io.github.christopherlinnett.dartcraft.MAX_REPLY_BYTES + 1)) }
        assertTrue(hostMemory.blocks.isEmpty())
    }

    // ---- the block is Dart's once the answer is sent, and the host's until then

    @Test fun `a reply that is sent is not freed by the host`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        assertEquals(setOf(reply.address), hostMemory.blocks.keys)
        assertTrue(hostMemory.frees.isEmpty())
    }

    @Test fun `with no memory for the reply nothing is freed and the call says so`() {
        hostMemory.full = true
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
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
                { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) },
                { host.mcp(handle, json("x".repeat(NATIVE_REPLY_BYTES))) },
                { host.runJob(handle, first, "big", big(NATIVE_REPLY_BYTES + 1)) },
                { host.awaitJob(first) },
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
            val call = async(start = CoroutineStart.UNDISPATCHED) { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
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
                val call = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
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
        val reply = pigeon { host.request(handle, "big", big(NATIVE_REPLY_BYTES + 1)) }
        pigeon { host.shutDown(handle) }
        // The reply is Dart's from the moment it was sent, and a job's answer is held as text, never as a block.
        assertTrue(reply.inBlock())
        assertTrue(hostMemory.frees.isEmpty())
    }

    // ---- a recovery report

    /** [text] with its last character replaced by [tag]: the same size where that character is one byte. */
    private fun marked(
        text: String,
        tag: Char,
    ) = text.dropLast(1) + tag

    /**
     * Registers under [noun] an engine whose report holds [text] in each of its five lists, each list's own marked, so
     * a list that crossed under another's name shows.
     */
    private fun registerReport(
        noun: String,
        text: String,
    ) {
        EngineRegistry.register(noun) { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override fun recovery() =
                    Recovery(
                        removed = listOf(text),
                        untouched = listOf(marked(text, 'u')),
                        refused = listOf(RecoveryNote(path = text, reason = "why")),
                        failed = listOf(RecoveryNote(path = marked(text, 'f'), reason = "why")),
                        journal = listOf(marked(text, 'j')),
                    )
            }
        }
    }

    @Test fun `a recovery report of exactly the size crosses as its lists, and no block is made`() {
        val text = "x".repeat((NATIVE_REPLY_BYTES - 6) / 5)
        registerReport("report-at-size", text)
        val host = counting()
        val handle = pigeon { host.startEngine("report-at-size", options) }
        val report = pigeon { host.recovery(handle) }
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
        val report = pigeon { host.recovery(handle) }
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
        assertEquals("internal", failure { host.recovery(handle) }.code)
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
