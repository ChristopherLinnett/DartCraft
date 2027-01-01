import CoreVideo
import CraftBridge
import Flutter
import Foundation
import IOSurface
import Testing

@testable import Runner
@testable import dart_craft

/// A value several threads share.
final class Shared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value

    init(_ value: Value) { held = value }

    var value: Value {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }

    @discardableResult func change<T>(_ work: (inout Value) -> T) -> T { lock.withLock { work(&held) } }
}

/// Flutter's texture registry, as a test watches it: what was registered, announced and let go, and whether each
/// call came on the main thread.
final class FakeTextures: PreviewTextures, @unchecked Sendable {
    let calls = Shared<[String]>([])
    let offMain = Shared(0)
    let registered = Shared<[Int64: any FlutterTexture]>([:])
    private let next = Shared<Int64>(40)

    private func called(_ what: String) {
        calls.change { $0.append(what) }
        if !Thread.isMainThread { offMain.change { $0 += 1 } }
    }

    func register(_ texture: any FlutterTexture) -> Int64 {
        let id = next.change { id -> Int64 in
            id += 1
            return id
        }
        called("register \(id)")
        registered.change { $0[id] = texture }
        return id
    }

    func frameAvailable(_ id: Int64) { called("available \(id)") }

    func unregister(_ id: Int64) {
        called("unregister \(id)")
        registered.change { $0[id] = nil }
    }

    /// The buffer Flutter would draw for `id` now, taken as Flutter takes it.
    func buffer(_ id: Int64) -> CVPixelBuffer? {
        registered.value[id]?.copyPixelBuffer()?.takeRetainedValue()
    }
}

/// The pools the previews ask for, as a test watches them: each size a pool was asked for, and a size whose pool is
/// made at another size instead, as CoreVideo makes it for a size it then refuses a buffer of.
final class WatchedPools: @unchecked Sendable {
    let asked = Shared<[PixelSize]>([])
    private let instead = Shared<[(of: PixelSize, made: PixelSize)]>([])

    /// Makes the pool of `size` as one of `made` pixels from now on.
    func make(_ size: PixelSize, as made: PixelSize) { instead.change { $0.append((size, made)) } }

    /// What the host makes its pools through.
    var pools: PoolMaker {
        { [self] size in
            asked.change { $0.append(size) }
            let made = instead.value.first { $0.of == size }?.made ?? size
            return corePools(made)
        }
    }
}

/// Work a test can hold back from beginning, as a busy device holds it back for a moment: each piece begins at once
/// until the test holds, and from then on waits until the test lets it go.
final class HeldBack<Work>: @unchecked Sendable {
    private let lock = NSLock()
    private var holding = false
    private var held: [Work] = []

    /// How many pieces wait for the test to let them go.
    var waiting: Int { lock.withLock { held.count } }

    /// Begins `work` through `begin` now, or keeps it until the test lets it go.
    func hand(_ work: Work, _ begin: (Work) -> Void) {
        let now = lock.withLock { () -> Bool in
            if holding { held.append(work) }
            return !holding
        }
        if now { begin(work) }
    }

    /// Holds back every piece that would begin from now on.
    func hold() { lock.withLock { holding = true } }

    /// Lets every piece held back begin through `begin`, and every later one at once.
    func release(_ begin: (Work) -> Void) {
        let due = lock.withLock { () -> [Work] in
            holding = false
            defer { held = [] }
            return held
        }
        for work in due { begin(work) }
    }
}

/// Where the previews' draws begin in a test: on a task of no actor's, as on a device, or held back from beginning
/// until the test lets them.
final class HeldDraws: @unchecked Sendable {
    private let draws = HeldBack<@Sendable () async -> Void>()

    /// How many draws were begun, and how many of them ended: a test waits for the two counts to agree before it says
    /// a draw did nothing, so a draw that is merely slow cannot slip past a count check while it is still in flight.
    let started = Shared(0)

    /// How many have ended, with nothing left to draw: what a test waits for before it says a draw did nothing.
    let ended = Shared(0)

    /// What the host begins its draws through.
    var begin: PreviewDraws {
        { [self] work in
            started.change { $0 += 1 }
            let draw: @Sendable () async -> Void = { [ended] in
                await work()
                ended.change { $0 += 1 }
            }
            draws.hand(draw, detachedDraws)
        }
    }

    /// Holds back every draw that would begin from now on.
    func hold() { draws.hold() }

    /// Lets every draw held back begin, and every later one at once.
    func release() { draws.release(detachedDraws) }
}

/// The executor a call's task prefers in a test: each step of the task runs at once on a thread of the test's own
/// until the test holds the executor, and from then on waits until the test lets it go, as a busy device holds a
/// task back for a moment between the answer it was given and what it does with it.
@available(iOS 18, *)
final class HeldExecutor: TaskExecutor, @unchecked Sendable {
    private let begun = Shared(0)
    private let ended = Shared(0)
    private let steps = HeldBack<UnownedJob>()

    /// Whether the task has run a step, and no step of it runs or waits here now: the task waits on something outside
    /// the executor.
    var idle: Bool { ended.value > 0 && waiting == 0 && begun.value == ended.value }

    /// How many steps wait for the test to let them go.
    var waiting: Int { steps.waiting }

    func enqueue(_ job: consuming ExecutorJob) { steps.hand(UnownedJob(job), run) }

    /// Holds back every step that would run from now on.
    func hold() { steps.hold() }

    /// Lets every step held back run, and every later one at once.
    func release() { steps.release(run) }

    private func run(_ job: UnownedJob) {
        begun.change { $0 += 1 }
        DispatchQueue.global().async { [self] in
            job.runSynchronously(on: asUnownedTaskExecutor())
            ended.change { $0 += 1 }
        }
    }
}

/// A call in a task of its own, which a test goes on from once the call waits: the call runs on a `HeldExecutor`, at
/// once up to its first wait. A show or a stop waits only once the preview has taken it in, so it has reached the
/// preview by then. Whatever wakes the call wakes it on that executor in the step that does so, so a call idle there
/// and unfinished has been given no answer.
@available(iOS 18, *)
final class WaitingCall<Value: Sendable>: Sendable {
    let task: Task<Value, any Error>
    private let executor: HeldExecutor
    private let finished: Shared<Bool>

    init(_ call: @escaping @Sendable () async throws -> Value) {
        let (executor, finished) = (HeldExecutor(), Shared(false))
        self.executor = executor
        self.finished = finished
        task = Task(executorPreference: executor) {
            defer { finished.value = true }
            return try await call()
        }
    }

    /// Whether the call has its answer.
    var answered: Bool { finished.value }

    /// Whether the call waits, with no answer given. The executor is read first: a step that ends between the two
    /// readings has finished the call by the second.
    var waits: Bool { executor.idle && !finished.value }
}

/// Pacers the test ticks by hand.
final class ManualPacers: PreviewPacers, @unchecked Sendable {
    final class Started: PreviewPacer, @unchecked Sendable {
        let onVsync: @Sendable (Int64) -> Bool
        let stopped = Shared(false)
        init(_ onVsync: @escaping @Sendable (Int64) -> Bool) { self.onVsync = onVsync }
        func stop() { stopped.value = true }
    }

    let started = Shared<[Started]>([])

    func start(_ onVsync: @escaping @Sendable (Int64) -> Bool) -> any PreviewPacer {
        let pacer = Started(onVsync)
        started.change { $0.append(pacer) }
        return pacer
    }

    /// Tells the newest pacer of a vsync at `micros`, and answers whether it wants the next.
    @discardableResult func vsync(_ micros: Int64) -> Bool {
        guard let newest = started.value.last else { preconditionFailure("no pacer was started") }
        return newest.onVsync(micros)
    }
}

/// The display link's own pacers, each kept by a weak reference, so that a test sees whether one outlives its play.
final class WatchedPacers: PreviewPacers, @unchecked Sendable {
    let made = Shared<[Weak]>([])

    func start(_ onVsync: @escaping @Sendable (Int64) -> Bool) -> any PreviewPacer {
        let pacer = DisplayLinkPacers().start(onVsync)
        made.change { $0.append(Weak(pacer as AnyObject)) }
        return pacer
    }
}

/// A reference that does not keep its object.
final class Weak: @unchecked Sendable {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
}

/// The main thread as the previews use it: work with no delay runs on the app's own main queue, and work for
/// later waits until the test moves the time on.
final class HeldMain: @unchecked Sendable {
    private let later = Shared<[(due: Int64, work: @Sendable () -> Void)]>([])
    private let now = Shared<Int64>(0)
    let delays = Shared<[Int64]>([])
    /// How many posts asked for no delay: while the main queue is held, a send asked for shows here and nowhere else.
    let posted = Shared(0)

    var post: MainThread {
        { [self] delay, work in
            if delay == 0 {
                posted.change { $0 += 1 }
                DispatchQueue.main.async(execute: work)
            } else {
                delays.change { $0.append(delay) }
                later.change { $0.append((now.value + delay, work)) }
            }
        }
    }

    /// Moves the time on by `millis` and runs what has come due on the main queue.
    func advance(_ millis: Int64) async {
        let time = now.change { now -> Int64 in
            now += millis
            return now
        }
        let due = later.change { later -> [@Sendable () -> Void] in
            let due = later.filter { $0.due <= time }.map(\.work)
            later.removeAll { $0.due <= time }
            return due
        }
        await MainActor.run {
            for work in due { work() }
        }
    }

    /// Waits until everything posted with no delay so far has run.
    func settle() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }
}

/// A place a test holds a task at: the task says it has arrived, and waits to be let through.
final class Gate: @unchecked Sendable {
    private let arrived = Answer<Void>()
    private let opened = Answer<Void>()

    func pass() async {
        arrived.give(.success(()))
        try? await opened.value()
    }

    func arrival() async { try? await arrived.value() }
    func open() { opened.give(.success(())) }
}

/// The stand-in engine, which a test can hold while it builds a frame's request or renders the frame, whose every frame
/// it counts, and which keeps the time of each request.
final class WatchedEngine: BridgeEngine, PreviewRequests, @unchecked Sendable {
    let inner = StandInEngine()
    let gate = Shared<Gate?>(nil)
    let requestGate = Shared<Gate?>(nil)
    let frames = Shared(0)
    let requests = Shared(0)
    let times = Shared<[Double]>([])

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        frames.change { $0 += 1 }
        let made = try await inner.frame(params: params, format: format)
        await gate.value?.pass()
        return made
    }

    func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams {
        requests.change { $0 += 1 }
        times.change { $0.append(seconds) }
        let built = try await inner.previewParams(source: source, seconds: seconds, width: width, height: height)
        await requestGate.value?.pass()
        return built
    }
}

/// An engine whose preview answers are the test's own.
struct ScriptedEngine: BridgeEngine, PreviewRequests {
    var params = PreviewParams(params: "{}", contentWidth: 2, contentHeight: 2)
    var picture = EngineFrame(width: 2, height: 2, format: .bgra8Premultiplied, data: Data(count: 16))
    /// Held at when set: a frame the engine has begun and not answered, until the test lets it through.
    var rendering: Gate?
    /// What building a preview's request is refused with, when a test set it.
    var refusal: CraftError?
    /// Held at when set: a request the engine has built and not answered, until the test lets it through.
    var building: Gate?
    /// What a request is built as from now on, in place of `params`, when a test set it.
    var sized: Shared<PreviewParams>?

    func request(_ method: String, params: String) async throws -> String { "{}" }
    func mcp(_ line: String) async throws -> String? { nil }
    func recovery() throws -> EngineRecovery { EngineRecovery() }
    func shutDown() async throws {}
    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        await rendering?.pass()
        return picture
    }
    func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams {
        if let refusal { throw refusal }
        await building?.pass()
        return sized?.value ?? params
    }
}

/// An engine as a plugin with no preview wrote it.
struct NoPreviewEngine: BridgeEngine {
    func request(_ method: String, params: String) async throws -> String { "{}" }
    func mcp(_ line: String) async throws -> String? { nil }
    func recovery() throws -> EngineRecovery { EngineRecovery() }
    func shutDown() async throws {}
    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        EngineFrame(width: 1, height: 1, format: format, data: Data(count: 4))
    }
}

/// What a pixel buffer holds: its size, and its pixels as blue, green, red and alpha.
struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]
    private let stride: Int

    init(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        stride = CVPixelBufferGetBytesPerRow(buffer)
        bytes = [UInt8](UnsafeRawBufferPointer(start: CVPixelBufferGetBaseAddress(buffer), count: stride * height))
    }

    subscript(x: Int, y: Int) -> [UInt8] { Array(bytes[(y * stride + x * 4)..<(y * stride + x * 4 + 4)]) }

    /// The time the stand-in's top rows say at `x`, `y`, in seconds.
    func seconds(x: Int, y: Int) -> Double {
        let pixel = self[x, y]
        return Double((Int(pixel[1]) << 8) | Int(pixel[2])) / 1000
    }
}

/// The parent's preview into a pixel buffer as a test stands in for it, through the two calls a door is handed, with
/// the parent's one preview target: a present attaches its buffer, waits at `holding` where a test set a gate, and is
/// refused as the parent refuses one when the target was let go meanwhile; an end lets the target go. It paints
/// `colour` into a buffer it draws, answers each present as the test queued in `answers` and each end as queued in
/// `endFailures`, drawing and succeeding when nothing is queued, and writes what happened, in order, into `events`.
final class StandInBufferPreview: @unchecked Sendable {
    /// What a drawn buffer holds in every pixel, as blue, green, red and alpha.
    static let colour: [UInt8] = [0x10, 0x20, 0x30, 0xff]

    /// Each present's request and the surface it drew into, holding no buffer, so the pool can hand each out again.
    let presents = Shared<[(params: String, surface: IOSurfaceID?)]>([])
    let ends = Shared(0)
    let answers = Shared<[Result<Presented, CraftError>]>([])
    let endFailures = Shared<[CraftError]>([])
    let holding = Shared<Gate?>(nil)
    /// Where an end waits, once it has been asked and before it lets the target go, when a test set a gate.
    let endHolding = Shared<Gate?>(nil)
    /// Where a frame the engine renders waits, once asked, when a test set a gate.
    let frameHolding = Shared<Gate?>(nil)
    /// How many frames the engine was asked for, which a preview it draws into never asks.
    let frames = Shared(0)
    /// The turn each present and end was asked in, and each request where the engine answers them, in order.
    let turns = Shared<[PreviewTurn]>([])
    /// How many calls a long job refused as busy.
    let refusedBusy = Shared(0)
    /// Set while the engine runs a long job (`duringJob`), and given as the job ends.
    private let job = Shared<Answer<Void>?>(nil)
    /// What the engine's own end is refused with, when a test set it.
    let shutDownFailure = Shared<CraftError?>(nil)
    /// Where the engine's own end waits, once it has been asked, when a test set a gate.
    let shutDownHolding = Shared<Gate?>(nil)
    let events = Shared<[String]>([])
    private let target = Shared<CVPixelBuffer?>(nil)

    /// Runs `body` while the engine runs a long job, which ends as `body` does, or by itself ten seconds on, so that a
    /// call of `body` that waits it out fails the test rather than hold it for good.
    func duringJob<T>(_ body: () async throws -> T) async throws -> T {
        let running = Answer<Void>()
        job.value = running
        let ending = Task { [job] in
            try? await Task.sleep(for: .seconds(10))
            job.value = nil
            running.give(.success(()))
        }
        defer { ending.cancel() }
        let answer = try await body()
        #expect(job.value != nil, "a call waited for the job's end")
        ending.cancel()
        await ending.value
        return answer
    }

    /// The turn a call took: a long job refuses one that does not wait for it a moment later, as at its next report,
    /// and holds one that does until it has ended.
    private func take(_ turn: PreviewTurn) async throws {
        turns.change { $0.append(turn) }
        guard let running = job.value else { return }
        if turn == .inOrder { return try await running.value() }
        try await Task.sleep(for: .milliseconds(2))
        refusedBusy.change { $0 += 1 }
        throw CraftError.Busy(detail: "export")
    }

    var present: ParentEngineDoor.BufferPreviewCall {
        { [self] params, buffer, turn in
            try await take(turn)
            presents.change { $0.append((params, Self.surface(of: buffer))) }
            target.value = buffer
            events.change { $0.append("attach") }
            await holding.value?.pass()
            guard let held = target.value, held === buffer else {
                events.change { $0.append("refused") }
                throw CraftError.Gpu(detail: "no surface")
            }
            let answer: Result<Presented, CraftError> = answers.change {
                $0.isEmpty ? .success(.shown) : $0.removeFirst()
            }
            if case .success(.shown) = answer { Self.paint(buffer) }
            events.change { $0.append("presented") }
            return try answer.get()
        }
    }

    var end: ParentEngineDoor.EndPreviewCall {
        { [self] turn in
            try await take(turn)
            ends.change { $0 += 1 }
            await endHolding.value?.pass()
            events.change { $0.append("end") }
            if let failure = endFailures.change({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
            target.value = nil
        }
    }

    /// An engine whose door is handed this preview's calls, as `previewInto` and `endPreview` say, whose frame is two
    /// by two transparent pixels, and whose preview's requests `requests` answers, or, where a test gives none, the
    /// engine itself, on the turn each is asked on.
    func engine(requests: (any PreviewRequests)?, previewInto: Bool = true, endPreview: Bool = true) -> any BridgeEngine
    {
        let unexpected = CraftError.Internal(detail: "a call the test did not expect")
        let door = ParentEngineDoor(
            request: { _, _ in throw unexpected }, mcp: { _ in throw unexpected },
            frame: { [frameHolding, frames] _, _ in
                frames.change { $0 += 1 }
                await frameHolding.value?.pass()
                return FrameBytes(width: 2, height: 2, format: .bgra8Premultiplied, data: Data(count: 16))
            },
            job: { _, _, _ in throw unexpected }, recovery: { throw unexpected },
            shutDown: { [shutDownFailure, shutDownHolding] in
                await shutDownHolding.value?.pass()
                if let failure = shutDownFailure.value { throw failure }
            },
            previewInto: previewInto ? present : nil, endPreview: endPreview ? end : nil,
            requestWithTurn: { [self] _, _, turn in
                try await take(turn)
                return #"{"requestText":"{}","contentWidth":2,"contentHeight":2}"#
            })
        return requests.map(door.asBridgeEngine(previewRequests:)) ?? door.asPreviewingBridgeEngine()
    }

    /// The id of the IOSurface under `buffer`, if it has one.
    static func surface(of buffer: CVPixelBuffer) -> IOSurfaceID? {
        CVPixelBufferGetIOSurface(buffer).map { IOSurfaceGetID($0.takeUnretainedValue()) }
    }

    private static func paint(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<CVPixelBufferGetHeight(buffer) {
            for column in 0..<CVPixelBufferGetWidth(buffer) {
                (base + row * stride + column * 4).copyMemory(from: colour, byteCount: 4)
            }
        }
    }
}
