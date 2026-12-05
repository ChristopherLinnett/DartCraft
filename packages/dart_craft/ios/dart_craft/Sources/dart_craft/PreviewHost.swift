import Flutter
import Foundation
import UIKit
import os

/// The previews of one Flutter engine, which the plugin makes over that engine's texture registry and a test over
/// stand-ins of its own. Each preview has a texture of its own, registered and let go on the main thread, where
/// Flutter insists a texture is, and drawn from tasks that are on no actor.
///
/// **Every preview has the frame feed** on iOS: the engine's own frame, with the composition's alpha, copied into
/// a pooled buffer.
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

    /// Makes a preview of `engine`, held under `handle`, asking a texture of `asked`, for the Dart isolate `asking`
    /// names.
    func create(asking: Int64, handle: Int64, engine: any BridgeEngine, asked: PixelSize) async throws -> PreviewMessage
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
            for preview in earlier { preview.close() }
            await onMain {
                for preview in earlier { preview.release() }
            }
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
            id: id, engineHandle: handle, engine: engine, requests: requests, textures: textures, asked: asked,
            events: events, main: main, pacers: pacers, now: now, trace: trace, draws: draws, pools: pools)
        await onMain { preview.register() }
        // The session moved on while this preview was being made: it belongs to an isolate that is gone.
        let current = state.withLock { held -> Bool in
            if held.session == asking { held.previews[id] = preview }
            return held.session == asking
        }
        guard current else {
            preview.close()
            await onMain { preview.release() }
            throw unknownPreview(id)
        }
        return preview.message
    }

    /// The preview held under `id`, or the refusal that names it.
    func preview(_ id: Int64) throws -> Preview {
        guard let found = state.withLock({ $0.previews[id] }) else { throw unknownPreview(id) }
        return found
    }

    /// The answer of one call of a preview: runs `ask` and hands its answer over only once every event the preview
    /// had posted before that answer was completed has reached Dart — the ready a drawn frame told is heard there
    /// before the frame's answer, as it was told. The wait is on the sends this preview's news rode on, and on
    /// nothing another preview has on its way: a preview that told no news of its own — refused call, or none
    /// that told at all — waits on nothing, and the preview is resolved before anything waits so that one that is
    /// not there waits on nothing either. The calls a preview answers itself go through here; none answers
    /// another way.
    func answered<T>(_ id: Int64, _ ask: (Preview) async throws -> T) async throws -> T {
        let preview = try preview(id)
        do {
            let answer = try await ask(preview)
            await events.awaitSent(id)
            return answer
        } catch {
            await events.awaitSent(id)
            throw error
        }
    }

    /// Ends the preview under `id` and lets its texture go.
    func end(_ id: Int64) async throws {
        guard let ending = state.withLock({ $0.previews.removeValue(forKey: id) }) else { throw unknownPreview(id) }
        ending.close()
        await onMain { ending.release() }
    }

    /// The engine under `handle` has ended: its previews can draw nothing more.
    func engineEnded(_ handle: Int64) {
        for preview in held() where preview.engineHandle == handle { preview.engineEnded() }
    }

    /// Ends every preview at once. Called on the main thread, when the Flutter engine goes.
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
