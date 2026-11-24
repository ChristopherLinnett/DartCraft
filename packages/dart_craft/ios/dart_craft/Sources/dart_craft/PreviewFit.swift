import Foundation

/// A size in physical pixels.
struct PixelSize: Sendable, Equatable {
    var width: Int
    var height: Int
}

/// The size a texture asked at `asked` has in use for content of `content` pixels: the asked size, or, when the
/// content fitted inside it would be drawn above its own pixels, that size scaled down, aspect kept, to where the
/// fitted content is at its own pixels. More pixels than that would carry no detail, only memory.
///
/// The side that limits the fit lands on the content's own exactly, since it is taken and not computed.
func sizeInUse(asked: PixelSize, content: PixelSize) -> PixelSize {
    // Compared as cross products, so that no rounding decides which side limits the fit.
    let widthLimits = Int64(asked.width) * Int64(content.height) <= Int64(asked.height) * Int64(content.width)
    if widthLimits && asked.width <= content.width { return asked }
    if !widthLimits && asked.height <= content.height { return asked }
    // To the nearest pixel, and never less than one.
    func scaled(_ length: Int, _ over: Int, _ under: Int) -> Int {
        Int(max(1, (Int64(length) * Int64(over) + Int64(under / 2)) / Int64(under)))
    }
    return widthLimits
        ? PixelSize(width: content.width, height: scaled(asked.height, content.width, asked.width))
        : PixelSize(width: scaled(asked.width, content.height, asked.height), height: content.height)
}

/// Where a frame `frame` pixels long starts along a side `side` pixels long, so that it sits in the middle.
func centred(side: Int, frame: Int) -> Int { (side - frame) / 2 }
