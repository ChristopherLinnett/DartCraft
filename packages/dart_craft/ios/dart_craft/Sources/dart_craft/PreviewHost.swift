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
/// **A preview's end is one path** (`finish`): the preview closes and lets its texture go, a GPU preview's draw under
/// way is waited for, and the engine's preview is let go as `EngineGpuPreviews` says. A Dart call's end completes on
/// the parent's answer, and a refusal of it is the call's error; the next end of the same preview asks the parent
/// again.
///
/// **A session** is one Dart isolate's previews. A preview asked under a session this host has not seen ends every
/// preview of the one before: a Dart that restarted holds none of them any more, and their textures, plays and
/// pacer threads would otherwise outlive it.
///
/// **The app leaving the screen** is told to every preview: nothing is drawn in the background, and what a texture
/// held is drawn again when the app is coming back.
final class PreviewHost: @unchecked Sendable {
    private struct State {
        var previews: [Int64: Preview] = [:]
        var session: Int64?
        /// The previews that have ended whose engine refused to let its preview go, by id: their engine's handle and
        /// its preview, which the next end of the same preview asks again.
        var owed: [Int64: (engine: Int64, gpu: GpuPreview)] = [:]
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
            // What the Dart before owed is nobody's to ask again: the previews the new one makes attach their own.
            held.owed.removeAll()
            defer { held.previews.removeAll() }
            return Array(held.previews.values)
        }
        if !earlier.isEmpty {
            for preview in earlier { await finishNoting(preview) }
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
            await finishNoting(preview)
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
    /// last of the engine's GPU previews, and fails with the engine's refusal of that. An end of a preview whose engine
    /// refused asks the engine again.
    func end(_ id: Int64) async throws {
        let ending = state.withLock { held -> (preview: Preview?, owed: (engine: Int64, gpu: GpuPreview)?) in
            (held.previews.removeValue(forKey: id), held.owed[id])
        }
        if let preview = ending.preview {
            try await finish(preview)
        } else if let owed = ending.owed {
            try await gpuPreviews.endAgain(owed.engine, end: owed.gpu.end)
            state.withLock { _ = $0.owed.removeValue(forKey: id) }
        } else {
            throw unknownPreview(id)
        }
    }

    /// Ends `preview`, which nothing holds any more: it closes and lets its texture go, and a GPU preview's draw under
    /// way is waited for before its engine counts it out, so no present of it reaches the engine after the engine's
    /// preview was let go. Rethrows the engine's refusal to let it go, and keeps what is owed for the next end.
    private func finish(_ preview: Preview) async throws {
        preview.close()
        await onMain { preview.release() }
        guard let gpu = preview.engineGpu else { return }
        await preview.drawEnded()
        do {
            try await gpuPreviews.left(preview.engineHandle, end: gpu.end)
        } catch {
            state.withLock { $0.owed[preview.id] = (preview.engineHandle, gpu) }
            throw error
        }
    }

    /// Ends `preview` as `finish` does, for an end no Dart call waits for: a refusal is noted.
    private func finishNoting(_ preview: Preview) async {
        do {
            try await finish(preview)
        } catch {
            trace(preview.id, "letting the engine's preview go as the preview ended failed: \(error)")
        }
    }

    /// The engine under `handle` has ended: its previews can draw nothing more, and nothing of it is to be let go.
    func engineEnded(_ handle: Int64) {
        gpuPreviews.engineEnded(handle)
        state.withLock { held in held.owed = held.owed.filter { $0.value.engine != handle } }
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
