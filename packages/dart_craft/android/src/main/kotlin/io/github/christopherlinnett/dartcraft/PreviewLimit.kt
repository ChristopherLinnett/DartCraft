package io.github.christopherlinnett.dartcraft

/**
 * The largest side a preview's texture has, the same number as Swift's `maxPreviewSide` and Dart's `maxPreviewSide` (a
 * test holds the three to one number). The reason for the number is written out once, on Dart's `maxPreviewSide` in
 * `lib/src/preview.dart`; it is not repeated here.
 */
const val MAX_PREVIEW_SIDE = 30000

/**
 * The most pixels a preview's texture has in all, the same number as Swift's `maxPreviewPixels` and Dart's
 * `maxPreviewPixels` (a test holds the three to one number). The reason is written out once, on Dart's
 * `maxPreviewPixels`.
 */
const val MAX_PREVIEW_PIXELS = 512 * 1024 * 1024

/**
 * A size as it crossed, as whole pixels no smaller than one a side, or the refusal of one the preview's limit does not
 * take: a typed `invalidParams` naming the size and the limit. It is made before a surface is made or sized, since a
 * system grants a size it could not hold once it is written, and the preview writes the whole of a texture it clears.
 */
internal fun PreviewSizeMessage.pixels(): PixelSize {
    val wide = width.coerceAtLeast(1)
    val high = height.coerceAtLeast(1)
    // The sides are held first, so that their product, taken in 64 bits, can never wrap.
    if (wide > MAX_PREVIEW_SIDE || high > MAX_PREVIEW_SIDE || wide * high > MAX_PREVIEW_PIXELS) {
        val words =
            "a preview of $wide x $high pixels is refused: no side may be over $MAX_PREVIEW_SIDE pixels " +
                "and no preview over $MAX_PREVIEW_PIXELS pixels in all"
        throw FlutterError("invalidParams", words, mapOf("detail" to words))
    }
    return PixelSize(wide.toInt(), high.toInt())
}
