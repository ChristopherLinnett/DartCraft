import Foundation

/// The largest side a preview's texture has, the same number as Kotlin's `MAX_PREVIEW_SIDE` and Dart's `maxPreviewSide`
/// (a test holds the three to one number). The reason for the number is written out once, on Dart's `maxPreviewSide`
/// in `lib/src/preview.dart`; it is not repeated here.
let maxPreviewSide = 30000

/// The most pixels a preview's texture has in all, the same number as Kotlin's `MAX_PREVIEW_PIXELS` and Dart's
/// `maxPreviewPixels` (a test holds the three to one number). The reason is written out once, on Dart's
/// `maxPreviewPixels`.
let maxPreviewPixels = 512 * 1024 * 1024

extension PixelSize {
    /// A size as it crossed, as whole pixels no smaller than one a side, or the refusal of one the preview's limit
    /// does not take: a typed `invalidParams` naming the size and the limit. It is made before a texture is
    /// registered or a pool is asked for a buffer, since a pool grants a size the system could not hold once it is
    /// written, and the preview writes the whole of a texture it clears.
    init(_ message: PreviewSizeMessage) throws {
        let width = max(message.width, 1)
        let height = max(message.height, 1)
        // The sides are held first, so that their product, taken in 64 bits, can never wrap.
        guard width <= Int64(maxPreviewSide), height <= Int64(maxPreviewSide),
            width * height <= Int64(maxPreviewPixels)
        else {
            let words =
                "a preview of \(width) x \(height) pixels is refused: no side may be over \(maxPreviewSide) pixels "
                + "and no preview over \(maxPreviewPixels) pixels in all"
            throw PigeonError(code: "invalidParams", message: words, details: ["detail": words])
        }
        self.init(width: Int(width), height: Int(height))
    }
}
