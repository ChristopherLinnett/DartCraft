package io.github.christopherlinnett.dartcraft

/**
 * An engine's reply to a request, as the bridge reads it: [size] bytes of UTF-8, which [read] copies out a part at a
 * time. The parent's engine answers one in native memory (its `Engine.requestToNative`, which [asBridgeEngine]'s
 * adapter asks), so the Java heap never holds a reply whole: the bridge reads a reply above [NATIVE_REPLY_BYTES] into
 * native memory a piece at a time, and only a smaller one becomes bytes in the heap, the ones the channel carries.
 *
 * The bridge closes a reply once it has read what it needs, once, whatever the call ends with: a reply refused for its
 * size is closed with none of it read. An engine gives back what its reply holds when it is closed.
 */
interface EngineReply : AutoCloseable {
    /** How many bytes of UTF-8 the reply is. */
    val size: Long

    /** Copies the [length] bytes of the reply that begin [offset] bytes into it to the start of [into]. */
    fun read(
        offset: Long,
        into: ByteArray,
        length: Int,
    )
}
