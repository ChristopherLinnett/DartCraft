package io.github.christopherlinnett.dartcraft

import com.sun.jna.Native
import com.sun.jna.Pointer
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import java.util.concurrent.atomic.AtomicLong

/**
 * The native memory a frame, or a large reply, is copied into for Dart: the one place it is allocated, written and given back on the
 * native side. A test counts with one of its own.
 */
interface FrameMemory {
    /** A block of [size] bytes from the C library's `malloc`, or 0 when there is no memory for it. */
    fun allocate(size: Long): Long

    /** Writes [bytes] to the block at [address], [offset] bytes into it. */
    fun copy(
        bytes: ByteArray,
        address: Long,
        offset: Long = 0,
    )

    /** Gives the block at [address] back to the C library. */
    fun free(address: Long)
}

/**
 * The C library's own memory, reached through JNA, which every app has through the parent's core: Dart frees a
 * block with the C library's `free`, so it must come from the C library's `malloc` and from nothing else.
 */
object CLibraryMemory : FrameMemory {
    private val freed = AtomicLong()

    /**
     * How many blocks the native side has given back since the process started. A program on a device, where the real
     * `free` leaves no block to look at, tells by it that each block Dart did not take went back, and went back once.
     */
    val frees: Long get() = freed.get()

    override fun allocate(size: Long): Long = Native.malloc(size)

    override fun copy(
        bytes: ByteArray,
        address: Long,
        offset: Long,
    ) {
        Pointer(address).write(offset, bytes, 0, bytes.size)
    }

    override fun free(address: Long) {
        freed.incrementAndGet()
        Native.free(address)
    }
}

private const val BYTES_PER_PIXEL = 4

/**
 * Whether the bytes are exactly `height` rows of `width` pixels of four bytes, which is what a premultiplied BGRA frame
 * is. Divided, never multiplied, so that no size the engine names can overflow the check.
 */
internal val FrameBytes.holdsPixelRows: Boolean
    get() {
        val wide = width.toLong()
        val high = height.toLong()
        if (wide <= 0 || high <= 0 || data.isEmpty() || data.size % BYTES_PER_PIXEL != 0) return false
        val pixels = (data.size / BYTES_PER_PIXEL).toLong()
        return pixels % wide == 0L && pixels / wide == high
    }

/** What a format is called in a refusal. No `else`: a format the parent adds does not compile until it has a word. */
private val PixelFormat.words: String
    get() =
        when (this) {
            PixelFormat.PNG -> "PNG"
            PixelFormat.RGBA8_STRAIGHT -> "straight RGBA"
            PixelFormat.BGRA8_PREMULTIPLIED -> "premultiplied BGRA"
        }

/**
 * This frame, asked for as [asked], copied once into a block of [memory], as what tells Dart where it is.
 *
 * The block's address is put in [block] the moment it exists, so that whoever makes this call can give the block
 * back if the call ends any other way than by answering: the block is the call's until its answer is sent.
 *
 * Throws the bridge's own `bad-frame` for a frame that is not what was asked for, or whose bytes are not its size,
 * before anything is allocated, and `no-memory` when the C library has none.
 */
internal fun FrameBytes.copiedTo(
    memory: FrameMemory,
    asked: PixelFormat,
    block: AtomicLong,
): FrameMessage {
    val wide = width.toLong()
    val high = height.toLong()
    val sized =
        if (asked == PixelFormat.BGRA8_PREMULTIPLIED) holdsPixelRows else wide > 0 && high > 0 && data.isNotEmpty()
    if (format != asked || !sized) {
        throw FlutterError(
            "bad-frame",
            "the engine answered a $wide by $high frame of ${format.words} in ${data.size} bytes where ${asked.words} was asked for",
            null,
        )
    }
    val size = data.size.toLong()
    val address = memory.allocate(size)
    if (address == 0L) throw FlutterError("no-memory", "there is no memory for a frame of $size bytes", null)
    block.set(address)
    memory.copy(data, address)
    return FrameMessage(address = address, byteLength = size, width = wide, height = high)
}
