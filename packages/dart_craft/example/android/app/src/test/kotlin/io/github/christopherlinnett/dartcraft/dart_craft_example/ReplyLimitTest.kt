package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.MAX_FAILURE_TEXT_BYTES
import io.github.christopherlinnett.dartcraft.MAX_REPLY_BYTES
import io.github.christopherlinnett.dartcraft.RecoveryMessage
import io.github.christopherlinnett.dartcraft.RecoveryNoteMessage
import io.github.christopherlinnett.dartcraft.heldToFailureLimit
import io.github.christopherlinnett.dartcraft.refuseIfOver
import io.github.christopherlinnett.dartcraft.refusedIfOver
import io.github.christopherlinnett.dartcraft.utf8Length
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

/** The largest reply the bridge carries, and the typed error above it, with the stand-in engine. */
class ReplyLimitTest : HostTesting() {
    private val encoded = AtomicInteger()

    /** A host that counts the replies it makes bytes of: a refused reply is never one of them. */
    private fun counting() =
        host {
            encoded.incrementAndGet()
            it.toByteArray(Charsets.UTF_8)
        }

    /** The words the bridge refuses a reply of [size] bytes with. */
    private fun words(size: Int) = "the reply is $size bytes, over the $MAX_REPLY_BYTES bytes the bridge carries"

    // ---- a request

    @Test fun `a reply of exactly the limit crosses`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // The stand-in's reply is the letters between two quotes.
        val reply = pigeon { host.request(SESSION, handle, "big", json("""{"bytes":${MAX_REPLY_BYTES - 2}}""")) }
        assertEquals(MAX_REPLY_BYTES.toLong(), reply.byteLength)
    }

    @Test fun `a reply one byte over the limit is refused by name, size and limit, and never copied`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        val error = failure { host.request(SESSION, handle, "big", json("""{"bytes":${MAX_REPLY_BYTES - 1}}""")) }
        assertEquals("reply-too-large", error.code)
        assertEquals(words(MAX_REPLY_BYTES + 1), error.message)
        assertEquals(mapOf("size" to MAX_REPLY_BYTES + 1L, "limit" to MAX_REPLY_BYTES.toLong()), error.details)
        assertEquals(emptyList<Int>(), WatchedEngine.newest!!.replies.single().reads.toList())
    }

    @Test fun `a command whose reply is refused has still changed the document`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.request(SESSION, handle, "edit", json("""{"bytes":${MAX_REPLY_BYTES * 2}}""")) }
        assertEquals("reply-too-large", error.code)
        assertEquals("""{"edits":1}""", pigeon { host.request(SESSION, handle, "edits", json("{}")) }.text())
    }

    @Test fun `the engine goes on after a refusal and the next call answers`() {
        val host = counting()
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        failure { host.request(SESSION, handle, "big", json("""{"bytes":${MAX_REPLY_BYTES * 2}}""")) }
        assertEquals("""{"after":true}""", pigeon { host.request(SESSION, handle, "echo", json("""{"after":true}""")) }.text())
        // The refused reply was read nowhere, and the next was read whole, once.
        assertEquals(listOf(0, 1), WatchedEngine.newest!!.replies.map { it.reads.size })
    }

    @Test fun `a reply is held to its bytes, not to its characters`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // Two bytes a letter: under the limit in characters, and over it in bytes.
        val letters = MAX_REPLY_BYTES / 2
        val text = "é".repeat(letters + 1)
        val params = """{"a":"$text"}"""
        val size = params.utf8Length()
        assertTrue(params.length < MAX_REPLY_BYTES && size > MAX_REPLY_BYTES)
        assertEquals(words(size.toInt()), failure { host.request(SESSION, handle, "echo", json(params)) }.message)
        val fits = """{"a":"${"é".repeat(letters - 10)}"}"""
        assertEquals(fits.utf8Length(), pigeon { host.request(SESSION, handle, "echo", json(fits)) }.byteLength)
    }

    // ---- an mcp line

    @Test fun `an mcp reply over the limit is refused as a request's is`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // The stand-in answers `re:` and the line.
        val atLimit = "x".repeat(MAX_REPLY_BYTES - 3)
        assertEquals(MAX_REPLY_BYTES.toLong(), pigeon { host.mcp(SESSION, handle, json(atLimit)) }!!.byteLength)
        val encodedBefore = encoded.get()
        val error = failure { host.mcp(SESSION, handle, json(atLimit + "x")) }
        assertEquals("reply-too-large", error.code)
        assertEquals(words(MAX_REPLY_BYTES + 1), error.message)
        assertEquals(encodedBefore, encoded.get())
    }

    // ---- a job's result

    @Test fun `a job's result over the limit fails the job's own call, and the answer is the same when it is joined`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }
        val error = failure { host.runJob(SESSION, handle, job, "big", json("""{"bytes":${MAX_REPLY_BYTES - 1}}""")) }
        assertEquals("reply-too-large", error.code)
        assertEquals(words(MAX_REPLY_BYTES + 1), error.message)
        assertEquals(0, encoded.get())
        // A Dart that restarted joins the job the host still holds, and is told the same.
        assertEquals(words(MAX_REPLY_BYTES + 1), failure { host.awaitJob(SESSION, job) }.message)
        assertEquals(0, encoded.get())
        pigeon { host.forgetJob(job) }
        val next = pigeon { host.reserveJob() }
        assertEquals("{}", pigeon { host.runJob(SESSION, handle, next, "echo", json("{}")) }.text())
    }

    @Test fun `a job's result of exactly the limit crosses`() {
        val host = counting()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }
        assertEquals(MAX_REPLY_BYTES.toLong(), pigeon { host.runJob(SESSION, handle, job, "big", json("""{"bytes":${MAX_REPLY_BYTES - 2}}""")) }.byteLength)
    }

    // ---- a frame is no reply

    @Test fun `a frame larger than a reply may be crosses, because only its address does`() {
        val memory = CountingMemory()
        val host = host(memory = memory)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val frame = pigeon { host.frame(SESSION, handle, json("""{"width":2200,"height":2000}"""), FrameFormatMessage.BGRA8PREMULTIPLIED) }
        assertEquals(2200L * 2000 * 4, frame.byteLength)
        assertTrue(frame.byteLength > MAX_REPLY_BYTES)
    }

    // ---- a failure's words

    private val cut = " [cut: a failure's text crosses as at most $MAX_FAILURE_TEXT_BYTES bytes]"

    @Test fun `every text of a failure is held to its limit, and the failure keeps its kind and step`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val long = "é".repeat(MAX_FAILURE_TEXT_BYTES)
        val error =
            failure {
                host.request(SESSION, handle, "fail", json("""{"kind":"commandFailed","detail":"$long","command":"$long","step":3}"""))
            }
        assertEquals("commandFailed", error.code)
        val parts = error.details as Map<*, *>
        assertEquals(3L, parts["step"])
        for (text in listOf(error.message!!, parts["detail"] as String, parts["command"] as String)) {
            assertTrue(text.endsWith(cut))
            assertTrue(text.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
        }
    }

    @Test fun `a job's failure is held too, and reads the same when it is joined`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }
        val params = json("""{"kind":"notFound","detail":"${"x".repeat(MAX_FAILURE_TEXT_BYTES * 2)}"}""")
        val ran = failure { host.runJob(SESSION, handle, job, "fail", params) }
        val joined = failure { host.awaitJob(SESSION, job) }
        val detail = (ran.details as Map<*, *>)["detail"] as String
        assertEquals(MAX_FAILURE_TEXT_BYTES.toLong(), detail.utf8Length())
        assertEquals(detail, (joined.details as Map<*, *>)["detail"])
    }

    @Test fun `a text of exactly the limit is not cut, and one byte more is`() {
        val exact = "x".repeat(MAX_FAILURE_TEXT_BYTES)
        assertEquals(exact, exact.heldToFailureLimit())
        val over = exact + "x"
        val held = over.heldToFailureLimit()
        assertTrue(held.endsWith(cut))
        assertEquals(MAX_FAILURE_TEXT_BYTES.toLong(), held.utf8Length())
        assertEquals(held, held.heldToFailureLimit())
    }

    // Swift's test of this rule holds the same figures, so both sides cut a text to the same text.
    @Test fun `a cut keeps whole characters and as many of them as fit for every width of one`() {
        for ((character, width) in listOf("é" to 2, "日" to 3, "🎞" to 4)) {
            for (padding in 0..3) {
                val held = ("x".repeat(padding) + character.repeat(MAX_FAILURE_TEXT_BYTES)).heldToFailureLimit()
                val room = MAX_FAILURE_TEXT_BYTES - cut.length - padding
                assertEquals("x".repeat(padding) + character.repeat(room / width) + cut, held)
            }
        }
    }

    @Test fun `a cut counts a surrogate with no partner as three bytes`() {
        val room = MAX_FAILURE_TEXT_BYTES - cut.length
        val held = ("x".repeat(room - 3) + "\uD83C" + "y".repeat(cut.length + 10)).heldToFailureLimit()
        assertEquals("x".repeat(room - 3) + "\uD83C" + cut, held)
        assertEquals(MAX_FAILURE_TEXT_BYTES.toLong(), held.utf8Length())
        assertTrue(held.toByteArray(Charsets.UTF_8).size <= MAX_FAILURE_TEXT_BYTES)
    }

    @Test fun `the words of an mcp line the engine refuses and of an engine that fails to start are held too`() {
        val long = "é".repeat(MAX_FAILURE_TEXT_BYTES)
        EngineRegistry.register("refusing-mcp") { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override suspend fun mcp(line: String): String? = throw NotFoundException(long, long)
            }
        }
        EngineRegistry.register("failing-start") { _, _, _ -> throw NotFoundException(long, long) }
        val host = host()
        val handle = pigeon { host.startEngine("refusing-mcp", options) }
        val refused = failure { host.mcp(SESSION, handle, json("{}")) }
        val notStarted = failure { host.startEngine("failing-start", options) }
        for (error in listOf(refused, notStarted)) {
            assertEquals("notFound", error.code)
            assertTrue(error.message!!.endsWith(cut))
            assertTrue((error.details as Map<*, *>)["detail"].toString().endsWith(cut))
            assertTrue(error.message!!.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
        }
    }

    // ---- a recovery report

    @Test fun `a recovery report over the limit is refused, counting every list`() {
        val text = "x".repeat(10)
        val note = RecoveryNoteMessage(path = text, reason = text)
        val lists: List<(List<String>, List<RecoveryNoteMessage>) -> RecoveryMessage> =
            listOf(
                { texts, _ -> RecoveryMessage(texts, emptyList(), emptyList(), emptyList(), emptyList()) },
                { texts, _ -> RecoveryMessage(emptyList(), texts, emptyList(), emptyList(), emptyList()) },
                { _, notes -> RecoveryMessage(emptyList(), emptyList(), notes, emptyList(), emptyList()) },
                { _, notes -> RecoveryMessage(emptyList(), emptyList(), emptyList(), notes, emptyList()) },
                { texts, _ -> RecoveryMessage(emptyList(), emptyList(), emptyList(), emptyList(), texts) },
            )
        for (make in lists) {
            val report = make(listOf(text, text), listOf(note))
            assertEquals(report, report.refusedIfOver(20))
            val error = failure { report.refusedIfOver(19) }
            assertEquals("reply-too-large", error.code)
            assertEquals("the reply is 20 bytes, over the 19 bytes the bridge carries", error.message)
        }
    }

    /** Registers under [noun] an engine whose recovery report is one byte over the limit. */
    private fun registerLongRecovery(noun: String) {
        val line = "x".repeat(MAX_REPLY_BYTES / 2)
        EngineRegistry.register(noun) { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override fun recovery() =
                    Recovery(
                        removed = listOf(line, line, "x"),
                        untouched = emptyList(),
                        refused = emptyList<RecoveryNote>(),
                        failed = emptyList(),
                        journal = emptyList(),
                    )
            }
        }
    }

    @Test fun `the host holds a recovery report to the limit`() {
        registerLongRecovery("long-recovery")
        val host = host()
        // The start succeeded, and the refusal is made again each time the report is asked for.
        val handle = pigeon { host.startEngine("long-recovery", options) }
        repeat(2) {
            val error = failure { host.recovery(SESSION, handle) }
            assertEquals("reply-too-large", error.code)
            assertEquals(words(MAX_REPLY_BYTES + 1), error.message)
        }
    }

    @Test fun `the host holds a recovery report to the limit after the engine has ended`() {
        registerLongRecovery("long-recovery-ended")
        val host = host()
        // The report over the limit fails neither the start, nor the end, nor a second shut down of the engine.
        val handle = pigeon { host.startEngine("long-recovery-ended", options) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        // The report the host remembers is held to the limit as what a live engine answers is.
        repeat(2) {
            val error = failure { host.recovery(SESSION, handle) }
            assertEquals("reply-too-large", error.code)
            assertEquals(words(MAX_REPLY_BYTES + 1), error.message)
        }
    }

    @Test fun `a recovery that failed answers the same cut failure after the end`() {
        val long = "é".repeat(MAX_FAILURE_TEXT_BYTES)
        EngineRegistry.register("long-recovery-fails") { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override fun recovery(): Recovery = throw IoException(long, long)
            }
        }
        val host = host()
        // The failure is held at the start and told, cut to the limit, while the engine runs; the end of the engine
        // is clean, as the report is no failure of it; and the words the host remembers answer as the same bytes,
        // of the same kind, however often they are asked.
        val handle = pigeon { host.startEngine("long-recovery-fails", options) }
        val before = failure { host.recovery(SESSION, handle) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        val after = failure { host.recovery(SESSION, handle) }
        val again = failure { host.recovery(SESSION, handle) }
        for (error in listOf(before, after, again)) {
            assertEquals("io", error.code)
            assertTrue(error.message!!.endsWith(cut))
            assertTrue(error.message!!.utf8Length() <= MAX_FAILURE_TEXT_BYTES)
        }
        // The host keeps the failure whole and cuts it each time it crosses, to the same bytes each time.
        assertEquals(before.message, after.message)
        assertEquals(before.message, again.message)
        assertEquals(before.details, again.details)
    }

    // ---- counting the bytes

    @Test fun `the count of a text's bytes is the encoder's for well-formed text and never below it for any`() {
        val check = JSONObject(StandInEngine.utf8Check())
        assertEquals(0, check.getJSONArray("below").length())
        assertEquals(0, check.getJSONArray("inexact").length())
        assertTrue(check.getInt("samples") > 2_000)
        assertEquals(4L, "🎞".utf8Length())
    }

    @Test fun `a text too short to need a count answers none, and a longer one the count the refusal made`() {
        assertNull("short".refuseIfOver())
        // Few enough bytes to cross, and too many characters for the bounds to say so without counting.
        val text = "é".repeat(MAX_REPLY_BYTES / 3 + 1)
        assertEquals(2L * text.length, text.refuseIfOver())
    }

    // Android 10's encoder reads any next character with the bit 0x400 set as a second half, so a first half before
    // one makes four bytes there. The JVM's encoder, which this test runs on, cannot show that, so the figures are held.
    @Test fun `a surrogate with no partner counts three bytes wherever it stands`() {
        val shapes =
            listOf(
                "\uD83C" to 3,
                "\uDF9E" to 3,
                "\uD83Ca" to 4,
                "a\uD83C" to 4,
                "\uDF9Ea" to 4,
                "a\uDF9E" to 4,
                "\uDF9E\uD83C" to 6,
                "\uD83C🎞" to 7,
                "\uD83CЀ" to 5,
                "\uD83Cࠀ" to 6,
            )
        for ((text, bytes) in shapes) assertEquals(text, bytes.toLong(), text.utf8Length())
    }
}
