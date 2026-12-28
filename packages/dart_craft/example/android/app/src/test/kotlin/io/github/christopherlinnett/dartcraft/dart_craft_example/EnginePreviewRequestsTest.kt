package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.ffi.core.Engine as BoundaryEngine
import io.github.christopherlinnett.craftbridge.ffi.core.NoHandle
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.dartcraft.EnginePreviewRequests
import io.github.christopherlinnett.dartcraft.PREVIEW_REQUEST_METHOD
import io.github.christopherlinnett.dartcraft.PreviewRequests
import io.github.christopherlinnett.dartcraft.asBridgeEngine
import io.github.christopherlinnett.dartcraft.asPreviewingBridgeEngine
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

/** A preview's requests as the engine answers them itself, with an engine that records what it is asked. */
class EnginePreviewRequestsTest {
    private val asked = mutableListOf<Pair<String, String>>()

    /** The turn of each request in [asked]. */
    private val turns = mutableListOf<PreviewTurn>()

    private fun requests(reply: String = ANSWER) =
        EnginePreviewRequests { method, params, turn ->
            asked.add(method to params)
            turns.add(turn)
            reply
        }

    /** What these requests answer for [source] at [seconds] in a box of [width] by [height], asked on [turn]. */
    private suspend fun PreviewRequests.of(
        source: String,
        seconds: Double,
        width: Int,
        height: Int,
        turn: PreviewTurn = PreviewTurn.IN_ORDER,
    ) = previewParams(source(source), seconds, width, height, turn)

    private fun source(text: String) = text.toByteArray(Charsets.UTF_8)

    /** The answer the engine's [reply] is read as, for [source] at [seconds] in a box of one pixel. */
    private fun answerTo(
        source: ByteArray,
        seconds: Double = 0.0,
        reply: String = ANSWER,
    ) = runBlocking { requests(reply).previewParams(source, seconds, 1, 1, PreviewTurn.IN_ORDER) }

    /** An answer of the engine's with one part of it written otherwise. */
    private fun answer(
        text: String = "\"r\"",
        width: String = "1",
        height: String = "1",
    ) = """{"requestText":$text,"contentWidth":$width,"contentHeight":$height}"""

    @Test fun `the engine's own method is asked, with the source's fields and the frame's time and box`() =
        runBlocking {
            val params = requests().of("""{"comp":"Main"}""", 1.5, 640, 360)
            assertEquals(listOf(PREVIEW_REQUEST_METHOD), asked.map { it.first })
            assertEquals(mapOf("comp" to "Main", "time" to 1.5, "width" to 640, "height" to 360), fieldsOf(asked.single().second))
            assertEquals("the request text", params.params)
            assertEquals(320, params.contentWidth)
            assertEquals(180, params.contentHeight)
        }

    @Test fun `the method is previewRequest, the name the parent's SDKs send`() {
        assertEquals("previewRequest", PREVIEW_REQUEST_METHOD)
    }

    @Test fun `a source with no field asks for the active composition with the time and box alone`() =
        runBlocking {
            requests().of("{}", 0.0, 10, 20)
            assertEquals(mapOf("time" to 0.0, "width" to 10, "height" to 20), fieldsOf(asked.single().second))
        }

    @Test fun `a time reaches the engine as the double the pacer chose, at every rate a composition has`() =
        runBlocking {
            val times = listOf(1001.0 / 24000, 1.0 / 24, 1001.0 / 30000, 1.0 / 30, 1.0 / 60, 7 * 1001.0 / 24000, 299.0 / 30)
            for (time in times) requests().of("{}", time, 1, 1)
            assertEquals(times, asked.map { JSONObject(it.second).getDouble("time") })
        }

    @Test fun `bytes that are no text in braces are refused as invalid parameters, and nothing is asked`() {
        val inBraces = { bytes: List<Int> -> (listOf(0x7B) + bytes + 0x7D).map(Int::toByte).toByteArray() }
        val refused =
            listOf("", " ", "{", "}", "}{", "[1]", "5", "null", "\"comp\"", "{}x", "x{}", "{}\u0000", "\u0000{}", "\uFEFF{}", "\u00A0{}")
                .associateWith(::source) +
                mapOf(
                    "UTF-16, the low byte first" to """{"comp":1}""".toByteArray(Charsets.UTF_16LE),
                    "UTF-16, the high byte first" to """{"comp":1}""".toByteArray(Charsets.UTF_16BE),
                    "a byte that is no UTF-8" to inBraces(listOf(0x22, 0xFF, 0x22, 0x3A, 0x31)),
                    "a surrogate written as UTF-8" to inBraces(listOf(0x22, 0xED, 0xA0, 0x80, 0x22, 0x3A, 0x31)),
                    "a space written too long" to inBraces(listOf(0xC0, 0xA0)),
                )
        for ((what, bytes) in refused) {
            val thrown = assertThrows("`$what` was taken", InvalidParamsException::class.java) { answerTo(bytes) }
            assertEquals(what, "a preview's source is no JSON object", thrown.message)
            assertEquals(what, "a preview's source is no JSON object", thrown.detail)
        }
        assertEquals(emptyList<Pair<String, String>>(), asked)
    }

    @Test fun `a source's fields reach the engine as the text they are, with the frame's after them`() {
        val deep = "[".repeat(20_000) + "]".repeat(20_000)
        val held =
            listOf(
                "\"comp\":\"Main\"",
                " \"b\" : 1.0 ,\r\n\t\"a\" : [ -0 ] ",
                "\"comp\":12345678901234567890",
                "\"comp\":\"\\ud800\"",
                "\"comp\":\"\uD83D\uDE00\"",
                // Whether these are JSON, and which of two values a key has, is the engine's to say.
                "\"time\":9,\"comp\":1,\"comp\":2",
                "comp: 1",
                "},{",
                "\u00A0",
                "\"more\":$deep",
            )
        for (fields in held) answerTo(source(" \r\n\t{$fields}\t\n\r "))
        assertEquals(held.map { "{$it,\"time\":0.0,\"width\":1,\"height\":1}" }, asked.map { it.second })
        asked.clear()
        for (nothing in listOf("", " ", " \t\r\n")) answerTo(source("{$nothing}"))
        assertEquals(listOf("", " ", " \t\r\n").map { "{$it\"time\":0.0,\"width\":1,\"height\":1}" }, asked.map { it.second })
    }

    @Test fun `the engine is asked on the turn the frame takes`() =
        runBlocking {
            for (turn in PreviewTurn.entries) requests().of("{}", 0.0, 1, 1, turn)
            assertEquals(PreviewTurn.entries, turns)
        }

    @Test fun `a time that is no finite number is refused as invalid parameters, and nothing is asked`() {
        for (bad in listOf(Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY)) {
            val refused = assertThrows("$bad was taken", InvalidParamsException::class.java) { answerTo(source("{}"), bad) }
            assertEquals("a preview's time is no finite number", refused.message)
            assertEquals("a preview's time is no finite number", refused.detail)
        }
        assertEquals(emptyList<Pair<String, String>>(), asked)
    }

    @Test fun `an answer is read by its three fields, whatever else it holds`() {
        val gained = """{"contentWidth":320.0,"zoom":2,"requestText":"","request":null,"contentHeight":180}"""
        val params = requests(gained).let { runBlocking { it.of("{}", 0.0, 1, 1) } }
        assertEquals(Triple("", 320, 180), Triple(params.params, params.contentWidth, params.contentHeight))
    }

    @Test fun `an answer without the request and the pixel size is the internal kind, in the parent's own words`() {
        val shapeless =
            listOf("", "no", "[]", "null", "{}", answer("1"), answer("null"), answer("true")) +
                listOf("\"320\"", "1.5", "true", "null", "3000000000").flatMap { listOf(answer(width = it), answer(height = it)) } +
                listOf("""{"requestText":"r","contentWidth":1}""", """{"contentWidth":1,"contentHeight":1}""")
        for (reply in shapeless) {
            val refused = assertThrows("`$reply` was taken", InternalErrorException::class.java) { answerTo(source("{}"), reply = reply) }
            assertEquals("the engine's `previewRequest` answered a document without a request and a pixel size", refused.message)
        }
    }

    @Test fun `what the engine refuses with reaches the caller as it is`() {
        val refusal = InvalidParamsException("`previewRequest`: a box with a side below 1", "a box with a side below 1")
        val failing = EnginePreviewRequests { _, _, _ -> throw refusal }
        val caught = assertThrows(InvalidParamsException::class.java) { runBlocking { failing.of("{}", 0.0, 0, 0) } }
        assertSame(refusal, caught)
    }

    @Test fun `an engine answered as a previewing one asks its own method for a request, with its GPU preview`() {
        val boundary =
            object : BoundaryEngine(NoHandle) {
                override suspend fun requestWithTurn(
                    method: String,
                    params: String,
                    turn: PreviewTurn,
                ): String {
                    asked.add(method to params)
                    turns.add(turn)
                    return ANSWER
                }
            }
        val engine = Engine.fromBoundary(boundary)
        val previewing = engine.asPreviewingBridgeEngine()
        val params = runBlocking { (previewing as PreviewRequests).of("{}", 0.5, 10, 20, PreviewTurn.UNLESS_BUSY) }
        assertEquals("the request text", params.params)
        assertEquals(PREVIEW_REQUEST_METHOD to mapOf("time" to 0.5, "width" to 10, "height" to 20), asked.single().let { it.first to fieldsOf(it.second) })
        assertEquals(PreviewTurn.UNLESS_BUSY, turns.single())
        assertNotNull(previewing.gpuPreview)
        assertFalse(engine.asBridgeEngine() is PreviewRequests)
    }

    /** The request's fields, each as the type the engine reads it as: a time a double, a box side a whole number. */
    private fun fieldsOf(text: String): Map<String, Any> {
        val fields = JSONObject(text)
        return fields.keys().asSequence().associateWith { key ->
            if (key == "time") fields.getDouble(key) else fields.get(key)
        }
    }

    private companion object {
        const val ANSWER = """{"request":{"comp":"Main"},"requestText":"the request text","contentWidth":320,"contentHeight":180}"""
    }
}
