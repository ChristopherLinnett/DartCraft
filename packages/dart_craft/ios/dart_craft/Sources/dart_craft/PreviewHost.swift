import Flutter
import Foundation
import UIKit
import os

/// The previews of one Flutter engine, which the plugin makes over that engine's texture registry and a test over
/// stand-ins of its own. Each preview has a texture of its own, registered and let go on the main thread, where
/// Flutter insists a texture is, and drawn from tasks that are on no actor.
///
/// **The feed is chosen when a preview is made, and never again,** as on Android. It is the frame feed (the engine's
/// own frame, with the composition's alpha, copied into a pooled buffer) for an engine started without a GPU and for
/// one whose plugin handed its door no buffer preview. Otherwise the engine is asked to present into a buffer first
/// (`GpuPreview.takes`): if it draws, or refuses only the frame, the preview has the GPU feed (`GpuFeed`), and if it
/// refuses the buffer, has no GPU or the buffer cannot be made, the frame feed. Nothing here asks an engine to find a
/// device.
///
/// **A preview's end is one path** (`ending`): the preview closes and lets its texture go at once, and a GPU
/// preview's draw under way is waited for, and the engine's preview let go, in that engine's own turn, as
/// `EngineGpuPreviews` says. A Dart call's end completes on the parent's answer, and a refusal of it is the call's
/// error, once.
///
/// **A session** is one Dart isolate's previews. A preview asked under a session this host has not seen ends every
/// preview of the one before: a Dart that restarted holds none of them any more, and their textures, plays and
/// pacer threads would otherwise outlive it. Their textures go at once, and the rest of each end runs in its engine's
/// own turn, so the new preview waits for none of it but, on the same engine, for its first present's turn.
///
/// **The app leaving the screen** is told to every preview: nothing is drawn in the background, and what a texture
/// held is drawn again when the app is coming back.
final class PreviewHost: @unchecked Sendable {
    private struct State {
        var previews: [Int64: Preview] = [:]
        var session: Int64?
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
        for preview in held() { preview.leftScreen() }
    }

    /// The app is coming back to the screen. Called on the main thread.
    func backOnScreen() {
        for preview in held() { preview.backOnScreen() }
    }

    /// Makes a preview of `engine`, held under `handle` and started without a GPU when `cpuOnly`, asking a texture of
    /// `asked`, for the Dart isolate `asking` names.
    func create(asking: Int64, handle: Int64, engine: any BridgeEngine, cpuOnly: Bool, asked: PixelSize) async throws
        -> PreviewMessage
    {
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
            id: id, engineHandle: handle,
            feed: await feed(of: engine, handle: handle, preview: id, cpuOnly: cpuOnly, asked: asked),
            requests: requests,
            textures: textures, asked: asked, events: events, main: main, pacers: pacers, now: now, trace: trace,
            draws: draws, pools: pools)
        await onMain { preview.register() }
        // The session moved on while this preview was being made: it belongs to an isolate that is gone.
        let current = state.withLock { held -> Bool in
            if held.session == asking { held.previews[id] = preview }
            return held.session == asking
        }
        guard current else {
            await endedNoting([preview])
            throw unknownPreview(id)
        }
        return preview.message
    }

    /// The feed of the preview `preview` of `engine`, held under `handle`, as the type says.
    private func feed(of engine: any BridgeEngine, handle: Int64, preview: Int64, cpuOnly: Bool, asked: PixelSize)
        async -> any PreviewFeed
    {
        if !cpuOnly {
            if let gpu = (engine as? any GpuPreviewing)?.gpuPreview {
                let (pools, trace) = (pools, trace)
                let takes = await gpuPreviews.joined(handle) {
                    await gpu.takes(asked, pools: pools, preview: preview, trace: trace)
                }
                if takes {
                    return GpuFeed(gpu: gpu, preview: preview, trace: trace)
                }
            } else {
                trace(
                    preview, "the engine under this preview has no GPU preview of its own, so this preview draws frames"
                )
            }
        }
        return FrameFeed(preview: preview, engine: engine, trace: trace)
    }

    /// The preview held under `id`, or the refusal that names it.
    func preview(_ id: Int64) throws -> Preview {
        guard let found = state.withLock({ $0.previews[id] }) else { throw unknownPreview(id) }
        return found
    }

    /// The one place a preview call's answer, or its refusal, passes through, held to one rule: it waits for every
    /// report the preview posted for the call's own request until the call was given its answer, and for nothing else.
    /// A show's request is its frame; a play's start is the play's frames up to its first one drawn; a stop that ended
    /// a play has that play's frames, up to the one it waited for. What the platform tells by itself, statistics a
    /// timer sends, and every other call's reports serve no request of this one, and so a call that posted nothing (a
    /// stop that matched no play, a refusal that told nothing) answers at once. The preview is resolved before
    /// anything waits, so a call naming one that is not there is refused at once too. Dart hears each report the call
    /// waited for before its answer, never after.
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

    /// Ends `previews`, which nothing holds any more: each closes, their textures go at once, and each GPU preview's
    /// end is asked of its engine's turn, in order, before this answers, where its draw under way is waited for before
    /// the engine counts it out, so no present of it reaches the engine after the engine's preview was let go. The
    /// tasks answer each preview's end, a GPU preview's with the engine's refusal to let its preview go; another's at
    /// once.
    private func ending(_ previews: [Preview]) async -> [Task<Result<Void, any Error>, Never>] {
        for preview in previews { preview.close() }
        let ends = previews.map { preview -> Task<Result<Void, any Error>, Never> in
            guard let gpu = preview.engineGpu else { return Task { .success(()) } }
            return gpuPreviews.leaving(preview.engineHandle, after: { await preview.drawEnded() }, end: gpu.end)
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

    /// The engine under `handle` has ended: its previews can draw nothing more, and nothing of it is to be let go.
    func engineEnded(_ handle: Int64) {
        gpuPreviews.engineEnded(handle)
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

    /// Runs `work` on the main thread, as `main` runs it, and waits for it.
    private func onMain(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            main(0) {
                work()
                done.resume()
            }
        }
    }
}
