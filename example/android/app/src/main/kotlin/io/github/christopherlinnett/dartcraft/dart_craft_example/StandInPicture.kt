package io.github.christopherlinnett.dartcraft.dart_craft_example

/**
 * What the stand-in engine draws for a preview, as premultiplied BGRA rows: a picture known pixel by pixel, with
 * translucent regions, at any size and time. `example/lib/stand_in.dart` and the iOS stand-in hold the same
 * picture, and a test compares what a texture shows with it.
 *
 * Across the frame, by where a pixel's centre falls, as parts of the width and the height:
 * - the top twentieth is opaque and says the time: red and green are the low and the high byte of the frame's
 *   time in milliseconds, and blue is 85;
 * - between a tenth and nine tenths of each side lie four blocks: red at an alpha of 128 top left, opaque blue
 *   top right, yellow at an alpha of 64 bottom left and green at an alpha of 191 bottom right;
 * - everything else is transparent.
 *
 * Over a background, which is what a frame asked without `transparent` holds, each pixel is the picture's plus the
 * background's by what the picture's alpha leaves, and opaque.
 */
object StandInPicture {
    /** The pixel size of what the stand-in draws when a source names none. */
    const val WIDTH = 1080

    /** See [WIDTH]. */
    const val HEIGHT = 1920

    private const val BYTES_PER_PIXEL = 4
    private const val OPAQUE = 255
    private const val BYTE = 0xff
    private const val BYTE_BITS = 8
    private const val TIME_BLUE = 85
    private const val MILLIS_IN_A_SECOND = 1000.0
    private const val HALF = 0.5

    // The blocks, as premultiplied blue, green, red and alpha.
    private val HALF_RED = intArrayOf(0, 0, 128, 128)
    private val BLUE = intArrayOf(255, 0, 0, 255)
    private val QUARTER_YELLOW = intArrayOf(0, 64, 64, 64)
    private val MOST_GREEN = intArrayOf(0, 191, 0, 191)
    private val NOTHING = intArrayOf(0, 0, 0, 0)

    /**
     * The frame of [width] by [height] pixels at [seconds], over [background] (`#rrggbb`) when there is one and
     * with its own alpha when there is none.
     */
    fun frame(
        width: Int,
        height: Int,
        seconds: Double,
        background: String?,
    ): ByteArray = picture(width, height, background).also { stamp(it, width, height, seconds) }

    /** The picture of [width] by [height] pixels with no time in its top rows yet, which [stamp] writes. */
    fun picture(
        width: Int,
        height: Int,
        background: String?,
    ): ByteArray {
        val behind = background?.let { colour ->
            val rgb = colour.removePrefix("#").toInt(radix = 16)
            intArrayOf(rgb and BYTE, (rgb shr BYTE_BITS) and BYTE, (rgb shr (2 * BYTE_BITS)) and BYTE)
        }
        val bytes = ByteArray(width * height * BYTES_PER_PIXEL)
        var at = 0
        for (y in 0 until height) {
            val down = (y + HALF) / height
            for (x in 0 until width) {
                val pixel = block((x + HALF) / width, down)
                val alpha = pixel[BYTES_PER_PIXEL - 1]
                for (channel in 0 until BYTES_PER_PIXEL - 1) {
                    val over = behind?.let { (it[channel] * (OPAQUE - alpha) + OPAQUE / 2) / OPAQUE } ?: 0
                    bytes[at++] = (pixel[channel] + over).toByte()
                }
                bytes[at++] = (if (behind == null) alpha else OPAQUE).toByte()
            }
        }
        return bytes
    }

    /** Writes the time [seconds] into the top rows of [bytes], a picture of [width] by [height] pixels. */
    fun stamp(
        bytes: ByteArray,
        width: Int,
        height: Int,
        seconds: Double,
    ) {
        val millis = Math.round(seconds * MILLIS_IN_A_SECOND).toInt()
        var at = 0
        for (y in 0 until height) {
            if ((y + HALF) / height >= TIME_ROWS) return
            for (x in 0 until width) {
                bytes[at++] = TIME_BLUE.toByte()
                bytes[at++] = ((millis shr BYTE_BITS) and BYTE).toByte()
                bytes[at++] = (millis and BYTE).toByte()
                bytes[at++] = OPAQUE.toByte()
            }
        }
    }

    private const val TIME_ROWS = 0.05
    private const val NEAR = 0.1
    private const val MIDDLE = 0.5
    private const val FAR = 0.9

    private fun block(
        across: Double,
        down: Double,
    ): IntArray =
        when {
            across < NEAR || across >= FAR || down < NEAR || down >= FAR -> NOTHING
            down < MIDDLE -> if (across < MIDDLE) HALF_RED else BLUE
            else -> if (across < MIDDLE) QUARTER_YELLOW else MOST_GREEN
        }
}
