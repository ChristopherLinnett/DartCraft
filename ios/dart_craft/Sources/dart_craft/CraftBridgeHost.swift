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
/// in the same process are theirs.
///
/// A job's progress goes to Dart through the sender the host is given, and a frame's bytes into its memory; a test
/// watches both.
final class CraftBridgeHost: CraftBridgeApi, Sendable {
    private struct State {
        var engines: [Int64: (noun: String, engine: any BridgeEngine)] = [:]
        var detached = false
    }

    /// One count for the process, so a handle is never two engines' even across Flutter engines.
    private static let nextHandle = OSAllocatedUnfairLock(initialState: Int64(0))

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let defaultFolders: @Sendable () -> Folders
    private let encodeReply: @Sendable (String) -> Data
    private let memory: any FrameMemory
    private let jobs: HostJobs

    /// A host whose folders default to `defaultFolders`. `encodeReply` is how a reply's text becomes the bytes that
    /// cross; a test watches which thread it runs on. Its jobs report through `events`, and its frames are copied
    /// into `memory`.
    init(
        defaultFolders: @escaping @Sendable () -> Folders = { Folders.appDefault },
        encodeReply: @escaping @Sendable (String) -> Data = { Data($0.utf8) },
        events: JobEventSender = JobEventSender(),
        memory: any FrameMemory = CLibraryMemory()
    ) {
        self.defaultFolders = defaultFolders
        self.encodeReply = encodeReply
        self.memory = memory
        let state = self.state
        jobs = HostJobs(events: events) { handle in try Self.engine(handle, in: state) }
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
            let handle = Self.nextHandle.withLock { next -> Int64 in
                next += 1
                return next
            }
            let detached = self.state.withLock { held -> Bool in
                if !held.detached { held.engines[handle] = (noun, engine) }
                return held.detached
            }
            if detached {
                // The Flutter engine went while this start ran: nothing is left to call the engine, and nothing would
                // end it.
                try await engine.shutDown()
                throw PigeonError(
                    code: "not-started",
                    message: "the Flutter engine this engine was started for has detached", details: nil)
            }
            return handle
        }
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
    func request(handle: Int64, method: String, params: FlutterStandardTypedData) async throws
        -> FlutterStandardTypedData
    {
        let bytes = params.data
        let reply = try await bridged {
            try self.encodeReply(
                await self.engine(handle).request(method, params: String(decoding: bytes, as: UTF8.self)))
        }
        return FlutterStandardTypedData(bytes: reply)
    }

    func mcp(handle: Int64, line: FlutterStandardTypedData) async throws -> FlutterStandardTypedData? {
        let bytes = line.data
        let reply = try await bridged {
            try await self.engine(handle).mcp(String(decoding: bytes, as: UTF8.self)).map(self.encodeReply)
        }
        return reply.map { FlutterStandardTypedData(bytes: $0) }
    }

    func recovery(handle: Int64) async throws -> RecoveryMessage {
        try await bridged {
            let report = try self.engine(handle).recovery()
            func notes(_ notes: [EngineRecoveryNote]) -> [RecoveryNoteMessage] {
                notes.map { RecoveryNoteMessage(path: $0.path, reason: $0.reason) }
            }
            return RecoveryMessage(
                removed: report.removed, untouched: report.untouched, refused: notes(report.refused),
                failed: notes(report.failed), journal: report.journal)
        }
    }

    func shutDown(handle: Int64) async throws {
        try await bridged {
            // Taken out first, so a call made while the engine ends is refused as not started rather than waiting on an
            // engine that is going.
            let held = self.state.withLock { $0.engines.removeValue(forKey: handle) }
            guard let held else { throw Self.notStarted(handle) }
            self.jobs.engineEnded(handle)
            try await held.engine.shutDown()
        }
    }

    func reserveJob() async throws -> Int64 {
        try await bridged { self.jobs.reserve() }
    }

    func runJob(handle: Int64, job: Int64, method: String, params: FlutterStandardTypedData) async throws
        -> FlutterStandardTypedData
    {
        let bytes = params.data
        let reply = try await bridged {
            try self.encodeReply(
                await self.jobs.run(
                    handle: handle, job: job, method: method, params: String(decoding: bytes, as: UTF8.self)))
        }
        return FlutterStandardTypedData(bytes: reply)
    }

    func cancelJob(job: Int64) async throws {
        try await bridged { self.jobs.cancel(job) }
    }

    func listJobs() async throws -> [HeldJobMessage] {
        try await bridged { self.jobs.held() }
    }

    func forgetJob(job: Int64) async throws {
        try await bridged { self.jobs.forget(job) }
    }

    func awaitJob(job: Int64) async throws -> FlutterStandardTypedData {
        let reply = try await bridged { try self.encodeReply(await self.jobs.join(job)) }
        return FlutterStandardTypedData(bytes: reply)
    }

    func frame(handle: Int64, params: FlutterStandardTypedData, format: FrameFormatMessage) async throws
        -> FrameMessage
    {
        let bytes = params.data
        return try await bridged {
            let asked: EngineFrameFormat
            switch format {
            case .bgra8Premultiplied: asked = .bgra8Premultiplied
            case .png: asked = .png
            }
            return try await self.engine(handle).frame(params: String(decoding: bytes, as: UTF8.self), format: asked)
                .copied(to: self.memory, asked: asked) { !self.state.withLock { $0.detached } }
        }
    }

    /// Ends every engine this host started, and refuses new starts. Answers the task that does it, which a caller
    /// that wants the engines gone awaits; the Flutter engine's own thread never waits.
    @discardableResult
    func detach() -> Task<Void, Never> {
        let ending = state.withLock { held -> [any BridgeEngine] in
            held.detached = true
            defer { held.engines.removeAll() }
            return held.engines.values.map(\.engine)
        }
        return Task.detached {
            for engine in ending {
                // One engine that cannot end must not leave the others running; nothing is left to report a failure to,
                // since the Flutter engine this host answered is gone.
                try? await engine.shutDown()
            }
        }
    }

    private func engine(_ handle: Int64) throws -> any BridgeEngine {
        try Self.engine(handle, in: state)
    }

    private static func engine(_ handle: Int64, in state: OSAllocatedUnfairLock<State>) throws -> any BridgeEngine {
        guard let held = state.withLock({ $0.engines[handle] }) else { throw notStarted(handle) }
        return held.engine
    }

    private static func notStarted(_ handle: Int64) -> PigeonError {
        PigeonError(code: "not-started", message: "no engine is running under handle \(handle)", details: nil)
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
