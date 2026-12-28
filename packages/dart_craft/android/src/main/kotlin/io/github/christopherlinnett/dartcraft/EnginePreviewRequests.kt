package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import org.json.JSONException
import org.json.JSONObject
import java.nio.charset.CharacterCodingException
import kotlin.math.abs

/**
 * The method of an engine's own method table that answers a preview's frame request, under the name the parent's SDK
 * of such an engine gives its typed call.
 */
const val PREVIEW_REQUEST_METHOD = "previewRequest"

/** JSON's own white space, and no other. */
private const val JSON_SPACE = " \t\n\r"

/**
 * A preview's frame requests as the engine answers them itself, for a plugin whose engine has a
 * [PREVIEW_REQUEST_METHOD]: the plugin writes none and the core writes none, since the request a frame is drawn from
 * is the engine's own text, passed on as it is.
 *
 * What is asked is the preview's source, the method's own parameters but the three the core adds for each frame:
 * `time` in seconds (the double the pacer chose, written so that it reads back as the same double), and `width` and
 * `height` of the box the content is fitted in. Of the answer the core reads `requestText`, `contentWidth` and
 * `contentHeight`, and nothing else it holds. [ask] sends one request to the engine, on the turn it is given, and answers
 * its reply's JSON text.
 */
class EnginePreviewRequests(
    private val ask: suspend (method: String, params: String, turn: PreviewTurn) -> String,
) : PreviewRequests {
    /**
     * The engine's request for a frame of [source] at [seconds], fitted inside [width] x [height], asked on [turn].
     *
     * @throws InvalidParamsException for a source that is no text in braces or a time that is no finite number,
     * [InternalErrorException] for an answer without the request and the size, and whatever the engine refuses the
     * request with, a source that is no JSON and `BusyException` as [turn] says among it.
     */
    override suspend fun previewParams(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
        turn: PreviewTurn,
    ): PreviewParams {
        if (!seconds.isFinite()) throw refused("a preview's time is no finite number")
        return answerOf(ask(PREVIEW_REQUEST_METHOD, paramsOf(source, seconds, width, height), turn))
    }

    /**
     * The method's parameters: [source] with the frame's three fields written after its own.
     *
     * The source is joined to as the text it is and never read here, so that one reader says what a source is, on both
     * platforms: the engine's own, which reads every call's parameters. What it refuses, it refuses in its own words:
     * the joined text is JSON only where the source is a JSON object by itself.
     */
    private fun paramsOf(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
    ): String {
        val fields = fieldsOf(source) ?: throw refused("a preview's source is no JSON object")
        val comma = if (fields.all { it in JSON_SPACE }) "" else ","
        return "{$fields$comma\"time\":$seconds,\"width\":$width,\"height\":$height}"
    }

    /** What stands between the braces of [source], or null for bytes that are no UTF-8 text in braces. */
    private fun fieldsOf(source: ByteArray): String? {
        val text =
            try {
                source.decodeToString(throwOnInvalidSequence = true)
            } catch (
                @Suppress("SwallowedException") unread: CharacterCodingException,
            ) {
                return null
            }
        val first = text.indexOfFirst { it !in JSON_SPACE }
        val last = text.indexOfLast { it !in JSON_SPACE }
        return if (first < last && text[first] == '{' && text[last] == '}') text.substring(first + 1, last) else null
    }

    private fun answerOf(reply: String): PreviewParams {
        val answer =
            try {
                JSONObject(reply)
            } catch (
                @Suppress("SwallowedException") unread: JSONException,
            ) {
                null
            }
        val text = answer?.opt("requestText") as? String
        val contentWidth = answer?.pixels("contentWidth")
        val contentHeight = answer?.pixels("contentHeight")
        if (text == null || contentWidth == null || contentHeight == null) {
            // The words the parent's SDKs refuse such an answer with.
            val words = "the engine's `$PREVIEW_REQUEST_METHOD` answered a document without a request and a pixel size"
            throw InternalErrorException(words, words)
        }
        return PreviewParams(text, contentWidth, contentHeight)
    }

    /** The whole number under [key], by its type: `getInt` would make a number of a text, and cut a fraction off. */
    private fun JSONObject.pixels(key: String): Int? =
        (opt(key) as? Number)?.toDouble()?.takeIf { it % 1 == 0.0 && abs(it) <= Int.MAX_VALUE }?.toInt()

    private fun refused(words: String) = InvalidParamsException(words, words)
}
