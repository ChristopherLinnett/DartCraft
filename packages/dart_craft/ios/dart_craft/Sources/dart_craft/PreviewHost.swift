import Flutter
import Foundation
import UIKit
import os

/// The previews of one Flutter engine, which the plugin makes over that engine's texture registry and a test over
/// stand-ins of its own. Each preview has a texture of its own, registered and let go on the main thread, where
/// Flutter insists a texture is, and drawn from tasks that are on no actor.
///
/// **Making a preview asks nothing of its engine.** It is made on the frame feed (the engine's own frame, with the
/// composition's alpha, copied into a pooled buffer) for an engine started without a GPU and for one whose plugin
/// handed its door no buffer preview, and on the GPU feed (`GpuFeed`) otherwise, whose first present decides, once,
/// whether it stays there, as its doc says. Nothing here asks an engine to find a device.
///
/// **A preview's end is one path** (`ending`): the preview closes and lets its texture go at once, and a GPU
/// preview's end follows its own draw under way, while that draw can still reach the engine's target, before it is
/// counted out of its engine and, as the last, lets the engine's preview go, as `EngineGpuPreviews` says. No end waits for another preview's. A Dart call's end answers as
/// the one operation `EngineGpuPreviews` gives it, a refusal of that being the call's error, once, and it completes at
/// once where it is given none.
///
/// **A session** is one Dart isolate's previews. A preview asked under a session this host has not seen ends every
/// preview of the one before: a Dart that restarted holds none of them any more, and their textures, plays and
/// pacer threads would otherwise outlive it. Their textures go at once, and the new preview waits for none of the rest
/// of their ends.
///
/// **The app leaving the screen** is told to every preview: nothing is drawn in the background, and what a texture
/// held is drawn again when the app is coming back.
final class PreviewHost: @unchecked Sendable {
    private struct State {
        var previews: [Int64: Preview] = [:]
        var session: Int64?
        /// Whether the app is off the screen, which a preview made meanwhile starts with.
        var offScreen = false
    }

    /// One count for the process, so an id is never two previews' even across Flutter engines.
    private static let nextPreview = OSAllocatedUnfairLock(initialState: Int64(0))

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let textures: (any PreviewTextures)?
    private let events: PreviewEventSender
    private let main: MainThread
    private let pacers: any PreviewPacers
    private let now: @Sendable () -> Int64
    private let trace: PreviewTrace
    private let draws: PreviewDraws
    private let pools: PoolMaker
    private let gpuPreviews = EngineGpuPreviews()
    private var observers: [any NSObjectProtocol] = []

    /// A host whose previews register in `textures`, report through `events`, do their main-thread work on `main`,
    /// pace their plays with `pacers`, read the time from `now`, note what happens to them in `trace` and begin
    /// their draws through `draws`, and make the pools of their buffers with `pools`.
    init(
        textures: (any PreviewTextures)? = nil, events: PreviewEventSender = PreviewEventSender(),
        main: @escaping MainThread = mainQueue,
        pacers: any PreviewPacers = DisplayLinkPacers(), now: @escaping @Sendable () -> Int64 = monotonicMicros,
        // The system's log, which a console attached to the app shows too.
        trace: @escaping PreviewTrace = { preview, what in NSLog("dart_craft preview %lld: %@", preview, what) },
        draws: @escaping PreviewDraws = detachedDraws, pools: @escaping PoolMaker = corePools
    ) {
        self.textures = textures
        self.events = events
        self.main = main
        self.pacers = pacers
        self.now = now
        self.trace = trace
        self.draws = draws
        self.pools = pools
    }

    /// Follows the app off the screen and back. Called once, on the main thread, by the plugin.
    func followApp() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                [weak self] _ in self?.leftScreen()
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) {
                [weak self] _ in self?.backOnScreen()
            },
        ]
    }

    /// The app has left the screen. Called on the main thread.
    func leftScreen() {
        for preview in screen(on: false) { preview.leftScreen() }
    }

    /// The app is coming back to the screen. Called on the main thread.
    func backOnScreen() {
        for preview in screen(on: true) { preview.backOnScreen() }
    }

    /// Notes whether the app is `on` the screen, and answers the previews held, in one step.
    private func screen(on: Bool) -> [Preview] {
        state.withLock { held in
            held.offScreen = !on
            return Array(held.previews.values)
        }
    }

    /// Makes a preview of `engine`, held under `handle` and started without a GPU when `cpuOnly`, asking a texture of
    /// `asked`, for the Dart isolate `asking` names, while the engine has not been taken out to end: `engineEnd` is the
    /// engine's own end, which its GPU previews hold, so no record of an ended engine is kept here.
    func create(
        asking: Int64, handle: Int64, engine: any BridgeEngine, cpuOnly: Bool, asked: PixelSize, engineEnd: EngineEnd
    ) async throws -> PreviewMessage {
        // A host with no texture registry, as a unit test's is, has nowhere to register a preview's texture.
        guard let textures else {
            let words = "this host has no texture registry to make a preview's texture in"
            throw PigeonError(code: "unsupported", message: words, details: ["detail": words])
        }
        let earlier = state.withLock { held -> [Preview] in
            if held.session == asking { return [] }
            held.session = asking
            defer { held.previews.removeAll() }
            return Array(held.previews.values)
        }
        if !earlier.isEmpty {
            await endedNoting(earlier)
            trace(0, "a new session ended \(earlier.count) previews of the one before")
        }
        guard let requests = engine as? any PreviewRequests else {
            let words = "the engine under handle \(handle) offers no preview: its plugin answers no preview requests"
            throw PigeonError(code: "unsupported", message: words, details: ["detail": words])
        }
        let id = Self.nextPreview.withLock { next -> Int64 in
            next += 1
            return next
        }
        let preview = Preview(
            id: id, engineHandle: handle, feed: feed(of: engine, handle: handle, preview: id, cpuOnly: cpuOnly),
            requests: requests, textures: textures, asked: asked, events: events, main: main, pacers: pacers, now: now,
            trace: trace, draws: draws, pools: pools)
        // Registered and held in one step of the main thread, where a newer session lets the previews it ends go: a
        // preview whose session moved on, or whose engine was taken out to end, while it was made is let go in that
        // step and refused, having drawn nothing. Held under the lock `engineEnded` takes, so an engine's end finds
        // every preview held before it was taken out, and in the step the app's trips are told in, so a preview made
        // off the screen starts off it.
        let refusal = await onMain { [state, gpuPreviews] () -> PigeonError? in
            preview.register()
            let held = state.withLock { held -> Result<Bool, PigeonError> in
                if held.session != asking { return .failure(unknownPreview(id)) }
                if engineEnd.isTakenOut { return .failure(notStarted(handle)) }
                held.previews[id] = preview
                if preview.engineGpu != nil { gpuPreviews.join(handle, id, engineEnd: engineEnd) }
                return .success(held.offScreen)
            }
            switch held {
            case .success(let offScreen):
                if offScreen { preview.leftScreen() }
                return nil
            case .failure(let refusal):
                preview.close()
                preview.release()
                return refusal
            }
        }
        if let refusal { throw refusal }
        return preview.message
    }

    /// The feed of the preview `preview` of `engine`, held under `handle`, as the type says.
    private func feed(of engine: any BridgeEngine, handle: Int64, preview: Int64, cpuOnly: Bool) -> any PreviewFeed {
        let frames = FrameFeed(preview: preview, engine: engine, trace: trace)
        if !cpuOnly {
            if let gpu = (engine as? any GpuPreviewing)?.gpuPreview {
                return GpuFeed(
                    gpu: gpu, frames: frames, preview: preview, trace: trace,
                    leftGpu: { [gpuPreviews, trace, end = ending(gpu, of: preview)] in
                        gpuPreviews.movedToFrames(handle, preview, end: end, trace: trace)
                    })
            } else {
                trace(
                    preview, "the engine under this preview has no GPU preview of its own, so this preview draws frames"
                )
            }
        }
        return frames
    }

    /// The parent's end of `gpu`, asked for the preview `preview`, which notes the refusal of one nobody waits for.
    private func ending(_ gpu: GpuPreview, of preview: Int64) -> @Sendable () async throws -> Void {
        { [trace] in
            try await gpu.ended {
                trace(preview, "letting the engine's preview go as its long job ended failed: \($0)")
            }
        }
    }

    /// The preview held under `id`, or the refusal that names it.
    func preview(_ id: Int64) throws -> Preview {
        guard let found = state.withLock({ $0.previews[id] }) else { throw unknownPreview(id) }
        return found
    }

    /// The one place a preview call's answer, or its refusal, passes through, held to one rule: it waits for every
    /// report the preview posted for the call's own request until the call was given its answer, and for nothing else.
    /// A show's request is its frame; a play's start is the play's frames up to its first one drawn, and all the preview
    /// had told as the play was taken, so the status the play before it ended with is heard before it; a stop has the
    /// frames of the play whose frame it waited for, up to that one, or of the play it ended; a play's end has all the
    /// preview had told by then, or by the ask where the play is not the newest, so the status it ended with is heard
    /// before it. What the platform tells by itself, statistics a timer sends, and every other call's reports serve no
    /// request of this one, and so a call that posted nothing (a refusal that told nothing, or a stop that matched no
    /// play and waited for no frame) answers at once. The preview is resolved before anything waits, so a call naming
    /// one that is not there is refused at once too. Dart hears each report the call waited for before its answer,
    /// never after.
    func answered<T: Sendable>(_ id: Int64, _ ask: (Preview) async throws -> Replied<T>) async throws -> T {
        let told = try await ask(try preview(id))
        await events.awaitSent(told.ticket)
        return try told.result.get()
    }

    /// Ends the preview under `id`, as the type says: completes once the engine has let its preview go where it was the
    /// last of the engine's GPU previews, and fails with the engine's refusal of that.
    func end(_ id: Int64) async throws {
        guard let preview = state.withLock({ $0.previews.removeValue(forKey: id) }) else { throw unknownPreview(id) }
        try await ending([preview])[0].value.get()
    }

    /// Ends `previews`, which nothing holds any more: each closes, so it begins no draw, and their textures go at once.
    /// The tasks answer each preview's end: a GPU preview's once its own draw under way has ended and its engine has
    /// counted it out, with the engine's refusal to let its preview go; another's at once.
    private func ending(_ previews: [Preview]) async -> [Task<Result<Void, any Error>, Never>] {
        for preview in previews { preview.close() }
        let ends = previews.map { preview -> Task<Result<Void, any Error>, Never> in
            guard let gpu = preview.engineGpu else { return Task { .success(()) } }
            return Task { [gpuPreviews, end = ending(gpu, of: preview.id)] () -> Result<Void, any Error> in
                do {
                    try await gpuPreviews.end(
                        preview.engineHandle, preview.id, after: { await preview.drawEnded() }, end: end)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }
        }
        await onMain {
            for preview in previews { preview.release() }
        }
        return ends
    }

    /// Ends `previews` as `ending` does, for an end no Dart call waits for: their textures are gone when this answers,
    /// and a refusal of the engine is noted once it comes.
    private func endedNoting(_ previews: [Preview]) async {
        let ends = await ending(previews)
        for (preview, end) in zip(previews, ends) {
            let (trace, id) = (trace, preview.id)
            Task {
                if case .failure(let error) = await end.value {
                    trace(id, "letting the engine's preview go as the preview ended failed: \(error)")
                }
            }
        }
    }

    /// The engine under `handle` has been taken out to end: its previews can draw nothing more.
    func engineEnded(_ handle: Int64) {
        for preview in held() where preview.engineHandle == handle { preview.engineEnded() }
    }

    /// Ends every preview at once. Called on the main thread, when the Flutter engine goes, which ends its engines
    /// too: their end lets go of everything the parent held, so nothing more is asked of them here.
    func detach() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        let ending = state.withLock { held -> [Preview] in
            defer { held.previews.removeAll() }
            return Array(held.previews.values)
        }
        for preview in ending { preview.close() }
        for preview in ending { preview.release() }
    }

    private func held() -> [Preview] { state.withLock { Array($0.previews.values) } }

    /// Runs `work` on the main thread, as `main` runs it, and waits for what it answers.
    private func onMain<Answer: Sendable>(_ work: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { (done: CheckedContinuation<Answer, Never>) in
            main(0) { done.resume(returning: work()) }
        }
    }
}
