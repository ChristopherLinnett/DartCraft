import CoreVideo
import CraftBridge
import Foundation
import os

/// An engine's own preview into a pixel buffer on the GPU: the two calls of the parent's door a plugin handed over
/// (`ParentEngineDoor`), the buffer preview in JSON text and its end.
struct GpuPreview: Sendable {
    /// Attaches the buffer as the engine's preview target and draws the frame of the request into it, in one turn of
    /// the engine's, answering once the GPU has written it.
    let present: ParentEngineDoor.BufferPreviewCall
    /// Lets go of the buffer the engine previews into.
    let end: ParentEngineDoor.EndPreviewCall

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
/// of its own; the preview's end lets the engine's preview go as `EngineGpuPreviews` says. A refusal of the GPU's
/// (`CraftError.Gpu`) loses the preview, with that refusal, until a frame is shown again.
///
/// **The first present decides the feed, once.** A preview is made on this feed with no GPU work, and its first frame
/// is the first present, made once every end of its engine's preview asked before it has settled. The engine's answer,
/// shown or not, or its refusal of the frame itself (`CraftError.NotFound`, a composition the project does not hold),
/// keeps the GPU feed. Any other failure moves the preview to the frame feed for good, and that same frame is drawn
/// there: a refusal of the GPU or of the buffer (`CraftError.Gpu`, `CraftError.InvalidParams`), the engine's
/// `CraftError.Internal`, a pool or a buffer that cannot be made, or anything else; `trace` notes the move.
///
/// One draw at a time uses it, as the pool says, so nothing guards what the first present decided.
final class GpuFeed: PreviewFeed, @unchecked Sendable {
    let gpu: GpuPreview
    let preview: Int64
    let trace: PreviewTrace
    /// The feed a refused first present moves the preview to.
    private let frames: FrameFeed
    /// Waits for every end of the engine's preview asked before it to settle.
    private let endsSettled: @Sendable () async -> Void
    /// What the first present decided: nil until it has.
    private var onGpu: Bool?

    init(
        gpu: GpuPreview, frames: FrameFeed, preview: Int64, trace: @escaping PreviewTrace,
        endsSettled: @escaping @Sendable () async -> Void
    ) {
        self.gpu = gpu
        self.frames = frames
        self.preview = preview
        self.trace = trace
        self.endsSettled = endsSettled
    }

    var kind: PreviewFeedMessage { .gpu }

    func fill(_ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers) async throws
        -> FilledBuffer?
    {
        switch onGpu {
        case true?: return try await presented(params, size: size, spare: spare, from: buffers)
        case false?: return try await frames.fill(params, size: size, spare: spare, from: buffers)
        case nil: break
        }
        await endsSettled()
        do {
            guard let filled = try await presented(params, size: size, spare: spare, from: buffers) else { return nil }
            onGpu = true
            return filled
        } catch let refusal as CraftError where Self.refusesTheFrame(refusal) {
            onGpu = true
            throw refusal
        } catch {
            onGpu = false
            trace(preview, "the GPU preview could not be set up, so this preview draws frames from now on: \(error)")
            return try await frames.fill(params, size: size, spare: spare, from: buffers)
        }
    }

    /// Whether `refusal` is the engine's refusal of the frame itself, which says the engine took the buffer.
    private static func refusesTheFrame(_ refusal: CraftError) -> Bool {
        if case .NotFound = refusal { true } else { false }
    }

    private func presented(_ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers)
        async throws -> FilledBuffer?
    {
        guard let buffer = try buffers.buffer(size, spare: spare, preview: preview, trace: trace) else { return nil }
        return FilledBuffer(buffer: buffer, shown: try await gpu.presented(params, into: buffer) == .shown)
    }

    func loses(_ failure: any Error) -> Bool {
        guard onGpu != false, case .Gpu? = failure as? CraftError else { return false }
        return true
    }

    var engineGpu: GpuPreview? { gpu }
}

/// The GPU previews of each engine of a host, which share the engine's one preview target: the parent attaches a
/// preview's buffer on each present of it and holds the last one it drew into until another is attached or its
/// preview is let go (`endPreview`), which lets go of the target whichever preview attached it. So the engine's
/// preview is let go only as the last GPU preview of the engine ends, and never under a present of another: a survivor
/// draws on, its play included. Until the parent gives each preview a target of its own, it may hold the last buffer
/// of a preview that has ended until a surviving preview's next present attaches its own: one buffer at most.
///
/// A refusal of the end is the end's error, once, and nothing keeps it: what the parent still holds is that one
/// buffer, which it lets go itself at the engine's next attach, as it gives its GPU up in the background, or as the
/// engine ends, so nothing is asked of it again. An end the engine's own end overtook is no failure.
///
/// The parent orders its end apart from the turn its presents take, so the end must not land between a preview's
/// attach and its present: a preview is counted in as it is made, the end of a preview, which waits for its own draw
/// under way, is a step of one turn for each engine, run once the step asked of that engine before it has ended, and a
/// preview's first present waits for every step asked of its engine before it (`endsSettled`). An engine's steps never
/// wait for another engine's, and a preview's later presents need no turn, since an end asked after its first present
/// finds it counted, and its own end waits for its own draw (`Preview.drawEnded`).
final class EngineGpuPreviews: @unchecked Sendable {
    private struct Held {
        /// The GPU previews of the engine that have not ended.
        var previews = 0
        /// Whether the engine has ended, which let go of everything the parent held.
        var ended = false
        /// The last step asked of the engine's turn.
        var last: Task<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: [Int64: Held]())

    /// Counts a GPU preview of `engine` in, as it is made.
    func join(_ engine: Int64) {
        state.withLock { $0[engine, default: Held()].previews += 1 }
    }

    /// Waits for every step asked of `engine`'s turn so far to end.
    func settled(_ engine: Int64) async {
        let last = state.withLock { $0[engine]?.last }
        await last?.value
    }

    /// Asks, in the engine's turn and at once, for a GPU preview of `engine` to be counted out once `drawEnded` has
    /// answered, and when it was the last, for the engine's preview to be let go through `end`; an engine that has
    /// ended is asked nothing. The task answers the parent's refusal, which is the end's error.
    func leaving(
        _ engine: Int64, after drawEnded: @escaping @Sendable () async -> Void,
        end: @escaping ParentEngineDoor.EndPreviewCall
    ) -> Task<Result<Void, any Error>, Never> {
        inTurn(engine) { [state] () -> Result<Void, any Error> in
            await drawEnded()
            let last = state.withLock { held -> Bool in
                held[engine, default: Held()].previews -= 1
                let now = held[engine, default: Held()]
                return now.previews == 0 && !now.ended
            }
            guard last else { return .success(()) }
            do {
                try await end()
                return .success(())
            } catch {
                // The engine's own end, asked while this one was on its way, lets go of everything the parent held:
                // an end it overtook has nothing left to fail at.
                return state.withLock { $0[engine, default: Held()].ended } ? .success(()) : .failure(error)
            }
        }
    }

    /// The engine has ended: nothing of it is to be let go any more.
    func engineEnded(_ engine: Int64) {
        state.withLock { $0[engine, default: Held()].ended = true }
    }

    /// Asks `step` of `engine`'s turn at once, to run once every step asked of that engine before it has ended, and
    /// answers the task that runs it.
    private func inTurn<Answer: Sendable>(_ engine: Int64, _ step: @escaping @Sendable () async -> Answer)
        -> Task<Answer, Never>
    {
        state.withLock { held -> Task<Answer, Never> in
            let before = held[engine, default: Held()].last
            let mine = Task {
                await before?.value
                return await step()
            }
            held[engine, default: Held()].last = Task { _ = await mine.value }
            return mine
        }
    }
}
