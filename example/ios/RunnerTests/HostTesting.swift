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

    func host(events: JobEventSender = JobEventSender(), memory: any FrameMemory = CLibraryMemory()) -> CraftBridgeHost
    {
        StandInEngine.register()
        return CraftBridgeHost(defaultFolders: { .appDefault }, events: events, memory: memory)
    }

    func json(_ text: String) -> FlutterStandardTypedData {
        FlutterStandardTypedData(bytes: Data(text.utf8))
    }

    func text(_ data: FlutterStandardTypedData) -> String {
        String(decoding: data.data, as: UTF8.self)
    }

    func failure(_ body: () async throws -> Void) async -> PigeonError? {
        do { try await body() } catch { return error as? PigeonError }
        return nil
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
        return #"{"finished":true}"#
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        let (reached, word) = lock.withLock { (self.reached, self.word) }
        reached.say()
        await word.heard()
        return try await inner.frame(params: params, format: format)
    }
}

/// What several threads recorded, in the order they did.
final class Recorded: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Bool] = []
    func add(_ value: Bool) { lock.withLock { seen.append(value) } }
    var values: [Bool] { lock.withLock { seen } }
}

/// A sink that keeps what it is sent, and whether each send came on the main thread.
final class RecordingSink: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [JobEventMessage] = []
    private var mainThread: [Bool] = []

    /// The sink the sender is handed.
    var sink: PigeonEventSink<JobEventMessage> {
        PigeonEventSink { event in
            guard let event = event as? JobEventMessage else { return }
            self.lock.withLock {
                self.heard.append(event)
                self.mainThread.append(Thread.isMainThread)
            }
        }
    }

    var events: [JobEventMessage] { lock.withLock { heard } }
    var onMain: [Bool] { lock.withLock { mainThread } }
}

/// A main thread and a clock the test moves by hand: what is posted runs when the test's time reaches it.
final class ManualMain: @unchecked Sendable {
    private let lock = NSLock()
    private var posted: [(due: Int64, work: @Sendable () -> Void)] = []
    private var time: Int64 = 0
    private var asked: [Int64] = []

    /// The time, in milliseconds.
    var now: Int64 { lock.withLock { time } }

    /// The delay each post asked for, in the order they were posted.
    var delays: [Int64] { lock.withLock { asked } }

    func post(_ delay: Int64, _ work: @escaping @Sendable () -> Void) {
        lock.withLock {
            asked.append(delay)
            posted.append((time + delay, work))
        }
    }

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
