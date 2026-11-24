package io.github.christopherlinnett.dartcraft

/**
 * The most bytes of reply the bridge carries, the same number as Swift's `maxReplyBytes` and Dart's `maxReplyBytes`
 * (a test holds the three to one number).
 *
 * Before a reply crossed as native memory, one was held in the Java heap several times over on its way to Dart: as the
 * engine's text, as its UTF-8 bytes, in the codec's buffer as it grows, and in the direct buffer the channel hands the
 * engine. On a device whose heap may grow to 192 MB, replies through 48 MB came back and a 56 MB one ended the app,
 * with an `OutOfMemoryError` thrown by the channel's own encoding, which no code of the plugin can catch, so the limit
 * is a third of the last size that came back there. A reply above [NATIVE_REPLY_BYTES] now leaves only the engine's
 * own text in the heap, which the parent's `Engine.request` answers as a `String`. A heap with less room than that
 * text still fails, in the engine's own allocation or the host's, as a typed failure with the app going on.
 */
const val MAX_REPLY_BYTES = 16 * 1024 * 1024

/**
 * The most bytes of reply that cross as bytes, the same number as Swift's `nativeReplyBytes` and Dart's
 * `nativeReplyBytes` (a test holds the three to one number). A longer reply is encoded into native memory in
 * pieces and crosses as the address of that memory, as a frame does, so that its bytes never sit in the Java heap
 * whole: bytes the channel carries are held there several times over, where nothing can catch the failure of a
 * heap that has too little room.
 */
const val NATIVE_REPLY_BYTES = 1024 * 1024

/**
 * The most bytes of UTF-8 each text of a failure carries, the same number as Swift's `maxFailureTextBytes` and Dart's
 * `maxFailureTextBytes`. A failure's words are the engine's and can be of any length, and they cross by the same
 * channel as a reply, so a failure that held a whole oversized text would end the app the limit protects. A sentence
 * for a person fits many times over, and the kind of the failure, which is what an app acts on, is never cut.
 */
const val MAX_FAILURE_TEXT_BYTES = 64 * 1024

/**
 * Refuses a reply of text [this] that is more than [limit] bytes once it is UTF-8, as the bridge's own
 * `reply-too-large`, naming the reply's size and the limit. It counts the bytes without making them, so a reply the
 * bridge will not carry is never copied, and answers the count, or `null` for a text too short to need one.
 */
fun String.refuseIfOver(limit: Int = MAX_REPLY_BYTES): Long? {
    // A character is at least one byte and at most three, so only a reply between these two bounds is counted.
    if (length.toLong() * MAX_BYTES_PER_CHAR <= limit) return null
    val size = utf8Length()
    if (size > limit) throw replyTooLarge(size, limit)
    return size
}

/**
 * This report, refused as a reply is when its texts together are more than [limit] bytes of UTF-8. A list of paths
 * cut short would say something untrue about what a start did, so the report crosses whole or not at all.
 */
fun RecoveryMessage.refusedIfOver(limit: Int = MAX_REPLY_BYTES): RecoveryMessage {
    val size = textBytes()
    if (size > limit) throw replyTooLarge(size, limit)
    return this
}

/** The bytes of UTF-8 of every text of this report. */
internal fun RecoveryMessage.textBytes(): Long =
    (removed + untouched + journal).sumOf { it.utf8Length() } +
        (refused + failed).sumOf { it.path.utf8Length() + it.reason.utf8Length() }

/** The bridge's refusal of a reply of [size] bytes, with both numbers as data for an app to act on. */
private fun replyTooLarge(
    size: Long,
    limit: Int,
) = FlutterError(
    "reply-too-large",
    "the reply is $size bytes, over the $limit bytes the bridge carries",
    mapOf("size" to size, "limit" to limit.toLong()),
)

/** This failure with each of its texts held to [MAX_FAILURE_TEXT_BYTES], or itself when none is longer. */
internal fun FlutterError.heldToFailureLimit(): FlutterError {
    val parts = details as? Map<*, *>
    val heldParts = parts?.mapValues { (_, part) -> (part as? String)?.heldToFailureLimit() ?: part }
    val heldMessage = message?.heldToFailureLimit()
    if (heldMessage == message && heldParts == parts) return this
    return FlutterError(code, heldMessage, heldParts ?: details)
}

/**
 * This text, or as much of it as fits in [limit] bytes of UTF-8 with a note that it was cut. The note counts toward
 * the limit, so a text already cut is left as it is, however many times a failure passes through here.
 */
fun String.heldToFailureLimit(limit: Int = MAX_FAILURE_TEXT_BYTES): String {
    if (length.toLong() * MAX_BYTES_PER_CHAR <= limit) return this
    if (utf8Prefix(limit.toLong()).end == length) return this
    val note = " [cut: a failure's text crosses as at most $limit bytes]"
    return substring(0, utf8Prefix((limit - note.length).toLong()).end) + note
}

/**
 * The bytes of this text in UTF-8, counted without making them: exactly as `toByteArray(Charsets.UTF_8)` makes them
 * for well-formed text, and never fewer for text with a surrogate that has no partner.
 */
fun String.utf8Length(): Long = utf8Prefix(Long.MAX_VALUE).bytes

/** Where a walk of a text's UTF-8 stopped: the index it reached, never inside a pair, and the bytes before it. */
private class Utf8Prefix(
    val end: Int,
    val bytes: Long,
)

/** The longest start of this text that is at most [budget] bytes of UTF-8. */
private fun String.utf8Prefix(budget: Long): Utf8Prefix {
    var bytes = 0L
    var at = 0
    while (at < length) {
        val char = this[at]
        val size =
            when {
                char.code < ONE_BYTE_END -> 1
                char.code < TWO_BYTES_END -> 2
                !char.isSurrogate() -> MAX_BYTES_PER_CHAR
                char.isHighSurrogate() && at + 1 < length && this[at + 1].isLowSurrogate() -> BYTES_OF_A_PAIR
                // Encoders differ over a surrogate with no partner: the JVM's writes the one byte `?`, and Android 10's
                // reads any next character with the bit 0x400 set as its second half, making four bytes of the two,
                // where that character alone counts two or more. Three covers both, so the count never falls below the
                // bytes that cross. An engine's text holds none.
                else -> MAX_BYTES_PER_CHAR
            }
        if (bytes + size > budget) break
        bytes += size
        at += if (size == BYTES_OF_A_PAIR) 2 else 1
    }
    return Utf8Prefix(at, bytes)
}

internal const val MAX_BYTES_PER_CHAR = 3
private const val BYTES_OF_A_PAIR = 4
private const val ONE_BYTE_END = 0x80
private const val TWO_BYTES_END = 0x800
