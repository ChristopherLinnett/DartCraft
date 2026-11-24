import CraftBridge
import Foundation

/// One job the parent started: the way to stop it, and its answer. A value of its own because no test can make the
/// parent's `ExportJob`, whose initialiser is the parent's package's.
struct ParentJob: Sendable {
    /// Asks the parent's job to stop. Safe at any time, and from any thread.
    let cancel: @Sendable () -> Void
    /// The job's answer, or the parent's `CraftError` it failed with.
    let result: @Sendable () async throws -> JSONValue

    /// A job stopped by `cancel` and answering `result`.
    init(cancel: @escaping @Sendable () -> Void, result: @escaping @Sendable () async throws -> JSONValue) {
        self.cancel = cancel
        self.result = result
    }

    /// The parent's own job.
    init(_ job: ExportJob) {
        self.init(cancel: { job.cancel() }, result: { try await job.result })
    }
}

/// The parent's generic engine door: the six calls of a CraftBridge engine that carry any of its methods, each over
/// the types of the parent's core module and over nothing of a Craft app's. A Craft plugin hands its engine's six
/// methods over here as they are, and `asBridgeEngine()` answers the engine the bridge calls.
///
/// This is a value, not a protocol the plugin's engine conforms to: a conformance of a type of the parent's to a
/// protocol of this package is a retroactive one, which the parent's own swift-format refuses.
public struct ParentEngineDoor: Sendable {
    /// Sends one request of the engine's method table, and answers its reply.
    public typealias RequestCall = @Sendable (_ method: String, _ params: JSONValue) async throws -> JSONValue
    /// Answers one line of an MCP transport with the line the engine replies with, or nil for none.
    public typealias McpCall = @Sendable (_ line: String) async throws -> String?
    /// Renders one frame as the request `params` asks, laid out as `format`.
    public typealias FrameCall = @Sendable (_ params: JSONValue, _ format: PixelFormat) async throws -> FrameBytes
    /// Starts the method `method` as a job that tells `progress` how far it has got.
    public typealias JobCall =
        @Sendable (_ method: String, _ params: JSONValue, _ progress: @escaping ProgressHandler) async throws
        -> ExportJob
    /// What the engine's start did about the files a killed export left behind.
    public typealias RecoveryCall = @Sendable () throws -> Recovery
    /// Ends the engine.
    public typealias ShutDownCall = @Sendable () async throws -> Void

    /// `JobCall`, answering the value a test can make.
    typealias ParentJobCall =
        @Sendable (_ method: String, _ params: JSONValue, _ progress: @escaping ProgressHandler) async throws
        -> ParentJob

    let request: RequestCall
    let mcp: McpCall
    let frame: FrameCall
    let job: ParentJobCall
    let recovery: RecoveryCall
    let shutDown: ShutDownCall

    /// A door made of the engine's six calls.
    public init(
        request: @escaping RequestCall, mcp: @escaping McpCall, frame: @escaping FrameCall, job: @escaping JobCall,
        recovery: @escaping RecoveryCall, shutDown: @escaping ShutDownCall
    ) {
        self.init(
            request: request, mcp: mcp, frame: frame, parentJob: { try await ParentJob(job($0, $1, $2)) },
            recovery: recovery, shutDown: shutDown)
    }

    /// A door whose jobs are `ParentJob`s, which is what a test stands in for the parent's with.
    init(
        request: @escaping RequestCall, mcp: @escaping McpCall, frame: @escaping FrameCall,
        parentJob: @escaping ParentJobCall, recovery: @escaping RecoveryCall, shutDown: @escaping ShutDownCall
    ) {
        self.request = request
        self.mcp = mcp
        self.frame = frame
        self.job = parentJob
        self.recovery = recovery
        self.shutDown = shutDown
    }

    /// The engine as the bridge calls it, holding what the two sides differ in, once for every Craft plugin:
    ///
    /// - **JSON.** The bridge speaks JSON text and the parent `JSONValue`. Parameters are read with `JSONDecoder`, and
    ///   text that is not JSON is `CraftError.InvalidParams`, as the Kotlin engine answers it, with the door not
    ///   called. A reply is written with `JSONEncoder`, which keeps `null`, booleans, empty collections, nesting,
    ///   quotes, backslashes, line breaks and characters outside ASCII as they were.
    ///
    ///   So on iOS the reply of a call is the engine's values, written again, where on Android Dart is handed the
    ///   engine's own text; a line of the MCP transport is handed on as it is on both. A `JSONValue` holds every
    ///   number as a `Double` and an object as a `Dictionary`, so four things differ, each
    ///   until the parent's Swift engine has a door that carries JSON as text and this adapter passes it through:
    ///   - A whole number the engine wrote with a point (`2.0`) is written `2`, so Dart holds an `int` where Android
    ///     holds a `double`. A number of a reply is read as a `num`.
    ///   - The engine writes an object's keys sorted, and Android hands them on so. Here they come in an order that
    ///     changes with every process, so a reply is read by its keys.
    ///   - A whole number beyond 2 to the power 53 loses the digits a `Double` cannot hold and is written in exponent
    ///     form (`9.007199254740994e+15`), which Dart reads as a fraction.
    ///   - Apple's decoder also reads a trailing comma in parameters (`[1,]`), which the Kotlin engine refuses. Dart
    ///     writes none.
    /// - **Frames.** The format and the bytes cross as they are: the frame's `Data` is the one the parent made, with
    ///   no copy of its pixels.
    /// - **A job.** Starts the parent's job with `progress` passed through, and awaits its answer. Cancelling the
    ///   task that awaits cancels the parent's job, so the call throws `CraftError.Cancelled`.
    /// - **Recovery,** field by field; **shutDown** and **mcp** as they are.
    /// - **Errors.** Whatever the door throws is rethrown unchanged.
    public func asBridgeEngine() -> any BridgeEngine {
        DoorEngine(door: self)
    }

    /// The engine as `asBridgeEngine()` answers it, which also answers a preview's requests with `previewRequests`:
    /// what a Craft plugin's starter answers for an engine it previews, as Kotlin's
    /// `Engine.asBridgeEngine(previewRequests)` is, so a plugin forwards none of the engine's calls itself.
    public func asBridgeEngine(previewRequests: any PreviewRequests) -> any BridgeEngine {
        PreviewingDoorEngine(door: self, requests: previewRequests)
    }
}

extension EngineGpu {
    /// The parent's own name for the choice, for the parent's `start`.
    public var parentChoice: GpuChoice {
        switch self {
        case .preferred: .preferred
        case .cpuOnly: .cpuOnly
        }
    }
}

/// The door as a plain engine.
private struct DoorEngine: DoorCalls {
    let door: ParentEngineDoor
}

/// The door as an engine a preview can ask for its requests.
private struct PreviewingDoorEngine: DoorCalls, PreviewRequests {
    let door: ParentEngineDoor
    let requests: any PreviewRequests

    nonisolated func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams
    {
        try await requests.previewParams(source: source, seconds: seconds, width: width, height: height)
    }
}

/// The bridge's calls over a door, written once for both engines above: Swift has no delegation, and whether an engine
/// is previewable is whether its type conforms to `PreviewRequests`.
private protocol DoorCalls: BridgeEngine {
    var door: ParentEngineDoor { get }
}

extension DoorCalls {
    func request(_ method: String, params: String) async throws -> String {
        try text(of: try await door.request(method, try value(of: params)))
    }

    func mcp(_ line: String) async throws -> String? {
        try await door.mcp(line)
    }

    func recovery() throws -> EngineRecovery {
        let report = try door.recovery()
        func notes(_ notes: [RecoveryNote]) -> [EngineRecoveryNote] {
            notes.map { EngineRecoveryNote(path: $0.path, reason: $0.reason) }
        }
        return EngineRecovery(
            removed: report.removed, untouched: report.untouched, refused: notes(report.refused),
            failed: notes(report.failed), journal: report.journal)
    }

    func shutDown() async throws {
        try await door.shutDown()
    }

    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        let job = try await door.job(method, try value(of: params), progress)
        return try text(
            of: try await withTaskCancellationHandler {
                try await job.result()
            } onCancel: {
                job.cancel()
            })
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        let frame = try await door.frame(try value(of: params), format.parentFormat)
        return EngineFrame(
            width: Int(frame.width), height: Int(frame.height), format: EngineFrameFormat(frame.format),
            data: frame.data)
    }
}

extension EngineFrameFormat {
    /// The parent's name for the format. No `default`: a format added here does not compile until it has one.
    fileprivate var parentFormat: PixelFormat {
        switch self {
        case .png: .png
        case .rgba8Straight: .rgba8Straight
        case .bgra8Premultiplied: .bgra8Premultiplied
        }
    }

    /// The format the parent names `format`. No `default`: a format the parent adds does not compile until it is
    /// named here.
    fileprivate init(_ format: PixelFormat) {
        switch format {
        case .png: self = .png
        case .rgba8Straight: self = .rgba8Straight
        case .bgra8Premultiplied: self = .bgra8Premultiplied
        }
    }
}

/// The value a call's JSON text holds, or `CraftError.InvalidParams`, which is what the Kotlin engine answers for text
/// that is not JSON.
private func value(of text: String) throws -> JSONValue {
    do {
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    } catch {
        throw CraftError.InvalidParams(detail: "the parameters are not JSON")
    }
}

/// The JSON text of `value`. A number JSON cannot write (NaN, an infinity) cannot come from an engine's JSON, so it is
/// the engine door's own failure.
private func text(of value: JSONValue) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    do {
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    } catch {
        throw CraftError.Internal(detail: "the engine answered with a number JSON cannot write")
    }
}
