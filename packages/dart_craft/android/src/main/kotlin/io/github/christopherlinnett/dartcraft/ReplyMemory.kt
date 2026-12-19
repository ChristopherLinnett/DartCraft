package io.github.christopherlinnett.dartcraft

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicLong

/** How many characters of a reply are encoded at a time: the only part of a large reply the Java heap holds as bytes. */
private const val CHARS_PER_PIECE = 32 * 1024

/**
 * How many bytes of an engine's reply are read at a time on their way into a block: the only part of such a reply the
 * Java heap holds, in one buffer that every piece of the reply passes through.
 */
private const val BYTES_PER_PIECE = 32 * 1024

/**
 * A block of [size] bytes from [memory] for a reply, whose address is put in [block] the moment it exists, so that
 * whoever makes the call can give the block back if the call ends any other way than by answering: the block is the
 * call's until its answer is sent. Throws `no-memory` when the C library has none.
 */
private fun replyBlock(
    memory: FrameMemory,
    size: Long,
    block: AtomicLong,
): Long {
    val address = memory.allocate(size)
    if (address == 0L) throw FlutterError("no-memory", "there is no memory for a reply of $size bytes", null)
    block.set(address)
    return address
}

/**
 * This reply, of [size] bytes, read into a block of [memory] a piece at a time, as what tells Dart where it is. The
 * block is [replyBlock]'s, and the call's until its answer is sent.
 */
internal fun EngineReply.copiedTo(
    memory: FrameMemory,
    size: Long,
    block: AtomicLong,
): ReplyMessage {
    val address = replyBlock(memory, size, block)
    val piece = ByteArray(minOf(size, BYTES_PER_PIECE.toLong()).toInt())
    var at = 0L
    while (at < size) {
        val length = minOf(size - at, piece.size.toLong()).toInt()
        read(at, piece, length)
        memory.copy(if (length == piece.size) piece else piece.copyOf(length), address, at)
        at += length
    }
    return ReplyMessage(bytes = null, address = address, byteLength = size)
}

/** This reply, of [size] bytes, read whole, as the bytes it crosses as. */
internal fun EngineReply.bytes(size: Long): ByteArray = ByteArray(size.toInt()).also { read(0, it, it.size) }

/**
 * This text, an engine's reply of [size] bytes of UTF-8, encoded into native memory from [memory] a piece at a time,
 * as what tells Dart where it is. The block is [replyBlock]'s, and the call's until its answer is sent.
 *
 * [size] is what [utf8Length] counted, which is never fewer bytes than the encoder makes; the reply is as long as
 * the bytes the encoder made. Throws an internal failure, before anything is written past the block, for a text whose
 * bytes are more than were counted.
 */
internal fun String.encodedTo(
    memory: FrameMemory,
    size: Long,
    block: AtomicLong,
): ReplyMessage {
    val address = replyBlock(memory, size, block)
    var written = 0L
    var at = 0
    while (at < length) {
        var end = minOf(length, at + CHARS_PER_PIECE)
        // A piece never ends inside a pair, so each is encoded as it would be in the whole.
        if (end < length && this[end - 1].isHighSurrogate()) end--
        val piece = substring(at, end).toByteArray(Charsets.UTF_8)
        if (written + piece.size > size) {
            throw FlutterError("internal", "the reply is longer in UTF-8 than the $size bytes counted for it", null)
        }
        memory.copy(piece, address, written)
        written += piece.size
        at = end
    }
    return ReplyMessage(bytes = null, address = address, byteLength = written)
}

/** A reply of [bytes], which cross as they are. */
internal fun heldReply(bytes: ByteArray) = ReplyMessage(bytes = bytes, address = 0, byteLength = bytes.size.toLong())

/**
 * This report as it crosses: as it is while its texts are at most [NATIVE_REPLY_BYTES] of UTF-8, and otherwise with
 * its lists empty and the whole of it as one JSON reply that [reply] makes, since a list crosses by the channel.
 */
internal fun RecoveryMessage.crossing(reply: (String) -> ReplyMessage): RecoveryMessage =
    if (textBytes() <= NATIVE_REPLY_BYTES) {
        this
    } else {
        RecoveryMessage(emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), reply(asJson()))
    }

private fun RecoveryMessage.asJson(): String {
    fun notes(notes: List<RecoveryNoteMessage>) =
        JSONArray(notes.map { JSONObject().put("path", it.path).put("reason", it.reason) })
    return JSONObject()
        .put("removed", JSONArray(removed))
        .put("untouched", JSONArray(untouched))
        .put("refused", notes(refused))
        .put("failed", notes(failed))
        .put("journal", JSONArray(journal))
        .toString()
}
