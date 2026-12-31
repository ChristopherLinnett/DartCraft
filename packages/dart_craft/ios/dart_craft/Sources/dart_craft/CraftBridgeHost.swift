import CraftBridge
import Flutter
import Foundation
import os

/// The engines one Flutter engine started, and the bridge's answer to every call Dart makes of them.
///
/// Its methods are nonisolated and `async`, so they run on Swift's pool and never on the main thread, and none of
/// them blocks: an engine call is awaited, and the reply is encoded by the thread that resumes the body, not by the
/// engine's own. This class is kept apart from `DartCraftPlugin` on purpose: that one conforms to Flutter's plugin
/// protocol, which Swift isolates to the main actor, and a type conforming to it would carry that isolation into
/// every body.
///
/// A host ends the engines it started when it is `detach`ed, and no others: the engines of another Flutter engine
/// in the same process are theirs. An engine that has ended is remembered only as `EndedEngines` says: a second shut
/// down of it succeeds and its `recovery` answers, and every other call of its handle is refused as not started.
///
/// A job's progress goes to Dart through the sender the host is given, each word of an engine's background tasks
/// through its task sender, and a frame's bytes into its memory, whose block is its delivery's from the answer until
/// Dart takes it; a test watches all four. Its previews are a `PreviewHost`'s, which a host with no texture registry, as
/// a unit test's is, registers none of.
final class CraftBridgeHost: CraftBridgeApi, Sendable {
    private struct Held: Sendable {
        let noun: String
        let engine: any BridgeEngine
        /// Whether the engine was started with a GPU, which decides whether a preview of it may draw on one.
        let gpu: EngineGpu
        /// What the engine's `recovery` answered at its start, kept for after its end.
        let recovery: KeptRecovery
        /// The engine's end, which its GPU previews hold.
        let end = EngineEnd()
    }

    private struct State {
        var engines: [Int64: Held] = [:]
        var detached = false
        var ended = EndedEngines()
    }

    /// One count for the process, so a handle is never two engines' even across Flutter engines.
    private static let nextHandle = OSAllocatedUnfairLock(initialState: Int64(0))

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let defaultFolders: @Sendable () -> Folders
    private let encodeReply: @Sendable (String) -> Data
    private let memory: any FrameMemory
    private let jobs: HostJobs
    private let tasks: TaskEventSender
    private let previews: PreviewHost
    private let delivery: BlockDelivery

    /// A host whose folders default to `defaultFolders`. `encodeReply` is how a reply's text becomes the bytes that
    /// cross; a test watches which thread it runs on. Its jobs report through `events`, its engines' background tasks
    /// through `tasks`, its frames are copied into `memory`, its previews are made by `previews`, and the blocks on their
    /// way to Dart are held by `delivery`.
    init(
        defaultFolders: @escaping @Sendable () -> Folders = { Folders.appDefault },
        encodeReply: @escaping @Sendable (String) -> Data = { Data($0.utf8) },
        events: JobEventSender = JobEventSender(),
        tasks: TaskEventSender = TaskEventSender(),
        memory: any FrameMemory = CLibraryMemory(),
        previews: PreviewHost = PreviewHost(),
        delivery: BlockDelivery = .process
    ) {
        self.defaultFolders = defaultFolders
        self.encodeReply = encodeReply
        self.memory = memory
        self.tasks = tasks
        self.previews = previews
        self.delivery = delivery
        let state = self.state
        jobs = HostJobs(events: events) { handle in try Self.engine(handle, in: state) }
    }

    func beginSession() async throws -> BlockSessionMessage {
        try await bridged { self.delivery.begin() }
    }

    func appDefaultFolders() async throws -> FoldersMessage {
        FoldersMessage(self.defaultFolders())
    }

    func startEngine(noun: String, options: StartMessage) async throws -> Int64 {
        try await bridged {
            guard let starter = EngineRegistry.starter(for: noun) else {
                throw PigeonError(
                    code: "unknown-noun", message: "no Craft plugin registered an engine under \"\(noun)\"",
                    details: nil)
            }
            let folders = options.folders.map(Folders.init) ?? self.defaultFolders()
            let gpu: EngineGpu = options.gpu == .cpuOnly ? .cpuOnly : .preferred
            let engine = try await starter(folders, gpu)
            // The parent's report never changes, so it is read once, here: a shut down then asks nothing of an engine
            // but its end, and an engine that is failing or slow to answer cannot hold the end up.
            let started = Held(
                noun: noun, engine: engine, gpu: gpu, recovery: KeptRecovery { try engine.recovery() })
            let handle = Self.nextHandle.withLock { next -> Int64 in
                next += 1
                return next
            }
            // Listened to before Dart is told the handle, so no task Dart starts lands untold. An engine that refuses
            // the listener is no engine Dart is given: the start fails as it refused, and the engine is ended. A shut
            // down that fails has ended the engine all the same, and the refusal is what Dart is told.
            let tasks = self.tasks
            tasks.follow(handle)
            do {
                try await engine.listenForTasks { tasks.post(handle: handle, event: $0) }
            } catch {
                tasks.forget(handle)
                try? await engine.shutDown()
                throw error
            }
            let detached = self.state.withLock { held -> Bool in
                if !held.detached { held.engines[handle] = started }
                return held.detached
            }
            if detached {
                // The Flutter engine went while this start ran: nothing is left to call the engine, and nothing would
                // end it.
                tasks.forget(handle)
                try await engine.shutDown()
                throw PigeonError(
                    code: "not-started",
                    message: "the Flutter engine this engine was started for has detached", details: nil)
            }
            return handle
        }
    }

    func boundTaskWords(words: Int64, bytes: Int64) async throws {
        try await bridged { try self.tasks.bound(words: words, bytes: bytes) }
    }

    func runningEngines() async throws -> [RunningEngineMessage] {
        try await bridged {
            self.state.withLock { held in
                held.engines.sorted { $0.key < $1.key }.map {
                    RunningEngineMessage(handle: $0.key, noun: $0.value.noun)
                }
            }
        }
    }

    // Flutter's typed data is not `Sendable`, so what a body takes in and gives back is the bytes alone, and the typed
    // data is made and unmade outside it.
    func request(session: Int64, handle: Int64, method: String, params: FlutterStandardTypedData) async throws
        -> ReplyMessage
    {
        let bytes = params.data
        let reply = try await bridged {
            let reply = try self.replyOf(
                await self.engine(handle).request(method, params: String(decoding: bytes, as: UTF8.self)))
            try self.offer(reply.address, to: session, ended: replyEndedWords)
            return reply
        }
        return reply.message
    }

    func mcp(session: Int64, handle: Int64, line: FlutterStandardTypedData) async throws -> ReplyMessage? {
        let bytes = line.data
        let reply: Reply? = try await bridged {
            guard let text = try await self.engine(handle).mcp(String(decoding: bytes, as: UTF8.self)) else {
                return nil
            }
            let reply = try self.replyOf(text)
            try self.offer(reply.address, to: session, ended: replyEndedWords)
            return reply
        }
        return reply?.message
    }

    func recovery(session: Int64, handle: Int64) async throws -> RecoveryMessage {
        // The report leaves the body as its parts, since the block's message holds Flutter's typed data, which is not
        // `Sendable`.
        let (report, carried) = try await bridged { () throws -> (EngineRecovery, Reply?) in
            // The parent's engine answers `recovery` after its end, with what it answered at its start, so an engine
            // this host ended answers it from what the host kept.
            let (live, ended) = self.state.withLock { ($0.engines[handle]?.engine, $0.ended.recovery(of: handle)) }
            guard let report = try live?.recovery() ?? ended?.get() else { throw notStarted(handle) }
            let carried = try Self.message(of: report).refusedIfOver().carried(by: self.replyOf)
            if let carried { try self.offer(carried.address, to: session, ended: replyEndedWords) }
            return (report, carried)
        }
        guard let carried else { return Self.message(of: report) }
        return RecoveryMessage(
            removed: [], untouched: [], refused: [], failed: [], journal: [], carried: carried.message)
    }

    /// This report of an engine's, as the message it crosses in.
    static func message(of report: EngineRecovery) -> RecoveryMessage {
        func notes(_ notes: [EngineRecoveryNote]) -> [RecoveryNoteMessage] {
            notes.map { RecoveryNoteMessage(path: $0.path, reason: $0.reason) }
        }
        return RecoveryMessage(
            removed: report.removed, untouched: report.untouched, refused: notes(report.refused),
            failed: notes(report.failed), journal: report.journal)
    }

    func shutDown(handle: Int64) async throws {
        try await bridged {
            // Taken out first, so a call made while the engine ends is refused as not started rather than waiting on an
            // engine that is going, and in the same step its end, which its previews hold, is taken out and the engine is
            // remembered, so a second shut down always finds it in the one place or the other. Whichever call takes it
            // out is the one that ends it.
            let end = self.state.withLock { held -> Task<Void, any Error>? in
                guard let taken = held.engines.removeValue(forKey: handle) else { return nil }
                let engine = taken.engine
                taken.end.takeOut()
                let end = Task<Void, any Error> {
                    self.jobs.engineEnded(handle)
                    self.tasks.forget(handle)
                    self.previews.engineEnded(handle)
                    try await Self.ended(engine, taken.end).get()
                }
                held.ended.remember(handle, recovery: taken.recovery, end: end)
                return end
            }
            if let end { return try await end.value }
            // The parent's engine answers a second shut down with success once the engine has stopped, so an app that
            // starts another over the same folders after either call finds nothing of this one running. A handle the
            // bridge never started, or has forgotten, is refused.
            guard let first = self.state.withLock({ $0.ended.end(of: handle) }) else { throw notStarted(handle) }
            _ = await first.result
        }
    }

    func reserveJob() async throws -> Int64 {
        try await bridged { self.jobs.reserve() }
    }

    func runJob(
        session: Int64, handle: Int64, job: Int64, method: String, params: FlutterStandardTypedData, systemHeld: Bool
    ) async throws -> ReplyMessage {
        let bytes = params.data
        let reply = try await bridged {
            let reply = try self.replyOf(
                await self.jobs.run(
                    handle: handle, job: job, method: method, params: String(decoding: bytes, as: UTF8.self),
                    systemHeld: systemHeld))
            try self.offer(reply.address, to: session, ended: replyEndedWords)
            return reply
        }
        return reply.message
    }

    func cancelJob(job: Int64) async throws {
        try await bridged { self.jobs.cancel(job) }
    }

    func sayJobSystemHeld(job: Int64, held: Bool) async throws {
        try await bridged { await self.jobs.say(systemHeld: held, of: job) }
    }

    func listJobs() async throws -> [HeldJobMessage] {
        try await bridged { self.jobs.held() }
    }

    func forgetJob(job: Int64) async throws {
        try await bridged { self.jobs.forget(job) }
    }

    func awaitJob(session: Int64, job: Int64) async throws -> ReplyMessage {
        let reply = try await bridged {
            let reply = try self.replyOf(await self.jobs.join(job))
            try self.offer(reply.address, to: session, ended: replyEndedWords)
            return reply
        }
        return reply.message
    }

    func frame(session: Int64, handle: Int64, params: FlutterStandardTypedData, format: FrameFormatMessage)
        async throws -> FrameMessage
    {
        let bytes = params.data
        return try await bridged {
            let asked: EngineFrameFormat
            switch format {
            case .bgra8Premultiplied: asked = .bgra8Premultiplied
            case .rgba8Straight: asked = .rgba8Straight
            case .png: asked = .png
            }
            let frame = try await self.engine(handle).frame(
                params: String(decoding: bytes, as: UTF8.self), format: asked
            )
            .copied(to: self.memory, asked: asked) { !self.state.withLock { $0.detached } }
            try self.offer(frame.address, to: session, ended: frameEndedWords)
            return frame
        }
    }

    func createPreview(session: Int64, handle: Int64, size: PreviewSizeMessage) async throws -> PreviewMessage {
        try await bridged {
            let held = try Self.held(handle, in: self.state)
            return try await self.previews.create(
                asking: session, handle: handle, engine: held.engine, cpuOnly: held.gpu == .cpuOnly,
                asked: PixelSize(size), engineEnd: held.end)
        }
    }

    func showPreview(preview: Int64, token: Int64, source: FlutterStandardTypedData, seconds: Double) async throws
        -> PreviewAnswerMessage
    {
        let bytes = source.data
        return try await bridged {
            try await self.previews.answered(preview) {
                try await $0.show(token: token, source: bytes, seconds: seconds)
            }
        }
    }

    func playPreview(preview: Int64, token: Int64, source: FlutterStandardTypedData, play: PreviewPlayMessage)
        async throws -> PreviewStartMessage
    {
        let bytes = source.data
        return try await bridged {
            try await self.previews.answered(preview) { try await $0.play(token: token, source: bytes, how: play) }
        }
    }

    func awaitPlayEnd(preview: Int64, token: Int64) async throws {
        try await bridged { try await self.previews.answered(preview) { try await $0.playEnd(token: token) } }
    }

    func stopPlay(preview: Int64, token: Int64) async throws -> PreviewAnswerMessage {
        try await bridged { try await self.previews.answered(preview) { try await $0.stopPlay(token: token) } }
    }

    func stopPreview(preview: Int64, token: Int64) async throws -> PreviewAnswerMessage {
        try await bridged { try await self.previews.answered(preview) { try await $0.stop(token: token) } }
    }

    func shownPreview(preview: Int64) async throws -> PreviewAnswerMessage {
        try await bridged { try self.previews.preview(preview).newestShown() }
    }

    func sizePreview(preview: Int64, size: PreviewSizeMessage) async throws -> PreviewSizeMessage {
        try await bridged { try self.previews.preview(preview).resize(PixelSize(size)) }
    }

    func endPreview(preview: Int64) async throws {
        try await bridged { try await self.previews.end(preview) }
    }

    /// Ends every preview this host made, at once, and every engine it started, and refuses new starts; a second
    /// call finds nothing left to end. Answers the task that ends the engines, which a caller that wants them gone
    /// awaits; the Flutter engine's own thread, the main one, which this is called on, never waits for an engine.
    /// It gives no block back that an answer carried: the Flutter engine's Dart may be taking it at this moment, and
    /// its end, which comes after, gives back what it did not take.
    @discardableResult
    func detach() -> Task<Void, Never> {
        previews.detach()
        let ending = state.withLock { held -> [Held] in
            held.detached = true
            held.ended.clear()
            defer { held.engines.removeAll() }
            for handle in held.engines.keys { tasks.forget(handle) }
            for taken in held.engines.values { taken.end.takeOut() }
            return Array(held.engines.values)
        }
        return Task.detached {
            for taken in ending {
                // One engine that cannot end must not leave the others running; nothing is left to report a failure to,
                // since the Flutter engine this host answered is gone, but an end of a preview that answers as the
                // engine's end has it.
                _ = await Self.ended(taken.engine, taken.end)
            }
        }
    }

    /// `text`, an engine's reply or a job's result, as what crosses. A reply over `maxReplyBytes` is refused before
    /// any of it is copied, and one of more than `nativeReplyBytes` is copied into native memory, which this call
    /// gives back unless the answer is sent: the delivery takes the block over only then.
    private func replyOf(_ text: String) throws -> Reply {
        try text.refuseIfOver()
        if text.utf8.count > nativeReplyBytes {
            return try text.copied(to: memory) { !self.state.withLock { $0.detached } }
        }
        return .held(encodeReply(text))
    }

    /// Hands the block at `address`, which the answer of a call of `session` carries, to the delivery, which is the last
    /// thing done before the answer is sent. A block whose Dart has ended meanwhile is given back here, once, and the
    /// call is refused with `words`. An answer that carries no block has the address 0 and needs none of this.
    private func offer(_ address: Int64, to session: Int64, ended words: String) throws {
        guard let block = UnsafeMutableRawPointer(bitPattern: Int(address)) else { return }
        guard delivery.offer(session: session, block: address, memory: memory) else {
            memory.free(block)
            throw PigeonError(code: "not-started", message: words, details: nil)
        }
    }

    private func engine(_ handle: Int64) throws -> any BridgeEngine {
        try Self.engine(handle, in: state)
    }

    private static func engine(_ handle: Int64, in state: OSAllocatedUnfairLock<State>) throws -> any BridgeEngine {
        try held(handle, in: state).engine
    }

    /// Shuts `engine` down, gives `end` what the parent answered, and answers it.
    private static func ended(_ engine: any BridgeEngine, _ end: EngineEnd) async -> Result<Void, any Error> {
        let answered: Result<Void, any Error>
        do {
            try await engine.shutDown()
            answered = .success(())
        } catch {
            answered = .failure(error)
        }
        end.ended(answered)
        return answered
    }

    private static func held(_ handle: Int64, in state: OSAllocatedUnfairLock<State>) throws -> Held {
        guard let held = state.withLock({ $0.engines[handle] }) else { throw notStarted(handle) }
        return held
    }
}

/// Runs `body` and answers what it answers, with any failure as the `PigeonError` Dart reads.
private func bridged<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
    do {
        return try await body()
    } catch {
        throw crossing(error)
    }
}

extension Folders {
    fileprivate init(_ message: FoldersMessage) {
        self.init(
            container: message.container, bundle: message.bundle, config: message.config, cache: message.cache,
            models: message.models, staged: message.staged, plugins: message.plugins, fonts: message.fonts)
    }
}

extension FoldersMessage {
    init(_ folders: Folders) {
        self.init(
            container: folders.container, bundle: folders.bundle, config: folders.config, cache: folders.cache,
            models: folders.models, staged: folders.staged, plugins: folders.plugins, fonts: folders.fonts)
    }
}
