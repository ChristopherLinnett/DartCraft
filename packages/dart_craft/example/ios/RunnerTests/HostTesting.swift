import CraftBridge
import Flutter
import Foundation

@testable import Runner
@testable import dart_craft

/// What every test of the bridge's native side starts from: a host with the stand-in engine, called as Pigeon's
/// generated code calls it.
protocol HostTesting {}

extension HostTesting {
    var options: StartMessage { StartMessage(folders: nil, gpu: .preferred) }

    func host(
        events: JobEventSender = JobEventSender(), tasks: TaskEventSender = TaskEventSender(),
        memory: any FrameMemory = CLibraryMemory(), delivery: BlockDelivery = begunDelivery(),
        encode: @escaping @Sendable (String) -> Data = { Data($0.utf8) },
        defaultFolders: @escaping @Sendable () -> Folders = { .appDefault }
    ) -> CraftBridgeHost {
        StandInEngine.register()
        return CraftBridgeHost(
            defaultFolders: defaultFolders, encodeReply: encode, events: events, tasks: tasks, memory: memory,
            delivery: delivery)
    }

    func json(_ text: String) -> FlutterStandardTypedData {
        FlutterStandardTypedData(bytes: Data(text.utf8))
    }

    /// The bytes of `reply`, from the message or from the memory it names, whichever it crossed as. A block read
    /// here is one the host allocated from the C library, which nothing frees in a test.
    func bytes(_ reply: ReplyMessage) -> Data {
        if let held = reply.bytes { return held.data }
        guard let block = UnsafeRawPointer(bitPattern: Int(reply.address)) else { return Data() }
        return Data(bytes: block, count: Int(reply.byteLength))
    }

    func text(_ reply: ReplyMessage) -> String {
        String(decoding: bytes(reply), as: UTF8.self)
    }

    func failure(_ body: () async throws -> Void) async -> PigeonError? {
        do { try await body() } catch { return error as? PigeonError }
        return nil
    }
}

extension CraftBridgeHost {
    /// Runs a job as Dart starts one that no task of the system holds.
    func runJob(session: Int64, handle: Int64, job: Int64, method: String, params: FlutterStandardTypedData)
        async throws -> ReplyMessage
    {
        try await runJob(
            session: session, handle: handle, job: job, method: method, params: params, systemHeld: false)
    }
}

/// An engine as a plugin wrote it before the bridge had jobs or frames: the protocol's first four members, and
/// nothing since.
final class FirstFourOnly: BridgeEngine {
    private let inner = StandInEngine()

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
}

/// Something a test says once: whoever waits for it goes on when it is said, or at once if it has been.
final class Word: @unchecked Sendable {
    private let lock = NSLock()
    private var said = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func say() {
        let woken = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            said = true
            defer { waiting = [] }
            return waiting
        }
        for waiter in woken { waiter.resume() }
    }

    func heard() async {
        await withCheckedContinuation { waiter in
            let already = lock.withLock { () -> Bool in
                if !said { waiting.append(waiter) }
                return said
            }
            if already { waiter.resume() }
        }
    }
}

/// A task executor that runs its jobs one at a time, in the order they come. Swift's own pool starts a task whenever
/// a thread is free, which a test cannot see. A task started here runs on this one queue, and so does every
/// nonisolated function it calls, so it has run up to its first suspension once a job queued after it has run.
@available(iOS 18.0, *)
final class InTurn: TaskExecutor {
    private let queue = DispatchQueue(label: "in-turn")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }

    /// Starts `operation` here, and answers its task once the task has run up to its first suspension.
    func started<Success: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Success
    ) async -> Task<Success, any Error> {
        let task = Task(executorPreference: self) {
            // The task holds its executor until it has its answer, whatever holds this one meanwhile.
            let answer = try await operation()
            withExtendedLifetime(self) {}
            return answer
        }
        let turn = Word()
        queue.async { turn.say() }
        await turn.heard()
        return task
    }
}

/// An engine whose job, and whose frame, wait for a word of the test's before they go on, whatever was cancelled
/// meanwhile, and say when they have been reached. Every other call is the stand-in's, but for the shutdown, which
/// it does not obey: it stands for an engine that lives on, long enough to answer, after its Flutter engine went.
final class OnAWord: BridgeEngine, @unchecked Sendable {
    /// The job that answers when the word is said.
    static let answers = "on-a-word"
    /// The job that fails, with `failure`, when the word is said.
    static let fails = "fails-on-a-word"
    /// What the job that fails is failed with.
    static let failure = CraftError.Io(detail: "the disk is full")

    private let inner = StandInEngine()
    private let lock = NSLock()
    private var reached = Word()
    private var word = Word()
    private var progress: ProgressHandler?

    /// New words for the next call, and the pair of them: the first is said when the call is reached, the second is
    /// the test's to say.
    func next() -> (reached: Word, word: Word) {
        lock.withLock {
            reached = Word()
            word = Word()
            return (reached, word)
        }
    }

    /// What the last job was given to report with.
    var lastProgress: ProgressHandler? { lock.withLock { progress } }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws {}

    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        guard method == Self.answers || method == Self.fails else {
            return try await inner.job(method, params: params, progress: progress)
        }
        let (reached, word) = lock.withLock { () -> (Word, Word) in
            self.progress = progress
            return (self.reached, self.word)
        }
        reached.say()
        await word.heard()
        if method == Self.fails { throw Self.failure }
        // As the parent's call does: it reads the cancel once more as the work ends, and throws away the answer
        // it has by then. The engine's own failure stands above, thrown before this.
        if Task.isCancelled { throw CraftError.Cancelled }
        return #"{"finished":true}"#
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        let (reached, word) = lock.withLock { (self.reached, self.word) }
        reached.say()
        await word.heard()
        return try await inner.frame(params: params, format: format)
    }
}

/// An engine whose call answers its finished work after a cancel was read, as a call that keeps its
/// answer rather than reading the cancel again does: what reaches the bridge is a success after the
/// cancel, and neither host nor bridge is to choose between it and the cancel. Every other call is
/// the stand-in's.
final class KeepsItsAnswer: BridgeEngine, @unchecked Sendable {
    /// Said when the call is reached, before it waits for the test's word to answer with.
    let reached = Word()
    /// Said by the test: the call answers its finished work when it is.
    let word = Word()

    private let inner = StandInEngine()

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws {}
    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        reached.say()
        await word.heard()
        // No look for a cancel on the way out: the work this call finished is its answer, whatever
        // was cancelled while it did.
        return #"{"finished":true}"#
    }
}

/// What several threads recorded, in the order they did.
final class Recorded: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Bool] = []
    func add(_ value: Bool) { lock.withLock { seen.append(value) } }
    var values: [Bool] { lock.withLock { seen } }
}

/// A sink that keeps the events of its type it is sent, whether each send came on the main thread, and the code and
/// message of each error it is sent.
final class RecordingSink<Event>: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [Event] = []
    private var refusals: [(code: String, message: String?)] = []
    private var mainThread: [Bool] = []
    private var waiting: [(what: @Sendable ([Event]) -> Bool, met: Word)] = []

    /// The sink the sender is handed.
    var sink: PigeonEventSink<Event> {
        PigeonEventSink { event in
            if let refusal = event as? FlutterError {
                self.lock.withLock { self.refusals.append((refusal.code, refusal.message)) }
                return
            }
            guard let event = event as? Event else { return }
            let met = self.lock.withLock { () -> [Word] in
                self.heard.append(event)
                self.mainThread.append(Thread.isMainThread)
                let met = self.waiting.filter { $0.what(self.heard) }.map(\.met)
                self.waiting.removeAll { $0.what(self.heard) }
                return met
            }
            for word in met { word.say() }
        }
    }

    var events: [Event] { lock.withLock { heard } }
    var errors: [(code: String, message: String?)] { lock.withLock { refusals } }
    var onMain: [Bool] { lock.withLock { mainThread } }

    /// Waits until what the sink has heard so far satisfies `what`: it is asked as the events come.
    func awaitEvents(_ what: @escaping @Sendable ([Event]) -> Bool) async {
        let met = Word()
        let already = lock.withLock { () -> Bool in
            if what(heard) { return true }
            waiting.append((what, met))
            return false
        }
        if !already { await met.heard() }
    }
}

/// A main thread and a clock the test moves by hand: what is posted runs when the test's time reaches it.
final class ManualMain: @unchecked Sendable {
    private let lock = NSLock()
    private var posted: [(due: Int64, work: @Sendable () -> Void)] = []
    private var time: Int64 = 0
    private var asked: [Int64] = []
    private let firstPost = Word()

    /// The time, in milliseconds.
    var now: Int64 { lock.withLock { time } }

    /// The delay each post asked for, in the order they were posted.
    var delays: [Int64] { lock.withLock { asked } }

    func post(_ delay: Int64, _ work: @escaping @Sendable () -> Void) {
        let first = lock.withLock { () -> Bool in
            asked.append(delay)
            posted.append((time + delay, work))
            return asked.count == 1
        }
        if first { firstPost.say() }
    }

    /// Waits until something has been posted, from whatever thread posts it.
    func awaitFirstPost() async { await firstPost.heard() }

    /// Moves the time on by `millis` and runs what has come due, in the order it was posted.
    func advance(_ millis: Int64 = 0) {
        let due = lock.withLock { () -> [@Sendable () -> Void] in
            time += millis
            let ready = posted.filter { $0.due <= time }.map(\.work)
            posted.removeAll { $0.due <= time }
            return ready
        }
        for work in due { work() }
    }
}

/// Native memory that counts: real blocks, so what was written to each can be read, and every free by address.
final class CountingMemory: FrameMemory, @unchecked Sendable {
    private let lock = NSLock()
    private var sizes: [UnsafeMutableRawPointer: Int] = [:]
    private var freed: [UnsafeMutableRawPointer: Int] = [:]
    private var mainThread: [Bool] = []

    /// Makes the next allocation answer that there is no memory.
    var full = false
    /// Makes the copy fail, after the block is allocated.
    var copyFails = false
    /// When set, a copy signals that it has begun and then waits to be let go.
    var copyBegan: DispatchSemaphore?
    let copyMayEnd = DispatchSemaphore(value: 0)

    /// Every block allocated, with its size.
    var blocks: [UnsafeMutableRawPointer: Int] { lock.withLock { sizes } }
    /// How many times each block was freed.
    var frees: [UnsafeMutableRawPointer: Int] { lock.withLock { freed } }
    /// Whether each copy ran on the main thread.
    var copiedOnMain: [Bool] { lock.withLock { mainThread } }

    /// What the block at `address` holds.
    func bytes(at address: Int64) -> Data {
        guard let block = UnsafeMutableRawPointer(bitPattern: Int(address)), let size = blocks[block] else {
            preconditionFailure("no block was allocated at \(address)")
        }
        return Data(bytes: block, count: size)
    }

    func allocate(_ size: Int) -> UnsafeMutableRawPointer? {
        if full { return nil }
        guard let block = malloc(size) else { return nil }
        lock.withLock { sizes[block] = size }
        return block
    }

    func copy(_ bytes: Data, to block: UnsafeMutableRawPointer) throws {
        lock.withLock { mainThread.append(Thread.isMainThread) }
        if let copyBegan {
            copyBegan.signal()
            copyMayEnd.wait()
        }
        if copyFails { throw CocoaError(.fileWriteUnknown) }
        bytes.copyBytes(to: block.assumingMemoryBound(to: UInt8.self), count: bytes.count)
    }

    /// Counts the free and leaves the block allocated, so a second free of it would be counted too, not crash.
    func free(_ block: UnsafeMutableRawPointer) {
        lock.withLock { freed[block, default: 0] += 1 }
    }
}

/// [text] with its last character replaced by `tag`: the same size where that character is one byte.
func marked(_ text: String, _ tag: String) -> String { String(text.dropLast()) + tag }

/// An engine whose report holds one text in each of its five lists, each list's own marked, so a list that crossed
/// under another's name shows.
final class ReportingEngine: BridgeEngine {
    private let inner = FirstFourOnly()
    private let text: String

    init(_ text: String) { self.text = text }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery {
        EngineRecovery(
            removed: [text], untouched: [marked(text, "u")],
            refused: [EngineRecoveryNote(path: text, reason: "why")],
            failed: [EngineRecoveryNote(path: marked(text, "f"), reason: "why")], journal: [marked(text, "j")])
    }
    func shutDown() async throws { try await inner.shutDown() }
}

/// The first session a `BlockDelivery` begins, which a test's calls name unless it begins another.
let theSession: Int64 = 1

/// A delivery of a test's own, with `theSession` begun.
func begunDelivery() -> BlockDelivery {
    let delivery = BlockDelivery()
    precondition(delivery.begin().session == theSession)
    return delivery
}
