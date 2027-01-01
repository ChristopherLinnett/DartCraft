import CoreVideo
import CraftBridge
import Foundation

/// One job the parent started: the way to stop it, its answer, and who hears of the system's hold on it. A value of its
/// own because no test can make the parent's `ExportJob`, whose initialiser is the parent's package's.
struct ParentJob: Sendable {
    /// Asks the parent's job to stop. Safe at any time, and from any thread.
    let cancel: @Sendable () -> Void
    /// The job's answer as the engine wrote it, or the parent's `CraftError` it failed with.
    let result: @Sendable () async throws -> String
    /// Tells the parent's controller that a task of the system holds the app for the job from here on, or that none does
    /// any longer.
    let systemHeld: @MainActor @Sendable (_ held: Bool) -> Void

    /// A job stopped by `cancel`, answering `result` and told of the system's hold on it through `systemHeld`.
    init(
        cancel: @escaping @Sendable () -> Void, result: @escaping @Sendable () async throws -> String,
        systemHeld: @escaping @MainActor @Sendable (_ held: Bool) -> Void
    ) {
        self.cancel = cancel
        self.result = result
        self.systemHeld = systemHeld
    }

    /// The parent's own job, whose engine's `background` is the controller that sees to it, where the door has it.
    init(_ job: ExportJob, background: BackgroundController?) {
        self.init(
            cancel: { job.cancel() }, result: { try await job.resultJSON },
            systemHeld: { held in
                if held { background?.systemHeld(job) } else { background?.systemHeldNoLonger(job) }
            })
    }
}

/// The parent's generic engine door: the six calls of a CraftBridge engine that carry any of its methods, and the two
/// of its preview into a pixel buffer, each over the types of the parent's core module and over nothing of a Craft
/// app's, and the four that carry JSON carry it as text, and the one that sends a request on a turn, and the one that
/// hands a listener the words of the engine's background tasks, and the one that starts a job a task of the system
/// holds, with the controller that takes the later words of such a hold. A Craft plugin hands its engine's methods over
/// here as they are, and `asBridgeEngine()` answers the engine the bridge calls.
///
/// This is a value, not a protocol the plugin's engine conforms to: a conformance of a type of the parent's to a
/// protocol of this package is a retroactive one, which the parent's own swift-format refuses.
public struct ParentEngineDoor: Sendable {
    /// Sends one request of the engine's method table with its parameters as JSON text, and answers the reply as the
    /// text the engine wrote.
    public typealias RequestCall = @Sendable (_ method: String, _ params: String) async throws -> String
    /// Sends one request as `RequestCall` does, waiting behind a long job of the engine's as `turn` says (the parent's
    /// `requestJSONWithTurn(_:params:turn:)`).
    public typealias RequestWithTurnCall =
        @Sendable (_ method: String, _ params: String, _ turn: PreviewTurn) async throws -> String
    /// Answers one line of an MCP transport with the line the engine replies with, or nil for none.
    public typealias McpCall = @Sendable (_ line: String) async throws -> String?
    /// Renders one frame as the request `params`, JSON text, asks, laid out as `format`.
    public typealias FrameCall = @Sendable (_ params: String, _ format: PixelFormat) async throws -> FrameBytes
    /// Starts the method `method` as a job, with its parameters as JSON text, that tells `progress` how far it has
    /// got.
    public typealias JobCall =
        @Sendable (_ method: String, _ params: String, _ progress: @escaping ProgressHandler) async throws
        -> ExportJob
    /// What the engine's start did about the files a killed export left behind.
    public typealias RecoveryCall = @Sendable () throws -> Recovery
    /// Ends the engine.
    public typealias ShutDownCall = @Sendable () async throws -> Void
    /// Attaches `buffer`, a 32-bit BGRA pixel buffer over an IOSurface, as the engine's preview target and draws into
    /// it, on the GPU, the frame of the request `params`, JSON text the engine reads as it is; answers once the GPU has
    /// written it, whether the buffer holds the frame. It takes its place behind a long job of the engine's as `turn`
    /// says (the parent's `previewShownJSON(params:into:turn:)`).
    public typealias BufferPreviewCall =
        @MainActor @Sendable (_ params: String, _ buffer: CVPixelBuffer, _ turn: PreviewTurn) async throws -> Presented
    /// Lets go of the buffer the engine previews into, in the turn `turn` says (the parent's `endPreview(turn:)`).
    public typealias EndPreviewCall = @MainActor @Sendable (_ turn: PreviewTurn) async throws -> Void
    /// Hands a listener each word of the engine's background tasks from now on, in place of the one handed so far.
    public typealias ListenCall = @Sendable (_ handler: TaskHandler?) async throws -> Void

    /// `JobCall`, answering the value a test can make.
    typealias ParentJobCall =
        @Sendable (_ method: String, _ params: String, _ progress: @escaping ProgressHandler) async throws
        -> ParentJob

    let request: RequestCall
    /// Sends one request on a turn its caller names, when the plugin handed it over.
    let requestWithTurn: RequestWithTurnCall?
    let mcp: McpCall
    let frame: FrameCall
    let job: ParentJobCall
    /// Starts a job a task of the system holds from its first moment, when the plugin handed over what such a job needs.
    let jobHeld: ParentJobCall?
    let recovery: RecoveryCall
    let shutDown: ShutDownCall
    /// The engine's preview into a pixel buffer, when the plugin handed over both of its calls.
    let gpuPreview: GpuPreview?
    let listenForTasks: ListenCall?

    /// A door made of the engine's six calls and, where the engine previews into a pixel buffer, the two of that
    /// preview, `previewInto` and its end, `endPreview`. A preview of an engine started with a GPU whose door has both
    /// starts on the GPU feed, which draws into its texture until its first present fails for anything but the frame
    /// and moves it to frames (`GpuFeed`); one started on the CPU, or whose door lacks either, draws the engine's
    /// frames. One made with no `listenForTasks`, as a plugin written before the door had it makes one, is of an engine
    /// that tells of no task.
    ///
    /// `jobHeld` starts a job as `job` does, held by a task of the system from its first moment (the parent's
    /// `jobJSONHeld(_:params:progress:)`), and `background` is the engine's controller, which every later word of a hold
    /// is told. The two are one offer: a door that lacks either is of an engine that takes no word of a hold, and
    /// starts every job with `job`.
    ///
    /// `requestWithTurn` sends a request on a turn, which a preview's request for a frame is asked with
    /// (`asPreviewingBridgeEngine()`). A door without it asks that one in order with `request`, so a frame asked for
    /// during a long job waits the job out with its request, and a stop or an end of the preview waits with it.
    public init(
        request: @escaping RequestCall, mcp: @escaping McpCall, frame: @escaping FrameCall, job: @escaping JobCall,
        recovery: @escaping RecoveryCall, shutDown: @escaping ShutDownCall, previewInto: BufferPreviewCall? = nil,
        endPreview: EndPreviewCall? = nil, listenForTasks: ListenCall? = nil, jobHeld: JobCall? = nil,
        background: BackgroundController? = nil, requestWithTurn: RequestWithTurnCall? = nil
    ) {
        let told = jobHeld == nil ? nil : background
        var held: ParentJobCall?
        if let jobHeld, let told {
            held = { try await ParentJob(jobHeld($0, $1, $2), background: told) }
        }
        self.init(
            request: request, mcp: mcp, frame: frame,
            parentJob: { try await ParentJob(job($0, $1, $2), background: told) }, recovery: recovery,
            shutDown: shutDown, previewInto: previewInto, endPreview: endPreview, listenForTasks: listenForTasks,
            parentJobHeld: held, requestWithTurn: requestWithTurn)
    }

    /// A door whose jobs are `ParentJob`s, which is what a test stands in for the parent's with.
    init(
        request: @escaping RequestCall, mcp: @escaping McpCall, frame: @escaping FrameCall,
        parentJob: @escaping ParentJobCall, recovery: @escaping RecoveryCall, shutDown: @escaping ShutDownCall,
        previewInto: BufferPreviewCall? = nil, endPreview: EndPreviewCall? = nil, listenForTasks: ListenCall? = nil,
        parentJobHeld: ParentJobCall? = nil, requestWithTurn: RequestWithTurnCall? = nil
    ) {
        self.request = request
        self.requestWithTurn = requestWithTurn
        self.mcp = mcp
        self.frame = frame
        self.job = parentJob
        self.jobHeld = parentJobHeld
        self.recovery = recovery
        self.shutDown = shutDown
        gpuPreview = previewInto.flatMap { present in endPreview.map { GpuPreview(present: present, end: $0) } }
        self.listenForTasks = listenForTasks
    }

    /// The engine as the bridge calls it, holding what the two sides differ in, once for every Craft plugin:
    ///
    /// - **JSON.** Parameters and replies cross as the text they are, and nothing here reads or writes JSON: the engine
    ///   reads the parameters and refuses text that is not JSON (a trailing comma among it) with
    ///   `CraftError.InvalidParams`, as it does for Kotlin, and its reply reaches Dart exactly as the engine wrote it,
    ///   as on Android. A line of the MCP transport is handed on as it is too.
    /// - **Frames.** The format and the bytes cross as they are: the frame's `Data` is the one the parent made, with
    ///   no copy of its pixels.
    /// - **A job.** Starts the parent's job with `progress` passed through, and awaits its answer. Cancelling the
    ///   task that awaits cancels the parent's job, and the call ends as that job does. One a task of the system holds
    ///   from its start is started with `jobHeld`, and each later word of the hold goes to the parent's `background`
    ///   (`SystemHold`), which decides what it changes: nothing here keeps what was said.
    /// - **Recovery,** field by field; **shutDown**, **mcp** and **listenForTasks** as they are, and a door with no
    ///   `listenForTasks` listens to nothing.
    /// - **The preview into a pixel buffer,** where the door has it, as the GPU feed of the engine's previews
    ///   (`GpuFeed`): the request crosses as the text it is, as a frame's does.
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

    /// The engine as `asBridgeEngine()` answers it, which also answers a preview's requests with the engine's own
    /// `previewRequestMethod`: what a Craft plugin's starter answers for an engine whose method table has one, so the
    /// plugin writes no request and the core passes the engine's on as it is.
    public func asPreviewingBridgeEngine() -> any BridgeEngine {
        asBridgeEngine(
            previewRequests: requestWithTurn.map(EnginePreviewRequests.init(askWithTurn:))
                ?? EnginePreviewRequests(ask: request))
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

    nonisolated func previewParams(
        source: Data, seconds: Double, width: Int, height: Int, turn: PreviewTurn
    ) async throws -> PreviewParams {
        try await requests.previewParams(source: source, seconds: seconds, width: width, height: height, turn: turn)
    }
}

/// The bridge's calls over a door, written once for both engines above: Swift has no delegation, and whether an engine
/// is previewable is whether its type conforms to `PreviewRequests`.
private protocol DoorCalls: BridgeEngine, GpuPreviewing {
    var door: ParentEngineDoor { get }
}

extension DoorCalls {
    var gpuPreview: GpuPreview? { door.gpuPreview }

    func request(_ method: String, params: String) async throws -> String {
        try await door.request(method, params)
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

    func listenForTasks(_ handler: TaskHandler?) async throws {
        try await door.listenForTasks?(handler)
    }

    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        try await job(method, params: params, hold: SystemHold(fromTheStart: false), progress: progress)
    }

    func job(
        _ method: String, params: String, hold: SystemHold, progress: @escaping ProgressHandler
    ) async throws -> String {
        let start = hold.fromTheStart ? door.jobHeld ?? door.job : door.job
        let job = try await start(method, params, progress)
        return try await withTaskCancellationHandler {
            await hold.listen(job.systemHeld)
            return try await job.result()
        } onCancel: {
            job.cancel()
        }
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        let frame = try await door.frame(params, format.parentFormat)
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
