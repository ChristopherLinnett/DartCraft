import CoreVideo
import CraftBridge
import Foundation

/// An engine's own preview into a pixel buffer on the GPU: the two calls of the parent's door a plugin handed over
/// (`ParentEngineDoor`), the buffer preview in JSON text and its end.
struct GpuPreview: Sendable {
    /// Attaches the buffer as the engine's preview target and draws the frame of the request into it, in one turn of
    /// the engine's, answering once the GPU has written it.
    let present: ParentEngineDoor.BufferPreviewCall
    /// Lets go of the buffer the engine previews into.
    let end: ParentEngineDoor.EndPreviewCall

    /// The request of the present that chooses a preview's feed: the parent's empty request, which draws its active
    /// composition at its current time, as its own `present` does when it is given none (Kotlin's
    /// `Engine.present(params = "{}")`).
    static let firstRequest = "{}"

    /// The engine's present of the request `params` into `buffer`, on the main actor, where the parent's call is.
    func presented(_ params: String, into buffer: CVPixelBuffer) async throws -> Presented {
        try await Self.presented(present, params, BufferOnLoan(buffer: buffer))
    }

    @MainActor
    private static func presented(_ present: ParentEngineDoor.BufferPreviewCall, _ params: String, _ loan: BufferOnLoan)
        async throws -> Presented
    {
        try await present(params, loan.buffer)
    }

    /// Whether the engine draws into a buffer of `size` on the GPU: the present that chooses a preview's feed, made
    /// once as the preview is made, into a buffer of a pool of its own that is put into no texture, as Android's
    /// host offers the engine a preview's surface before the preview is answered.
    ///
    /// The engine refuses a buffer, or a GPU it has not, before it draws anything: `CraftError.Gpu` when it has no
    /// device (it renders on the CPU, or gave its GPU up in the background) and `CraftError.InvalidParams` for a buffer
    /// it cannot draw into. Either is no, which `trace` notes for `preview`. Any other answer is yes: the engine took
    /// the buffer, and what it refused, if anything, was the frame, as a request for a composition the project does
    /// not hold is.
    func takes(_ size: PixelSize, pools: @escaping PoolMaker, preview: Int64, trace: PreviewTrace) async throws -> Bool
    {
        guard let buffer = try PreviewBuffers(pools: pools).take(size) else { return false }
        do {
            _ = try await presented(Self.firstRequest, into: buffer)
            return true
        } catch let refusal as CraftError {
            switch refusal {
            case .Gpu, .InvalidParams:
                trace(preview, "the engine refused to preview into a buffer, so this preview draws frames: \(refusal)")
                return false
            default:
                return true
            }
        }
    }
}

/// A buffer of a preview's pool on its way to the main actor for the parent's present, and back. The engine writes it
/// only within the present, and the texture is given it only once the present has answered, so no two threads touch
/// it at once.
private struct BufferOnLoan: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

/// An engine that may preview into a pixel buffer on the GPU: the parent's engine, through its door.
protocol GpuPreviewing {
    /// The engine's own preview into a buffer, or nil when its plugin handed the door none.
    var gpuPreview: GpuPreview? { get }
}

/// The GPU feed: the engine draws each frame into a buffer of the pool itself, on the GPU, through its own buffer
/// preview, which attaches the buffer and presents the request into it in one turn of the engine's and answers once
/// the GPU has written it. The request is the one the frame feed renders, the engine's `previewRequest` text, which
/// reaches the engine unread.
///
/// The parent's present is a call of the main actor's, which hands the drawing to the engine's own thread.
///
/// What the engine holds of a preview is the parent's to manage: it lets the buffer go when it gives its GPU up in the
/// background (its `BackgroundController`), and the next present attaches a fresh one, so this feed adds no lifecycle
/// of its own. A refusal of the GPU's (`CraftError.Gpu`) loses the preview, with that refusal, until a frame is drawn
/// again.
struct GpuFeed: PreviewFeed {
    let gpu: GpuPreview
    let preview: Int64
    let trace: PreviewTrace

    var kind: PreviewFeedMessage { .gpu }

    func fill(_ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers) async throws
        -> FilledBuffer?
    {
        guard let buffer = try spare ?? buffers.take(size) else { return nil }
        return FilledBuffer(buffer: buffer, shown: try await gpu.presented(params, into: buffer) == .shown)
    }

    func loses(_ failure: any Error) -> Bool {
        guard case .Gpu? = failure as? CraftError else { return false }
        return true
    }

    /// Lets the engine's preview go, so the engine holds no buffer of a preview that has ended. The engine has one
    /// preview for all its previews and attaches a preview's buffer again on its every present, so another preview of
    /// the engine draws on from its next present; the parent orders the end apart from the turn its presents take,
    /// so a present of another preview that has attached its buffer and not yet drawn can be refused for want of it.
    /// A failure is noted and changes nothing, since the preview has ended either way.
    func end() {
        let (end, preview, trace) = (gpu.end, preview, trace)
        Task { @MainActor in
            do {
                try await end()
            } catch {
                trace(preview, "letting the engine's preview go as the preview ended failed: \(error)")
            }
        }
    }
}
