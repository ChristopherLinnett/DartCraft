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
    ///
    /// So does one the GPU refuses once the draw is no longer current. As the app leaves the screen the parent takes the
    /// engine's GPU at once, ahead of a present that still waits its turn, so such a refusal says nothing of the GPU the
    /// draw finds when it is asked again on the return.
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
        do {
            return try await present(params, loan.buffer, Preview.turn)
        } catch CraftError.Gpu where !current() {
            throw DrawNoLongerCurrent()
        }
    }

    /// Lets the engine's preview go. An engine busy with a long job does so once the job has ended, which nobody waits
    /// for: `refused` is then told what it refuses that with, if it does.
    func ended(refused: @escaping @Sendable (any Error) -> Void) async throws {
        do {
            try await end(Preview.turn)
        } catch CraftError.Busy {
            Task {
                do { try await end(.inOrder) } catch { refused(error) }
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
/// drew each frame shown. A first present of a draw no longer current decides nothing, where it was never made or where
/// the GPU refused it, and nor does one the engine ran nothing of, busy with a long job (`CraftError.Busy`).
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
        } catch let undecided where Self.decidesNothing(undecided) {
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

    /// Whether `failure` says nothing of how the engine draws into the buffer: the draw was overtaken, or the engine
    /// was busy.
    private static func decidesNothing(_ failure: any Error) -> Bool {
        if case .Busy? = failure as? CraftError { true } else { failure is DrawNoLongerCurrent }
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
/// The previews made on the GPU feed are kept under one lock, each until its own end, and the leaving that empties the
/// feed asks the parent's end. A preview made meanwhile is joined before or after it, and either is safe: the parent
/// orders its end against the presents of every preview, and that preview's next present attaches its own buffer.
/// Each preview's own end follows its own draw under way (`Preview.drawEnded`) while that draw can still reach the
/// target, that is while the preview is on the GPU feed, so no present of it reaches the engine after it left, and a
/// move to frames that draw makes comes before it. A preview that moved to frames draws frame renders, which hold
/// nothing of the target's, and its end does not wait for them.
///
/// **A preview's end answers whether its target was released, by the one operation that released it,** chosen once,
/// in the locked step after any draw of it that could reach the target has ended, and never again: the parent's end asked for this preview (by its
/// move to frames, or by this end, where it was the last on the GPU feed), which an engine busy with a long job answers
/// at once and does as the job ends (`GpuPreview.ended`); otherwise the engine's end, where the bridge
/// took the engine out; otherwise none, done at once, as another preview still holds the target. It forwards that
/// operation's answer, a refusal included, and nothing else gives it: the shutdown's own result is its caller's. So:
/// an end whose parent end was asked before the engine was taken out answers as that call does, whether it released
/// the target or was refused as the engine closed under it; an end that started waiting with the engine taken out, and
/// no parent end asked for it (one that moved to frames as the engine was taken out included), answers as the engine's
/// end does. A refusal is the end's error, once, and nothing keeps it: what the parent still holds is that one buffer,
/// which it lets go itself at the engine's next attach, as it gives its GPU up in the background, or as the engine
/// ends.
final class EngineGpuPreviews: @unchecked Sendable {
    /// Where a preview made on the GPU feed stands.
    private enum Member {
        case onGpu
        /// Moved to frames, with the parent's end its move asked, where the move left none on the GPU feed then and
        /// the engine had not been taken out.
        case moved(parentEnd: Answer<Void>?)
    }

    private struct Held {
        /// The engine's previews made on the GPU feed that have not ended.
        var previews: [Int64: Member] = [:]
        /// The engine's end, held from the first preview joined.
        let engineEnd: EngineEnd
    }

    /// The one operation a preview's leaving of the GPU feed is answered by.
    private enum Release {
        /// None: another preview on the GPU feed still holds the target, and the engine runs.
        case none
        /// The parent's end, which this leaving asks: it was the last on the GPU feed.
        case parentEnd
        /// The parent's end the preview's move to frames asked.
        case asked(Answer<Void>)
        /// The engine's end: the bridge took the engine out, and no parent end was asked for this preview.
        case engineEnd(EngineEnd)
    }

    private let state = OSAllocatedUnfairLock(initialState: [Int64: Held]())

    /// Joins `preview` of `engine`, whose end is `engineEnd`, as it is made on the GPU feed.
    func join(_ engine: Int64, _ preview: Int64, engineEnd: EngineEnd) {
        state.withLock { $0[engine, default: Held(engineEnd: engineEnd)].previews[preview] = .onGpu }
    }

    /// Ends `preview` of `engine` once `drawEnded` has answered, as the type says; throws what the operation that
    /// released its target was refused with.
    func end(
        _ engine: Int64, _ preview: Int64, after drawEnded: @escaping @Sendable () async -> Void,
        end: @escaping @Sendable () async throws -> Void
    ) async throws {
        // The preview has closed, so it begins no draw: one under way is waited for only while it can reach the target.
        let onGpu = state.withLock { held -> Bool in
            if case .onGpu? = held[engine]?.previews[preview] { true } else { false }
        }
        if onGpu { await drawEnded() }
        switch state.withLock({ Self.leave(engine, preview, in: &$0) }) {
        case .none: return
        case .parentEnd: try await end()
        case .asked(let parentEnd): try await parentEnd.value()
        case .engineEnd(let engineEnd): try await engineEnd.value()
        }
    }

    /// `preview` of `engine` has moved to frames: it leaves the GPU feed at once, and where it was the last, the
    /// parent's end is asked, whose answer the preview's own end gives, and a refusal of which `trace` notes too.
    func movedToFrames(
        _ engine: Int64, _ preview: Int64, end: @escaping @Sendable () async throws -> Void,
        trace: @escaping PreviewTrace
    ) {
        let asked = Answer<Void>()
        guard case .parentEnd = state.withLock({ Self.leave(engine, preview, in: &$0, movingTo: asked) }) else {
            return
        }
        Task {
            do {
                try await end()
                asked.give(.success(()))
            } catch {
                trace(preview, "letting the engine's preview go as this preview moved to frames failed: \(error)")
                asked.give(.failure(error))
            }
        }
    }

    /// Takes `preview` of `engine` off the GPU feed, at its end, or, `movingTo` frames, keeping in its entry `asked`,
    /// the answer of the parent's end the move asks, where it does; answers the one operation its leaving is answered
    /// by. Called under the lock.
    private static func leave(
        _ engine: Int64, _ preview: Int64, in held: inout [Int64: Held], movingTo asked: Answer<Void>? = nil
    ) -> Release {
        // An entry is made in the step that holds the preview and taken only by its own end, which comes once; a
        // preview moves to frames once, before its end.
        guard let record = held[engine], let member = record.previews[preview] else { return .none }
        defer { forget(engine, in: &held) }
        if case .moved(let parentEnd) = member {
            held[engine]?.previews[preview] = nil
            if let parentEnd { return .asked(parentEnd) }
            return record.engineEnd.isTakenOut ? .engineEnd(record.engineEnd) : .none
        }
        let survivor = record.previews.contains { other, member in
            if case .onGpu = member { other != preview } else { false }
        }
        let release: Release =
            record.engineEnd.isTakenOut ? .engineEnd(record.engineEnd) : survivor ? .none : .parentEnd
        if let asked {
            let parentEnd: Answer<Void>? = if case .parentEnd = release { asked } else { nil }
            held[engine]?.previews[preview] = .moved(parentEnd: parentEnd)
        } else {
            held[engine]?.previews[preview] = nil
        }
        return release
    }

    /// Drops the record of `engine` once no preview made on its GPU feed is left. Called under the lock.
    private static func forget(_ engine: Int64, in held: inout [Int64: Held]) {
        if held[engine]?.previews.isEmpty == true { held[engine] = nil }
    }
}
