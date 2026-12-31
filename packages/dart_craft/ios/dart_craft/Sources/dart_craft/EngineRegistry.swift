import CraftBridge
import Foundation
import os

/// What the core needs of any Craft app's engine, and nothing more: the core names no Craft app. A Craft plugin hands
/// its engine's calls to a `ParentEngineDoor`, whose `asBridgeEngine()` is this.
///
/// Every call throws the parent's `CraftError`, or nothing: the bridge hands any other failure to Dart as an
/// internal one.
///
/// A member this protocol gains after its first four has an implementation of its own, in the extension below,
/// which refuses the call as the `unsupported` kind. So a plugin written before the member existed still builds
/// against a newer core, and Dart is told, by a typed error, what that plugin's engine does not do. Two refuse nothing:
/// `listenForTasks`, which is no call of Dart's but the bridge's own as an engine starts, listens to nothing, and the
/// job with a `SystemHold` runs the job without it.
public protocol BridgeEngine: Sendable {
    /// Runs `method` with `params`, both the engine's JSON text, and answers its JSON text.
    func request(_ method: String, params: String) async throws -> String

    /// Hands the engine one line of an MCP transport; answers the line it replies with, or nil for none.
    func mcp(_ line: String) async throws -> String?

    /// What the engine's start did about the files a killed export left behind.
    func recovery() throws -> EngineRecovery

    /// Ends the engine: every later call of it fails. A failure says the engine did not end cleanly, and it has ended
    /// all the same: the bridge has let go of it and never calls it again, so it gives up what it holds either way, as
    /// the parent's engine does.
    func shutDown() async throws

    /// Runs `method` with `params` as a call that reports how far it has got, as an export does, and answers the
    /// engine's JSON text when it ends. `progress` is told on the engine's own thread, so it returns at once.
    ///
    /// Cancelling the task that awaits this stops the work in the engine, as cancelling the task that awaits the
    /// parent's `ExportJob.result` does, and the call then throws `CraftError.Cancelled`, or what the engine had failed
    /// the work with. The job ends with whatever the call ends with: an answer it had when the cancel came is thrown
    /// away by the call itself, or is the job's.
    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String

    /// Runs `method` as `job(_:params:progress:)` does, with what the app says of the system's hold on it in `hold`:
    /// whether a task of the system holds the app for the job from its start, and each later word. It is the call the
    /// bridge makes, and an engine whose jobs the system can hold, as the parent's `BackgroundController` knows them,
    /// answers it.
    func job(_ method: String, params: String, hold: SystemHold, progress: @escaping ProgressHandler) async throws
        -> String

    /// Renders one frame as `format`; `params` is the frame's request as the engine's JSON text. The bridge asks for
    /// premultiplied BGRA, for straight RGBA or for a PNG, and refuses an answer that is anything else.
    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame

    /// Hands `handler` each word of the engine's background tasks from now on, in place of the handler handed so far,
    /// as the parent's `listenForTasks` does: each task that lands, with its record, and the word that tasks may have
    /// landed untold. `handler` is told on the engine's own thread, between two calls, so it returns at once.
    func listenForTasks(_ handler: TaskHandler?) async throws
}

extension BridgeEngine {
    /// What an engine whose plugin gave it no jobs answers: the `unsupported` kind.
    public func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        throw notOffered("jobs")
    }

    /// What an engine whose plugin takes no word of the system's hold does: it runs the job, and nothing is told.
    public func job(
        _ method: String, params: String, hold: SystemHold, progress: @escaping ProgressHandler
    ) async throws -> String {
        try await job(method, params: params, progress: progress)
    }

    /// What an engine whose plugin gave it no frames answers: the `unsupported` kind.
    public func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        throw notOffered("frames")
    }

    /// What an engine whose plugin gave it no background tasks does: it tells of none. The bridge calls this once, as
    /// the engine starts, and Dart never does, so it refuses nothing, and the start goes on.
    public func listenForTasks(_ handler: TaskHandler?) async throws {}
}

/// What a frame is rendered as: the parent's own formats, which the core's module cannot name.
public enum EngineFrameFormat: Sendable, Equatable {
    /// One PNG file.
    case png
    /// Rows of pixels, four bytes each in the order red, green, blue, alpha, the colours not multiplied.
    case rgba8Straight
    /// Rows of pixels, four bytes each in the order blue, green, red, alpha, the colours multiplied by the alpha.
    case bgra8Premultiplied
}

/// One frame an engine rendered: its size in pixels, what its bytes are, and the bytes.
public struct EngineFrame: Sendable, Equatable {
    /// How many pixels wide the frame is.
    public var width: Int
    /// How many pixels high the frame is.
    public var height: Int
    /// What `data` holds.
    public var format: EngineFrameFormat
    /// The frame's bytes.
    public var data: Data

    /// A frame of `width` by `height` pixels whose bytes, `data`, are `format`.
    public init(width: Int, height: Int, format: EngineFrameFormat, data: Data) {
        self.width = width
        self.height = height
        self.format = format
        self.data = data
    }
}

/// One path an engine's start did not delete, and why.
public struct EngineRecoveryNote: Sendable, Equatable {
    /// The path, as text.
    public var path: String
    /// Why the start did not delete it.
    public var reason: String

    /// A note for `path`, left as it was for `reason`.
    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// What an engine's start did about the files a killed export left behind.
public struct EngineRecovery: Sendable, Equatable {
    /// Listed files the killed exports wrote, now deleted, then the folders they made for them.
    public var removed: [String]
    /// Listed files still as they were, and folders that hold something the export did not write.
    public var untouched: [String]
    /// Listed paths the start refused to touch, with why.
    public var refused: [EngineRecoveryNote]
    /// Listed files and folders that could not be deleted, with why.
    public var failed: [EngineRecoveryNote]
    /// What the start found about the journal files themselves.
    public var journal: [String]

    /// A report of what the start did.
    public init(
        removed: [String] = [], untouched: [String] = [], refused: [EngineRecoveryNote] = [],
        failed: [EngineRecoveryNote] = [], journal: [String] = []
    ) {
        self.removed = removed
        self.untouched = untouched
        self.refused = refused
        self.failed = failed
        self.journal = journal
    }
}

/// Whether an engine is asked to find a GPU when it starts.
public enum EngineGpu: Sendable {
    /// Ask the platform's backend for a device.
    case preferred
    /// Render on the CPU without asking.
    case cpuOnly
}

/// How a Craft app's engine starts: the one thing a Craft plugin tells the core about its engine. It starts the
/// engine in `folders` asking for a GPU as `gpu` says, and never blocks the thread it is awaited on.
public typealias EngineStarter = @Sendable (Folders, EngineGpu) async throws -> any BridgeEngine

/// The starters of the Craft apps' engines, keyed by the app's noun (`effects`), so each plugin registers its own
/// and two plugins never overwrite one another.
///
/// The registry belongs to the process, not to a Flutter engine: a plugin registers once for every Flutter engine
/// of the process, so a detach that took a starter away would take it from the others. Nothing ever removes one.
/// A lock guards the map, because plugins register on the platform thread and a call looks one up on another.
public enum EngineRegistry {
    private static let starters = OSAllocatedUnfairLock(initialState: [String: EngineStarter]())

    /// Registers `starter` for `noun`. Registering a noun again changes nothing, so a plugin may register on every
    /// attach; a starter holds no state, so the first is as good as any.
    public static func register(_ noun: String, _ starter: @escaping EngineStarter) {
        starters.withLock { held in
            if held[noun] == nil { held[noun] = starter }
        }
    }

    /// The starter registered for `noun`, or nil.
    static func starter(for noun: String) -> EngineStarter? {
        starters.withLock { $0[noun] }
    }
}
