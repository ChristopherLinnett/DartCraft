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
/// `CraftError.Internal`, a pool or a buffer that cannot be made, or anything else; `trace` notes the move, the move
/// counts the preview out of its engine's GPU previews in the same step (`leftGpu`), and the status names the feed that
/// drew each frame shown. A first present that was never made, as of a draw no longer current, decides nothing.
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
    /// Counts the preview out of its engine's GPU previews as it moves to frames.
    private let leftGpu: @Sendable () -> Void

    init(
        gpu: GpuPreview, frames: FrameFeed, preview: Int64, trace: @escaping PreviewTrace,
        leftGpu: @escaping @Sendable () -> Void
    ) {
        self.gpu = gpu
        self.frames = frames
        self.preview = preview
        self.trace = trace
        self.leftGpu = leftGpu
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
            leftGpu()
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

/// An engine's end as what depends on it holds it, made with the engine: the bridge takes it out in the step that
/// removes the engine from its table, and gives it what the parent's shutdown answered. A preview of the engine holds
/// it from its making, so nothing that waits on the engine's end looks it up in a store that may have let it go.
final class EngineEnd: @unchecked Sendable {
    private let takenOut = OSAllocatedUnfairLock(initialState: false)
    private let answer = Answer<Void>()

    /// Whether the bridge has taken the engine out to end it.
    var isTakenOut: Bool { takenOut.withLock { $0 } }

    /// The engine is being ended. Called in the step that removes it from the bridge's table.
    func takeOut() { takenOut.withLock { $0 = true } }

    /// The parent's shutdown answered `result`.
    func ended(_ result: Result<Void, any Error>) { answer.give(result) }

    /// What the parent's shutdown answered, once it has.
    func value() async throws { try await answer.value() }
}

/// The GPU previews of each engine of a host, which share the engine's one preview target: the parent attaches a
/// preview's buffer on each present of it and holds the last one it drew into until another is attached or its
/// preview is let go (`endPreview`), which lets go of the target whichever preview attached it. So the engine's
/// preview is let go only as the last GPU preview of the engine leaves the GPU feed, by its end or by a move to
/// frames, and never under a present of another: a survivor draws on, its play included. Until the parent gives each
/// preview a target of its own, it may hold the last buffer of a preview that has left until a surviving preview's
/// next present attaches its own: one buffer at most.
///
/// The previews on the GPU feed are kept under one lock, and the leaving that empties them asks the parent's end. A
/// preview made meanwhile is joined before or after it, and either is safe: the parent orders its end against the
/// presents of every preview, and that preview's next present attaches its own buffer. Each preview's own end follows
/// its own draw under way (`Preview.drawEnded`), so no present of it reaches the engine after it left.
///
/// **A preview's end completes on whichever of the target's two release owners answers first**: the parent's end, or
/// the engine's own end, which lets go of everything the parent held. An end of a preview whose engine the bridge has
/// taken out, or that is under way as the bridge takes it out, answers as the engine's end answers, done or refused,
/// whatever its own draw or its own call of the parent still waits for. A refusal of the parent's end, with the engine
/// running, is the end's error, once, and nothing keeps it: what the parent still holds is that one buffer, which it
/// lets go itself at the engine's next attach, as it gives its GPU up in the background, or as the engine ends. An
/// engine's record is kept only while one of its previews is on the GPU feed or an end of one is under way.
final class EngineGpuPreviews: @unchecked Sendable {
    private struct Held {
        /// The engine's previews on the GPU feed.
        var previews: Set<Int64> = []
        /// What answers each end under way.
        var ending: [ObjectIdentifier: Answer<Void>] = [:]
        /// The engine's end, held from the first preview joined.
        let engineEnd: EngineEnd
    }

    /// What a preview's leaving asks of the parent.
    private enum Leaving {
        case nothing
        case end
        case engineEnd
    }

    private let state = OSAllocatedUnfairLock(initialState: [Int64: Held]())

    /// Joins `preview` of `engine`, whose end is `engineEnd`, as it is made on the GPU feed.
    func join(_ engine: Int64, _ preview: Int64, engineEnd: EngineEnd) {
        state.withLock { _ = $0[engine, default: Held(engineEnd: engineEnd)].previews.insert(preview) }
    }

    /// Ends `preview` of `engine` once `drawEnded` has answered, as the type says; throws what the release owner that
    /// answered first was refused with.
    func end(
        _ engine: Int64, _ preview: Int64, after drawEnded: @escaping @Sendable () async -> Void,
        end: @escaping ParentEngineDoor.EndPreviewCall
    ) async throws {
        let released = Answer<Void>()
        let key = ObjectIdentifier(released)
        let engineEnd = state.withLock { held -> EngineEnd? in
            held[engine]?.ending[key] = released
            return held[engine]?.engineEnd
        }
        // A preview the engine no longer counts, as one that moved to frames, has nothing of the parent's to let go.
        guard let engineEnd else { return }
        defer {
            state.withLock { held in
                held[engine]?.ending[key] = nil
                Self.forget(engine, in: &held)
            }
        }
        if engineEnd.isTakenOut { Self.answer(released, as: engineEnd) }
        Task { [state] in
            await drawEnded()
            let leaving = state.withLock { Self.leave(engine, preview, in: &$0) }
            guard case .end = leaving else {
                if case .nothing = leaving { released.give(.success(())) }
                return
            }
            do {
                try await end()
                released.give(.success(()))
            } catch {
                // An end the bridge's own end of the engine overtook is answered by that end.
                if !engineEnd.isTakenOut { released.give(.failure(error)) }
            }
        }
        try await released.value()
    }

    /// `preview` of `engine` has moved to frames: it leaves the GPU previews at once, and where it was the last, the
    /// engine's preview is let go, a refusal of which `trace` notes, as no call waits for it.
    func movedToFrames(
        _ engine: Int64, _ preview: Int64, end: @escaping ParentEngineDoor.EndPreviewCall, trace: @escaping PreviewTrace
    ) {
        guard case .end = state.withLock({ Self.leave(engine, preview, in: &$0) }) else { return }
        Task {
            do { try await end() } catch {
                trace(preview, "letting the engine's preview go as this preview moved to frames failed: \(error)")
            }
        }
    }

    /// The bridge has taken `engine` out to end it: every end of its previews under way answers as its end answers.
    func engineEnding(_ engine: Int64) {
        let (waiting, engineEnd) = state.withLock { held in
            (held[engine].map { Array($0.ending.values) } ?? [], held[engine]?.engineEnd)
        }
        guard let engineEnd else { return }
        for released in waiting { Self.answer(released, as: engineEnd) }
    }

    /// Takes `preview` of `engine` off the GPU feed, and answers what that asks of the parent. Called under the lock.
    private static func leave(_ engine: Int64, _ preview: Int64, in held: inout [Int64: Held]) -> Leaving {
        guard let record = held[engine], record.previews.contains(preview) else { return .nothing }
        held[engine]?.previews.remove(preview)
        defer { forget(engine, in: &held) }
        if record.engineEnd.isTakenOut { return .engineEnd }
        return record.previews.count == 1 ? .end : .nothing
    }

    /// Gives `released` what the engine's end answers, once it does.
    private static func answer(_ released: Answer<Void>, as engineEnd: EngineEnd) {
        Task {
            do {
                try await engineEnd.value()
                released.give(.success(()))
            } catch {
                released.give(.failure(error))
            }
        }
    }

    /// Drops the record of `engine` once nothing needs it. Called under the lock.
    private static func forget(_ engine: Int64, in held: inout [Int64: Held]) {
        if let record = held[engine], record.previews.isEmpty, record.ending.isEmpty { held[engine] = nil }
    }
}
