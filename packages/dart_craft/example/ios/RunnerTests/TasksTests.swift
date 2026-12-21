import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// The noun `TellsTasks` registers under.
private let tellsTasksNoun = "tells-tasks"

/// The noun of an engine that refuses the listener of its tasks.
private let refusesListenerNoun = "refuses-the-listener"

/// The noun of an engine whose plugin gave it no listener.
private let firstFourNoun = "first-four-only"

/// Engines several threads add to, the oldest first.
private final class Engines<Engine>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [Engine] = []

    func add(_ engine: Engine) { lock.withLock { held.append(engine) } }
    var all: [Engine] { lock.withLock { held } }
}

/// The stand-in engine, holding the listener of its background tasks the bridge hands it, as the parent's engine does.
final class TellsTasks: BridgeEngine, @unchecked Sendable {
    /// The engines started so far, the oldest first.
    fileprivate static let started = Engines<TellsTasks>()

    private let inner = StandInEngine()
    private let lock = NSLock()
    private var handler: TaskHandler?
    private var handed = 0

    /// How many listeners were handed over.
    var listens: Int { lock.withLock { handed } }

    /// Whether a listener is held.
    var isListened: Bool { lock.withLock { handler != nil } }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }

    func listenForTasks(_ handler: TaskHandler?) async throws {
        lock.withLock {
            handed += 1
            self.handler = handler
        }
    }

    /// Tells the listener `event`, from a thread of the engine's own, as the parent tells it between two calls.
    func tell(_ event: TaskEvent) {
        let handler = lock.withLock { self.handler }
        let done = DispatchSemaphore(value: 0)
        Thread {
            handler?(event)
            done.signal()
        }.start()
        done.wait()
    }

    /// Registers this engine under its noun.
    static func register() {
        EngineRegistry.register(tellsTasksNoun) { _, _ in
            let engine = TellsTasks()
            started.add(engine)
            return engine
        }
    }
}

/// An engine that refuses the listener of its tasks, as an engine that has been shut down does.
private final class RefusesTheListener: BridgeEngine, @unchecked Sendable {
    static let started = Engines<StandInEngine>()

    private let inner = StandInEngine()

    init() { Self.started.add(inner) }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
    func listenForTasks(_ handler: TaskHandler?) async throws {
        throw CraftError.Io(detail: "the engine has been shut down")
    }
}

/// What a listener handed to a door was told, from the engine's thread.
private final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [TaskEvent] = []
    private var listeners: [TaskHandler?] = []

    func add(_ event: TaskEvent) { lock.withLock { events.append(event) } }
    func held(_ listener: TaskHandler?) { lock.withLock { listeners.append(listener) } }
    var all: [TaskEvent] { lock.withLock { events } }
    var handed: [TaskHandler?] { lock.withLock { listeners } }
}

/// The words of an engine's background tasks, on the bridge's native side.
@Suite(.serialized) struct TasksTests: HostTesting {
    private let heard = RecordingSink<TaskEventMessage>()
    private let sender = TaskEventSender()
    private let record = #"{"id":"task:1","kind":"import","status":"done"}"#

    /// The bound in words this test gives, as Dart gives its own: small, so that a test passes it in a few words.
    private let words: Int64 = 5
    /// The bound in bytes this test gives, as Dart gives its own.
    private let bytes: Int64 = 256

    init() throws {
        try sender.bound(words: words, bytes: bytes)
        sender.onListen(withArguments: nil, sink: heard.sink)
        TellsTasks.register()
    }

    private func landed(_ handle: Int64, _ text: String) -> TaskEventMessage {
        TaskEventMessage(handle: handle, landed: FlutterStandardTypedData(bytes: Data(text.utf8)))
    }

    /// Waits on the sink for the words the test waited for, within the bound every wait here carries.
    private func heardWords(_ predicate: @escaping @Sendable ([TaskEventMessage]) -> Bool) async throws {
        try await bounded("the words the test waited for") { await heard.awaitEvents(predicate) }
    }

    @Test func anEngineIsListenedToAsItStartsAndEachWordItTellsIsSentUnderItsHandleInOrder() async throws {
        let host = host(tasks: sender)
        let before = TellsTasks.started.all.count
        let handle = try await host.startEngine(noun: tellsTasksNoun, options: options)
        let engine = try #require(TellsTasks.started.all.dropFirst(before).first)
        #expect(engine.listens == 1)
        #expect(engine.isListened)
        engine.tell(.missed)
        engine.tell(.landed(record: record))
        engine.tell(.landed(record: #"{"id":"task:2"}"#))
        try await heardWords { $0.count == 3 }
        #expect(
            heard.events == [
                TaskEventMessage(handle: handle, landed: nil), landed(handle, record),
                landed(handle, #"{"id":"task:2"}"#),
            ])
    }

    @Test func everyWordIsSentOnTheMainThreadWhicheverThreadTheEngineTellsItOn() async throws {
        let host = host(tasks: sender)
        let before = TellsTasks.started.all.count
        _ = try await host.startEngine(noun: tellsTasksNoun, options: options)
        try #require(TellsTasks.started.all.dropFirst(before).first).tell(.landed(record: record))
        try await heardWords { !$0.isEmpty }
        #expect(heard.onMain == [true])
    }

    @Test func eachEnginesWordsNameItsOwnHandle() async throws {
        let host = host(tasks: sender)
        let before = TellsTasks.started.all.count
        let first = try await host.startEngine(noun: tellsTasksNoun, options: options)
        let second = try await host.startEngine(noun: tellsTasksNoun, options: options)
        let engines = Array(TellsTasks.started.all.dropFirst(before))
        engines[1].tell(.missed)
        engines[0].tell(.missed)
        try await heardWords { $0.count == 2 }
        // One send names engines in the order the host followed them, not the order their words were told, so what
        // holds for each engine is its own word under its own handle, in whatever order the two reach the sink.
        #expect(heard.events.filter { $0.handle == second } == [missed(second)])
        #expect(heard.events.filter { $0.handle == first } == [missed(first)])
    }

    /// A sender on a main thread of the test's own, bounded as Dart bounds it here, following the engines under
    /// `handles`.
    private func manualSender(_ time: ManualMain, _ handles: Int64...) throws -> TaskEventSender {
        let one = TaskEventSender(main: { delay, work in time.post(delay, work) })
        try one.bound(words: words, bytes: bytes)
        for handle in handles { one.follow(handle) }
        return one
    }

    private func missed(_ handle: Int64) -> TaskEventMessage { TaskEventMessage(handle: handle, landed: nil) }

    @Test func aListenerThatBecomesReadyLateHearsMissedFirstForEachEngineAndNoWordToldBeforeIt() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1, 2)
        // Told while nobody listens, as between Dart's listen and this side hearing of it.
        one.post(handle: 1, event: .landed(record: record))
        one.post(handle: 2, event: .missed)
        time.advance()
        #expect(heard.events.isEmpty)
        one.onListen(withArguments: nil, sink: heard.sink)
        one.post(handle: 1, event: .landed(record: #"{"id":"task:2"}"#))
        time.advance()
        #expect(heard.events == [missed(1), landed(1, #"{"id":"task:2"}"#), missed(2)])
    }

    @Test func noWordToldToOneListenerReachesTheNextWhateverTheMainThreadHasNotSentYet() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1)
        let first = RecordingSink<TaskEventMessage>()
        one.onListen(withArguments: nil, sink: first.sink)
        time.advance()
        one.post(handle: 1, event: .landed(record: record))
        // The listener goes and another comes before the main thread sends what waits.
        one.onCancel(withArguments: nil)
        one.onListen(withArguments: nil, sink: heard.sink)
        time.advance()
        #expect(first.events == [missed(1)])
        #expect(heard.events == [missed(1)])
    }

    @Test func pastTheBoundDartGaveInWordsAnEnginesBacklogIsOneMissedAndLaterWordsFollowIt() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1, 2)
        let sink = RecordingSink<TaskEventMessage>()
        one.onListen(withArguments: nil, sink: sink.sink)
        time.advance()
        #expect(sink.events == [missed(1), missed(2)])
        for n in 0..<words { one.post(handle: 1, event: .landed(record: #"{"n":\#(n)}"#)) }
        one.post(handle: 2, event: .landed(record: record))
        time.advance()
        #expect(sink.events.count == 2 + Int(words) + 1)
        let after = RecordingSink<TaskEventMessage>()
        one.onCancel(withArguments: nil)
        one.onListen(withArguments: nil, sink: after.sink)
        time.advance()
        let listened = after.events.count
        for n in 0...words { one.post(handle: 1, event: .landed(record: #"{"n":\#(n)}"#)) }
        one.post(handle: 1, event: .landed(record: record))
        one.post(handle: 2, event: .landed(record: record))
        time.advance()
        #expect(Array(after.events.dropFirst(listened)) == [missed(1), landed(1, record), landed(2, record)])
    }

    @Test func aMissedThatWaitsIsAWordOfTheBound() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1)
        // The listener's first Missed waits, unsent, beside what lands: it and the landings are the bound.
        one.onListen(withArguments: nil, sink: heard.sink)
        for n in 0..<(words - 1) { one.post(handle: 1, event: .landed(record: #"{"n":\#(n)}"#)) }
        time.advance()
        #expect(heard.events == [missed(1)] + (0..<(words - 1)).map { landed(1, #"{"n":\#($0)}"#) })
        one.post(handle: 1, event: .missed)
        for n in 0..<words { one.post(handle: 1, event: .landed(record: #"{"n":\#(n)}"#)) }
        one.post(handle: 1, event: .landed(record: record))
        time.advance()
        #expect(Array(heard.events.dropFirst(Int(words))) == [missed(1), landed(1, record)])
    }

    @Test func pastTheBoundDartGaveInBytesAnEnginesBacklogIsOneMissedARecordOverItAloneAmongThem() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1)
        one.onListen(withArguments: nil, sink: heard.sink)
        time.advance()
        let half = String(repeating: "x", count: Int(bytes) / 2)
        one.post(handle: 1, event: .landed(record: half))
        one.post(handle: 1, event: .landed(record: half))
        time.advance()
        #expect(Array(heard.events.dropFirst()) == [landed(1, half), landed(1, half)])
        one.post(handle: 1, event: .landed(record: half))
        one.post(handle: 1, event: .landed(record: half + "x"))
        one.post(handle: 1, event: .landed(record: record))
        time.advance()
        #expect(Array(heard.events.dropFirst(3)) == [missed(1), landed(1, record)])
        one.post(handle: 1, event: .landed(record: String(repeating: "x", count: Int(bytes) + 1)))
        time.advance()
        #expect(Array(heard.events.dropFirst(5)) == [missed(1)])
    }

    @Test func aListenerThatComesBeforeDartGaveTheBoundIsRefusedAndToldNothing() throws {
        let time = ManualMain()
        let one = TaskEventSender(main: { delay, work in time.post(delay, work) })
        one.follow(1)
        let refused = RecordingSink<TaskEventMessage>()
        one.onListen(withArguments: nil, sink: refused.sink)
        one.post(handle: 1, event: .landed(record: record))
        time.advance()
        #expect(refused.errors.map(\.code) == ["internal"])
        #expect(refused.errors.map(\.message) == [TaskEventSender.unbounded])
        #expect(refused.events.isEmpty)
        try one.bound(words: words, bytes: bytes)
        one.onListen(withArguments: nil, sink: heard.sink)
        time.advance()
        #expect(heard.events == [missed(1)])
    }

    @Test func aBoundOfNoWordOrNoByteIsRefusedAsInvalidByTheSenderAndThroughTheHost() async throws {
        for (words, bytes) in [(0, bytes), (words, 0), (-1, -1)] as [(Int64, Int64)] {
            let refusal = #expect(throws: PigeonError.self) { try TaskEventSender().bound(words: words, bytes: bytes) }
            #expect(refusal?.code == "invalidParams")
        }
        let host = host(tasks: sender)
        let refused = await failure { try await host.boundTaskWords(words: 0, bytes: bytes) }
        #expect(refused?.code == "invalidParams")
        try await host.boundTaskWords(words: 1, bytes: 1)
    }

    @Test func oneSendAtATimeTakesEveryWordThatWaitsAndAWordOfAnEngineNotFollowedIsDropped() throws {
        let time = ManualMain()
        let one = try manualSender(time, 1)
        one.onListen(withArguments: nil, sink: heard.sink)
        one.post(handle: 1, event: .landed(record: record))
        one.post(handle: 7, event: .landed(record: record))
        one.post(handle: 1, event: .landed(record: record))
        time.advance()
        #expect(heard.events == [missed(1), landed(1, record), landed(1, record)])
        #expect(time.delays == [0])
        one.forget(1)
        one.post(handle: 1, event: .landed(record: record))
        time.advance()
        #expect(heard.events.count == 3)
    }

    @Test func anEngineThatRefusesTheListenerIsEndedAndItsStartFailsAsItRefused() async throws {
        EngineRegistry.register(refusesListenerNoun) { _, _ in RefusesTheListener() }
        let host = host(tasks: sender)
        let before = RefusesTheListener.started.all.count
        let refused = await failure { _ = try await host.startEngine(noun: refusesListenerNoun, options: self.options) }
        #expect(refused?.code == "io")
        #expect(RefusesTheListener.started.all.dropFirst(before).map(\.shutDownCalls) == [1])
        #expect(try await host.runningEngines().isEmpty)
    }

    @Test func anEngineWhosePluginGaveItNoListenerStartsAndTellsNothing() async throws {
        EngineRegistry.register(firstFourNoun) { _, _ in FirstFourOnly() }
        let host = host(tasks: sender)
        let handle = try await host.startEngine(noun: firstFourNoun, options: options)
        #expect(try await host.runningEngines().map(\.handle) == [handle])
        try await bounded("the main queue going quiet") {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
        #expect(heard.events.isEmpty)
    }

    @Test func theDoorHandsTheListenerToTheParentsOwnAndTakesItAway() async throws {
        let told = Told()
        let refused = CraftError.Internal(detail: "a call the test did not expect")
        let engine = ParentEngineDoor(
            request: { _, _ in throw refused }, mcp: { _ in throw refused }, frame: { _, _ in throw refused },
            job: { _, _, _ in throw refused }, recovery: { throw refused }, shutDown: { throw refused },
            listenForTasks: { told.held($0) }
        ).asBridgeEngine()
        try await engine.listenForTasks { told.add($0) }
        let listener = try #require(told.handed.first ?? nil)
        listener(.landed(record: record))
        listener(.missed)
        #expect(told.all == [.landed(record: record), .missed])
        try await engine.listenForTasks(nil)
        #expect(told.handed.count == 2)
        #expect(told.handed.last.map { $0 == nil } == true)
    }

    @Test func aDoorMadeWithNoListenerListensToNothingAndRefusesNothing() async throws {
        let refused = CraftError.Internal(detail: "a call the test did not expect")
        let engine = ParentEngineDoor(
            request: { _, _ in throw refused }, mcp: { _ in throw refused }, frame: { _, _ in throw refused },
            job: { _, _, _ in throw refused }, recovery: { throw refused }, shutDown: { throw refused }
        ).asBridgeEngine()
        try await engine.listenForTasks { _ in }
    }
}
