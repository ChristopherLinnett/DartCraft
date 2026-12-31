import CoreVideo
import Foundation

/// How one preview's buffers are filled. A preview has one feed for its whole life, which `PreviewHost.create` chooses
/// when it makes the preview, as Android's host does; the GPU feed's first present may move its drawing to frames.
///
/// This is the one seam between a preview and what draws it: the frame feed, where the engine renders each frame to
/// bytes that are copied into a buffer, and the GPU feed (`GpuFeed`), where the engine draws into the buffer itself.
/// Both fill buffers of the preview's own pool, and the preview sets a filled buffer on its texture: a feed only fills.
protocol PreviewFeed: Sendable {
    /// Which feed this is, as Dart is told.
    var kind: PreviewFeedMessage { get }

    /// Fills a buffer of `size` pixels with the frame the request `params` asks for, and answers it, with whether it
    /// holds that frame; or nil when every buffer of `buffers` is still held. `spare` is a buffer of `size` the caller
    /// has already taken from `buffers`, which is filled in place of another. The engine is asked only while the draw is
    /// `current`, read in the same step as the call that asks it, and `DrawNoLongerCurrent` is thrown otherwise.
    func fill(
        _ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers,
        current: @escaping DrawCurrent
    ) async throws -> FilledBuffer?

    /// Whether `failure`, which `fill` threw, says that the buffers cannot be drawn into: the preview is then `lost`
    /// until a frame is drawn again, as when its pool cannot make a buffer. Any other failure is the request's own.
    func loses(_ failure: any Error) -> Bool

    /// The engine's own preview the feed draws through, which the preview's end may have to let go of
    /// (`EngineGpuPreviews`); nil for a feed that leaves the engine holding nothing of the preview.
    var engineGpu: GpuPreview? { get }
}

extension PreviewBuffers {
    /// `spare`, or a buffer of `size` from the pool, nil when Flutter holds every one. A buffer the pool made for it is
    /// noted for `preview` the first time it is handed out, one of the rare things a preview notes: both feeds take
    /// their buffers here, so the note has one place.
    func buffer(_ size: PixelSize, spare: CVPixelBuffer?, preview: Int64, trace: PreviewTrace) throws -> CVPixelBuffer?
    {
        guard let buffer = try spare ?? take(size) else { return nil }
        if isNew(buffer) { trace(preview, "buffer \(made) of the pool made for \(size.width) x \(size.height)") }
        return buffer
    }
}

/// A buffer a feed filled, whether it holds the frame asked for, as a GPU feed's engine can answer that it drew none,
/// and the feed that drew it, which the status names once it is shown.
struct FilledBuffer {
    let buffer: CVPixelBuffer
    let shown: Bool
    let by: PreviewFeedMessage
}

/// Whether a draw is still its preview's to make: the preview has not ended, the app is on the screen, and nothing has
/// moved the generation the draw holds. Read where it is safe to call from any thread.
typealias DrawCurrent = @Sendable () -> Bool

/// A draw that was no longer current when its feed was about to ask the engine for it, so that nothing was asked, or
/// once the GPU had refused it.
struct DrawNoLongerCurrent: Error {}

/// The frame feed: the engine's own `frame`, in premultiplied BGRA, copied into the middle of a buffer of the pool.
/// The frame is rendered before a buffer is taken, so the pool is held for the copy alone.
struct FrameFeed: PreviewFeed {
    let preview: Int64
    let engine: any BridgeEngine
    let trace: PreviewTrace

    var kind: PreviewFeedMessage { .frame }

    func fill(
        _ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers,
        current: @escaping DrawCurrent
    ) async throws -> FilledBuffer? {
        guard current() else { throw DrawNoLongerCurrent() }
        let frame = try await engine.frame(params: params, format: .bgra8Premultiplied)
        guard frame.format == .bgra8Premultiplied, frame.holdsPixelRows else {
            let words =
                "the engine answered a preview frame that is not \(frame.width) x \(frame.height) pixels of "
                + "premultiplied BGRA: \(frame.data.count) bytes of \(frame.format)"
            throw PigeonError(code: "internal", message: words, details: ["detail": words])
        }
        guard let buffer = try buffers.buffer(size, spare: spare, preview: preview, trace: trace) else { return nil }
        try buffers.fill(buffer, size, with: frame)
        return FilledBuffer(buffer: buffer, shown: true, by: .frame)
    }

    func loses(_ failure: any Error) -> Bool { false }

    var engineGpu: GpuPreview? { nil }
}
