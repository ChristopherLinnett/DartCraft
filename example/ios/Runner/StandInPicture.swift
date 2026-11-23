import Foundation

/// What the stand-in engine draws for a preview, as premultiplied BGRA rows: a picture known pixel by pixel, with
/// translucent regions, at any size and time. `example/lib/stand_in.dart` and the Android stand-in hold the same
/// picture, and a test compares what a texture shows with it.
///
/// Across the frame, by where a pixel's centre falls, as parts of the width and the height:
/// - the top twentieth is opaque and says the time: red and green are the low and the high byte of the frame's time
///   in milliseconds, and blue is 85;
/// - between a tenth and nine tenths of each side lie four blocks: red at an alpha of 128 top left, opaque blue top
///   right, yellow at an alpha of 64 bottom left and green at an alpha of 191 bottom right;
/// - everything else is transparent.
///
/// Over a background, which is what a frame asked without `transparent` holds, each pixel is the picture's plus the
/// background's by what the picture's alpha leaves, and opaque.
enum StandInPicture {
    /// The pixel size of what the stand-in draws when a source names none.
    static let width = 1080
    static let height = 1920

    // The blocks, as premultiplied blue, green, red and alpha.
    private static let halfRed: [UInt8] = [0, 0, 128, 128]
    private static let blue: [UInt8] = [255, 0, 0, 255]
    private static let quarterYellow: [UInt8] = [0, 64, 64, 64]
    private static let mostGreen: [UInt8] = [0, 191, 0, 191]
    private static let nothing: [UInt8] = [0, 0, 0, 0]

    /// The picture of `width` by `height` pixels with no time in its top rows yet, which `stamp` writes: over
    /// `background` (`#rrggbb`) when there is one, and with its own alpha when there is none.
    static func picture(_ width: Int, _ height: Int, background: String?) -> [UInt8] {
        let behind = background.flatMap { UInt32($0.dropFirst(), radix: 16) }.map { rgb -> [Int] in
            [Int(rgb & 0xff), Int((rgb >> 8) & 0xff), Int((rgb >> 16) & 0xff)]
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBufferPointer { pixels in
            var at = 0
            for y in 0..<height {
                let down = (Double(y) + 0.5) / Double(height)
                for x in 0..<width {
                    let pixel = block((Double(x) + 0.5) / Double(width), down)
                    let alpha = Int(pixel[3])
                    for channel in 0..<3 {
                        let over = behind.map { ($0[channel] * (255 - alpha) + 127) / 255 } ?? 0
                        pixels[at + channel] = UInt8(Int(pixel[channel]) + over)
                    }
                    pixels[at + 3] = behind == nil ? pixel[3] : 255
                    at += 4
                }
            }
        }
        return bytes
    }

    /// Writes the time `seconds` into the top rows of `bytes`, a picture of `width` by `height` pixels.
    static func stamp(_ bytes: inout [UInt8], _ width: Int, _ height: Int, seconds: Double) {
        let millis = Int((seconds * 1000).rounded())
        let time: [UInt8] = [85, UInt8((millis >> 8) & 0xff), UInt8(millis & 0xff), 255]
        bytes.withUnsafeMutableBufferPointer { pixels in
            var at = 0
            for y in 0..<height {
                if (Double(y) + 0.5) / Double(height) >= 0.05 { return }
                for _ in 0..<width {
                    for channel in 0..<4 { pixels[at + channel] = time[channel] }
                    at += 4
                }
            }
        }
    }

    private static func block(_ across: Double, _ down: Double) -> [UInt8] {
        if across < 0.1 || across >= 0.9 || down < 0.1 || down >= 0.9 { return nothing }
        if down < 0.5 { return across < 0.5 ? halfRed : blue }
        return across < 0.5 ? quarterYellow : mostGreen
    }
}
