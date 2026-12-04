import Foundation
import os

/// What a frame is refused with whose Dart has ended when its answer is about to be sent.
let frameEndedWords = "the Dart isolate this frame was rendered for has ended"

/// The native memory a frame is copied into for Dart: the one place it is allocated, written and given back on the
/// native side. A test counts with one of its own.
public protocol FrameMemory: Sendable {
    /// A block of `size` bytes from the C library's `malloc`, or nil when there is no memory for it.
    func allocate(_ size: Int) -> UnsafeMutableRawPointer?

    /// Writes `bytes` to `block`.
    func copy(_ bytes: Data, to block: UnsafeMutableRawPointer) throws

    /// Gives `block` back to the C library.
    func free(_ block: UnsafeMutableRawPointer)
}

/// The C library's own memory: Dart frees a block with the C library's `free`, so it must come from the C library's
/// `malloc` and from nothing else.
public struct CLibraryMemory: FrameMemory {
    private static let freed = OSAllocatedUnfairLock(initialState: 0)

    /// How many blocks the native side has given back since the process started. A program on a device, where the real
    /// `free` leaves no block to look at, tells by it that each block Dart did not take went back, and went back once.
    public static var frees: Int { freed.withLock { $0 } }

    /// The C library's memory.
    public init() {}

    /// A block of `size` bytes from `malloc`, or nil when the C library has none to give.
    public func allocate(_ size: Int) -> UnsafeMutableRawPointer? { malloc(size) }

    /// Writes `bytes` to `block`.
    public func copy(_ bytes: Data, to block: UnsafeMutableRawPointer) {
        bytes.copyBytes(to: block.assumingMemoryBound(to: UInt8.self), count: bytes.count)
    }

    /// Gives `block` back to the C library.
    public func free(_ block: UnsafeMutableRawPointer) {
        Self.freed.withLock { $0 += 1 }
        Darwin.free(block)
    }
}

/// The host's copy of a frame into native memory, timed by the host that makes it, for a program that measures.
///
/// Only the copy is timed: where the block came from, and what was answered with it, are outside the span. The two
/// numbers live here, where they lived before any frame was copied, so a frame costs two reads of the monotonic
/// clock and two stores into what the process already held: nothing is allocated, nothing is logged and nothing is
/// sent, whether anyone is reading or not. A program that measures asks for them when it wants them, which is the
/// only way either ever crosses to Dart, and a frame nobody measures crosses the one message it always did.
///
/// `copies` is what makes `lastNanos` one frame's own: a program that has one frame in flight reads the count, waits
/// for its frame and reads again, and the time beside the second count is of the copy of the frame it waited for,
/// and of no other, when the count has moved by one.
public struct FrameCopyClock {
    private struct Held: Sendable {
        var copies = 0
        var lastNanos = 0
    }

    private static let held = OSAllocatedUnfairLock(initialState: Held())

    /// How many of the host's copies of a frame have been timed since the process started.
    public static var copies: Int { held.withLock { $0.copies } }

    /// The nanoseconds the host's last copy of a frame took, or 0 when it has timed none.
    public static var lastNanos: Int { held.withLock { $0.lastNanos } }

    /// Says that one copy of a frame took `nanos`. Only the host's own copy of a frame is ever timed.
    static func copied(_ nanos: Int) {
        held.withLock {
            $0.lastNanos = nanos
            $0.copies += 1
        }
    }
}

extension EngineFrameFormat {
    /// What the format is called in a refusal. No `default`: a format added to the core's own does not compile until
    /// it has a word.
    fileprivate var words: String {
        switch self {
        case .png: return "PNG"
        case .rgba8Straight: return "straight RGBA"
        case .bgra8Premultiplied: return "premultiplied BGRA"
        }
    }
}

extension EngineFrame {
    private static let bytesPerPixel = 4

    /// Whether the bytes are exactly `height` rows of `width` pixels of four bytes, which is what a frame of either pixel
    /// layout is. Divided, never multiplied, so that no size the engine names can overflow the check.
    var holdsPixelRows: Bool {
        guard width > 0, height > 0, !data.isEmpty, data.count % Self.bytesPerPixel == 0 else { return false }
        let pixels = data.count / Self.bytesPerPixel
        return pixels % width == 0 && pixels / width == height
    }

    /// This frame, asked for as `asked`, copied once into a block of `memory`, as what tells Dart where it is.
    ///
    /// The block is the call's until its answer is sent. So whatever ends this without an answer gives the block back
    /// here, once: a copy that fails, a cancel that lands after it, and a Flutter engine that went while the frame
    /// was rendered, which `attached` then denies, and which leaves no Dart to take the block over.
    ///
    /// The copy is the one step that is timed, and its time is left with `FrameCopyClock`.
    ///
    /// Throws the bridge's own `bad-frame` for a frame that is not what was asked for, or whose bytes are not its
    /// size, before anything is allocated, `no-memory` when the C library has none, and `not-started` for a Flutter
    /// engine that has detached.
    func copied(to memory: any FrameMemory, asked: EngineFrameFormat, attached: () -> Bool) throws -> FrameMessage {
        let sized = asked == .png ? width > 0 && height > 0 && !data.isEmpty : holdsPixelRows
        guard format == asked, sized else {
            throw PigeonError(
                code: "bad-frame",
                message:
                    "the engine answered a \(width) by \(height) frame of \(format.words) in \(data.count) bytes where \(asked.words) was asked for",
                details: nil)
        }
        guard let block = memory.allocate(data.count) else {
            throw PigeonError(
                code: "no-memory", message: "there is no memory for a frame of \(data.count) bytes", details: nil)
        }
        do {
            let startedAt = DispatchTime.now().uptimeNanoseconds
            try memory.copy(data, to: block)
            FrameCopyClock.copied(Int(DispatchTime.now().uptimeNanoseconds - startedAt))
            try Task.checkCancellation()
            guard attached() else {
                throw PigeonError(
                    code: "not-started", message: "the Flutter engine this frame was rendered for has detached",
                    details: nil)
            }
        } catch {
            memory.free(block)
            throw error
        }
        return FrameMessage(
            address: Int64(Int(bitPattern: block)), byteLength: Int64(data.count), width: Int64(width),
            height: Int64(height))
    }
}
