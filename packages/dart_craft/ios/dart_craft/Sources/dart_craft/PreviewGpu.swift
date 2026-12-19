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

    /// The engine's present of the request `params` into `buffer`, on the main actor, where the parent's call is, made
    /// only while the draw is `current`, which is read in the same step that makes the call: a draw that is no longer
    /// current throws `DrawNoLongerCurrent` and asks nothing of the engine.
    func presented(_ params: String, into buffer: CVPixelBuffer, current: @escaping DrawCurrent) async throws
        -> Presented
    {
        try await Self.presented(present, params, BufferOnLoan(buffer: buffer), current)
    }

    @MainActor
    private static func presented(
        _ present: ParentEngineDoor.BufferPreviewCall, _ params: String, _ loan: BufferOnLoan,
        _ current: DrawCurrent
    ) async throws -> Presented {
        guard current() else { throw DrawNoLongerCurrent() }
        return try await present(params, loan.buffer)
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
/// is the first present. The engine's answer,
/// shown or not, or its refusal of the frame itself (`CraftError.NotFound`, a composition the project does not hold),
/// keeps the GPU feed. Any other failure moves the preview to the frame feed for good, and that same frame is drawn
/// there: a refusal of the GPU or of the buffer (`CraftError.Gpu`, `CraftError.InvalidParams`), the engine's
/// `CraftError.Internal`, a pool or a buffer that cannot be made, or anything else; `trace` notes the move, and the
/// status names the feed that drew each frame shown. A first present that was never made, as of a draw no longer
/// current, decides nothing.
///
/// One draw at a time uses it, as the pool says, so nothing guards what the first present decided.
final class GpuFeed: PreviewFeed, @unchecked Sendable {
    let gpu: GpuPreview
    let preview: Int64
    let trace: PreviewTrace
    /// The feed a refused first present moves the preview to.
    private let frames: FrameFeed
    /// What the first present decided: nil until it has.
    private var onGpu: Bool?

    init(gpu: GpuPreview, frames: FrameFeed, preview: Int64, trace: @escaping PreviewTrace) {
        self.gpu = gpu
        self.frames = frames
        self.preview = preview
        self.trace = trace
    }

    var kind: PreviewFeedMessage { .gpu }

    func fill(
        _ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers,
        current: @escaping DrawCurrent
    ) async throws -> FilledBuffer? {
        switch onGpu {
        case true?: return try await presented(params, size: size, spare: spare, from: buffers, current: current)
        case false?: return try await frames.fill(params, size: size, spare: spare, from: buffers, current: current)
        case nil: break
        }
        do {
            let filled = try await presented(params, size: size, spare: spare, from: buffers, current: current)
            guard let filled else { return nil }
            onGpu = true
            return filled
        } catch let undecided as DrawNoLongerCurrent {
            throw undecided
        } catch let refusal as CraftError where Self.refusesTheFrame(refusal) {
            onGpu = true
            throw refusal
        } catch {
            onGpu = false
            trace(preview, "the GPU preview could not be set up, so this preview draws frames from now on: \(error)")
            return try await frames.fill(params, size: size, spare: spare, from: buffers, current: current)
        }
    }

    /// Whether `refusal` is the engine's refusal of the frame itself, which says the engine took the buffer.
    private static func refusesTheFrame(_ refusal: CraftError) -> Bool {
        if case .NotFound = refusal { true } else { false }
    }

    private func presented(
        _ params: String, size: PixelSize, spare: CVPixelBuffer?, from buffers: PreviewBuffers,
        current: @escaping DrawCurrent
    ) async throws -> FilledBuffer? {
        guard let buffer = try buffers.buffer(size, spare: spare, preview: preview, trace: trace) else { return nil }
        let presented = try await gpu.presented(params, into: buffer, current: current)
        return FilledBuffer(buffer: buffer, shown: presented == .shown, by: .gpu)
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
/// The count is kept under one lock, and the end that takes it to nought lets the engine's preview go. A preview made
/// meanwhile is counted before or after it, and either is safe: the parent orders its end against the presents of
/// every preview, and that preview's next present attaches its own buffer. Each preview's own end follows its own draw
/// under way (`Preview.drawEnded`), so no present of it reaches the engine after it was counted out.
///
/// A refusal of the end is the end's error, once, and nothing keeps it: what the parent still holds is that one
/// buffer, which it lets go itself at the engine's next attach, as it gives its GPU up in the background, or as the
/// engine ends, so nothing is asked of it again. **An end that meets the engine's own end** (`engineEnding`), asked
/// before it or while it was on its way, answers as the engine's end answers, which lets go of everything the parent
/// held: done when it was done, its refusal when it was refused. An engine's record is kept only while one of its GPU
/// previews has not ended, or an end of it is on its way.
final class EngineGpuPreviews: @unchecked Sendable {
    private struct Held {
        /// The GPU previews of the engine that have not ended.
        var previews = 0
        /// The ends of the engine's preview on their way.
        var ending = 0
        /// The engine's own end, once it is asked.
        var engineEnd: Answer<Void>?
    }

    /// What a preview's end comes to, once it is counted out.
    private enum Leaving {
        case kept
        case last
        case engineEnd(Answer<Void>)
    }

    private let state = OSAllocatedUnfairLock(initialState: [Int64: Held]())

    /// Counts a GPU preview of `engine` in, as it is made.
    func join(_ engine: Int64) {
        state.withLock { $0[engine, default: Held()].previews += 1 }
    }

    /// Counts a GPU preview of `engine` out, once its own draw under way has ended, and lets the engine's preview go
    /// through `end` when it was the last; throws the refusal of that, or answers as the engine's own end, as the type
    /// says.
    func left(_ engine: Int64, end: ParentEngineDoor.EndPreviewCall) async throws {
        let leaving = state.withLock { held -> Leaving in
            held[engine, default: Held()].previews -= 1
            let now = held[engine, default: Held()]
            if let engineEnd = now.engineEnd {
                Self.forget(engine, in: &held)
                return .engineEnd(engineEnd)
            }
            if now.previews > 0 { return .kept }
            held[engine, default: Held()].ending += 1
            return .last
        }
        switch leaving {
        case .kept: return
        case .engineEnd(let engineEnd): return try await engineEnd.value()
        case .last: break
        }
        let refusal: (any Error)?
        do {
            try await end()
            refusal = nil
        } catch {
            refusal = error
        }
        let engineEnd = state.withLock { held -> Answer<Void>? in
            held[engine, default: Held()].ending -= 1
            defer { Self.forget(engine, in: &held) }
            return held[engine]?.engineEnd
        }
        if let engineEnd { return try await engineEnd.value() }
        if let refusal { throw refusal }
    }

    /// The engine's own end has been asked, and `engineEnd` answers what came of it.
    func engineEnding(_ engine: Int64, _ engineEnd: Answer<Void>) {
        state.withLock { held in
            if held[engine] != nil { held[engine]?.engineEnd = engineEnd }
        }
    }

    /// Drops the record of `engine` once nothing needs it.
    private static func forget(_ engine: Int64, in held: inout [Int64: Held]) {
        if let record = held[engine], record.previews <= 0, record.ending == 0 { held[engine] = nil }
    }
}
