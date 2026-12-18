import CoreVideo
import Foundation

/// How one preview's buffers are filled. A preview has one feed for its whole life, which `PreviewHost.create` chooses
/// when it makes the preview, as Android's host does.
///
/// This is the one seam between a preview and what draws it: the frame feed, where the engine renders each frame to
/// bytes that are copied into a buffer, and the GPU feed (`GpuFeed`), where the engine draws into the buffer itself.
/// Both fill buffers of the preview's own pool, and the preview sets a filled buffer on its texture: a feed only fills.
protocol PreviewFeed: Sendable {
    /// Which feed this is, as Dart is told.
    var kind: PreviewFeedMessage { get }

    /// Fills a buffer of `size` pixels with the frame the request `params` asks for, and answers it, with whether it
    /// holds that frame; or nil when every buffer of `buffers` is still held. `spare` is a buffer of `size` the caller
    /// has already taken from `buffers`, which is filled in place of another.
    func fill(_ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers) async throws
        -> FilledBuffer?

    /// Whether `failure`, which `fill` threw, says that the buffers cannot be drawn into: the preview is then `lost`
    /// until a frame is drawn again, as when its pool cannot make a buffer. Any other failure is the request's own.
    func loses(_ failure: any Error) -> Bool

    /// Lets the engine let go of what it holds of this preview. Called once, on the main thread, as the preview ends.
    func end()
}

/// A buffer a feed filled, and whether it holds the frame asked for: a GPU feed's engine can answer that it drew none.
struct FilledBuffer {
    let buffer: CVPixelBuffer
    let shown: Bool
}

/// The frame feed: the engine's own `frame`, in premultiplied BGRA, copied into the middle of a buffer of the pool.
/// The frame is rendered before a buffer is taken, so the pool is held for the copy alone.
struct FrameFeed: PreviewFeed {
    let preview: Int64
    let engine: any BridgeEngine
    let trace: PreviewTrace

    var kind: PreviewFeedMessage { .frame }

    func fill(_ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers) async throws
        -> FilledBuffer?
    {
        let frame = try await engine.frame(params: params, format: .bgra8Premultiplied)
        guard frame.format == .bgra8Premultiplied, frame.holdsPixelRows else {
            let words =
                "the engine answered a preview frame that is not \(frame.width) x \(frame.height) pixels of "
                + "premultiplied BGRA: \(frame.data.count) bytes of \(frame.format)"
            throw PigeonError(code: "internal", message: words, details: ["detail": words])
        }
        guard let buffer = try spare ?? buffers.take(size) else { return nil }
        if try buffers.fill(buffer, size, with: frame) {
            trace(preview, "buffer \(buffers.made) of the pool made for \(size.width) x \(size.height)")
        }
        return FilledBuffer(buffer: buffer, shown: true)
    }

    func loses(_ failure: any Error) -> Bool { false }

    func end() {}
}
