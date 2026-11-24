package io.github.christopherlinnett.dartcraft

/** A size in physical pixels. */
data class PixelSize(
    val width: Int,
    val height: Int,
)

/**
 * The size a texture asked at [asked] has in use for content of [content] pixels: the asked size, or, when the
 * content fitted inside it would be drawn above its own pixels, that size scaled down, aspect kept, to where the
 * fitted content is at its own pixels. More pixels than that would carry no detail, only memory.
 *
 * The side that limits the fit lands on the content's own exactly, since it is taken and not computed.
 */
internal fun sizeInUse(
    asked: PixelSize,
    content: PixelSize,
): PixelSize {
    // Compared as cross products, so that no rounding decides which side limits the fit.
    val widthLimits = asked.width.toLong() * content.height <= asked.height.toLong() * content.width
    return when {
        widthLimits && asked.width <= content.width -> asked
        !widthLimits && asked.height <= content.height -> asked
        widthLimits -> PixelSize(content.width, scaled(asked.height, content.width, asked.width))
        else -> PixelSize(scaled(asked.width, content.height, asked.height), content.height)
    }
}

/** [length] times [over] over [under], to the nearest pixel and never less than one. */
private fun scaled(
    length: Int,
    over: Int,
    under: Int,
): Int = ((length.toLong() * over + under / 2) / under).coerceAtLeast(1).toInt()

/** Where a frame [frame] pixels long starts along a side [side] pixels long, so that it sits in the middle. */
internal fun centred(
    side: Int,
    frame: Int,
): Int = (side - frame) / 2
