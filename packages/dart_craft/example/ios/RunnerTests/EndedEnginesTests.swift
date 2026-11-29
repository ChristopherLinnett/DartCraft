import CraftBridge
import Flutter
import Testing

@testable import Runner
@testable import dart_craft

/// What an engine's end leaves behind in the host: a second shut down that succeeds and does nothing, `recovery` as
/// the parent's engine answers it after its end, and every other call refused as it is for a handle never started.
@Suite struct EndedEnginesTests: HostTesting {
    private static let unknown: Int64 = 404
    private static let remembered = 64

    /// More than the cooperative pool has threads, so a shut down that held one while it waited would starve it.
    private static let waiters = 200

    /// The engines a noun's starter made, held weakly so that a test can see whether the host kept one.
    private final class Made: @unchecked Sendable {
        private struct Weak { weak var engine: StandInEngine? }
        private let lock = NSLock()
        private var all: [Weak] = []
        private var last: StandInEngine?

        func make() -> StandInEngine {
            let engine = StandInEngine()
            lock.withLock {
                all.append(Weak(engine: engine))
                last = engine
            }
            return engine
        }

        var newest: StandInEngine? { lock.withLock { last } }
        var count: Int { lock.withLock { all.count } }
        var alive: Int { lock.withLock { all.filter { $0.engine != nil }.count } }
        func forgetNewest() { lock.withLock { last = nil } }
    }

    /// An engine whose `recovery` is the stand-in's until it ends, as the parent's is, and fails after: it shows
    /// whether the host asks it.
    private final class ClosedAfterEnd: BridgeEngine, @unchecked Sendable {
        private let inner = StandInEngine()

        func request(_ method: String, params: String) async throws -> String {
            try await inner.request(method, params: params)
        }
        func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
        func recovery() throws -> EngineRecovery {
            if inner.isShutDown { throw CraftError.Internal(detail: "recovery was asked of an engine that had ended") }
            return try inner.recovery()
        }
        func shutDown() async throws { try await inner.shutDown() }
    }

    /// An engine whose `recovery` fails, as the parent's does for a path that is no text.
    private final class RecoveryFails: BridgeEngine, @unchecked Sendable {
        private let inner = StandInEngine()

        func request(_ method: String, params: String) async throws -> String {
            try await inner.request(method, params: params)
        }
        func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
        func recovery() throws -> EngineRecovery { throw CraftError.Io(detail: "a path that is no text") }
        func shutDown() async throws { try await inner.shutDown() }
    }

    /// Holds the one strong reference to an engine, which a test lets go of to see whether the host kept it.
    private final class Holder: @unchecked Sendable {
        private let lock = NSLock()
        private var held: EndsOnAWord?

        var engine: EndsOnAWord? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

    /// An engine whose end waits for the test's word and then fails if it was told to, and which counts what it is
    /// asked of its `recovery` and its end.
    private final class EndsOnAWord: BridgeEngine, @unchecked Sendable {
        private let inner = StandInEngine()
        private let failure: CraftError?
        let recoveries = Counter()
        let ends = Counter()
        let ending = Word()
        let letEnd = Word()

        init(failure: CraftError? = nil) { self.failure = failure }

        func request(_ method: String, params: String) async throws -> String {
            try await inner.request(method, params: params)
        }
        func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
        func recovery() throws -> EngineRecovery {
            recoveries.add()
            return try inner.recovery()
        }
        func shutDown() async throws {
            ends.add()
            ending.say()
            await letEnd.heard()
            try await inner.shutDown()
            if let failure { throw failure }
        }
    }

    private func made(_ noun: String) -> Made {
        let made = Made()
        EngineRegistry.register(noun) { _, _ in made.make() }
        return made
    }

    /// Starts `engine` under `noun` and begins its first shut down, which waits for the engine's word to end. Answers
    /// the host, the handle and that shut down's task, which answers the failure it was told, if any.
    private func whileEnding(_ noun: String, _ engine: EndsOnAWord) async throws -> (
        host: CraftBridgeHost, handle: Int64, first: Task<PigeonError?, Never>
    ) {
        EngineRegistry.register(noun) { _, _ in engine }
        let host = host()
        let handle = try await host.startEngine(noun: noun, options: options)
        let first = Task { await failure { try await host.shutDown(handle: handle) } }
        await engine.ending.heard()
        return (host, handle, first)
    }

    @Test func aSecondShutDownOfAnEngineTheHostEndedSucceedsAndEndsNothing() async throws {
        let made = made("twice-ended")
        let host = host()
        let handle = try await host.startEngine(noun: "twice-ended", options: options)
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        #expect(made.newest?.shutDownCalls == 1)
    }

    @Test func twoShutDownsAtOnceEndTheEngineOnceAndBothSucceed() async throws {
        let made = made("raced")
        let host = host()
        for _ in 0..<50 {
            let handle = try await host.startEngine(noun: "raced", options: options)
            let ended = made.newest
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await host.shutDown(handle: handle) }
                group.addTask { try await host.shutDown(handle: handle) }
                try await group.waitForAll()
            }
            #expect(ended?.shutDownCalls == 1)
        }
    }

    @Test func recoveryAfterTheShutDownAnswersWhatItAnsweredBeforeWhateverTheEndedEngineWouldSay() async throws {
        EngineRegistry.register("closes") { _, _ in ClosedAfterEnd() }
        let host = host()
        let handle = try await host.startEngine(noun: "closes", options: options)
        let before = try await host.recovery(session: theSession, handle: handle)
        try await host.shutDown(handle: handle)
        let after = try await host.recovery(session: theSession, handle: handle)
        let again = try await host.recovery(session: theSession, handle: handle)
        #expect(before.journal == ["journal"])
        #expect(after.journal == before.journal && after.removed == before.removed)
        #expect(after.untouched == before.untouched && after.refused.map(\.path) == before.refused.map(\.path))
        #expect(again.failed.map(\.reason) == before.failed.map(\.reason))
    }

    @Test func aRecoveryThatFailedAnswersTheSameFailureAfterTheShutDown() async throws {
        EngineRegistry.register("recovery-fails") { _, _ in RecoveryFails() }
        let host = host()
        let handle = try await host.startEngine(noun: "recovery-fails", options: options)
        let before = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        try await host.shutDown(handle: handle)
        let after = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        #expect(before?.code == "io")
        #expect(after?.code == before?.code)
        #expect(after?.message == before?.message)
    }

    @Test func theReportIsReadOnceAtTheStartAndAShutDownAsksTheEngineForNothingButItsEnd() async throws {
        let engine = EndsOnAWord()
        engine.letEnd.say()
        EngineRegistry.register("read-once") { _, _ in engine }
        let host = host()
        let handle = try await host.startEngine(noun: "read-once", options: options)
        #expect(engine.recoveries.value == 1)
        try await host.shutDown(handle: handle)
        #expect(try await host.recovery(session: theSession, handle: handle).journal == ["journal"])
        #expect(engine.recoveries.value == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondShutDownMadeWhileTheFirstIsEndingAnswersOnceTheEngineHasStopped() async throws {
        let engine = EndsOnAWord()
        let (host, handle, first) = try await whileEnding("slow-end", engine)
        let answered = Flag()
        let second = Task {
            try await host.shutDown(handle: handle)
            answered.set()
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!answered.isSet, "the second shut down answered while the engine was still ending")
        engine.letEnd.say()
        try await second.value
        #expect(await first.value == nil)
        #expect(engine.ends.value == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func manyShutDownsMadeWhileTheFirstIsEndingAllAnswerOnceTheEngineHasStopped() async throws {
        let engine = EndsOnAWord()
        let (host, handle, first) = try await whileEnding("many-waiters", engine)
        let answered = Counter()
        let waiting = (0..<Self.waiters).map { _ in
            Task {
                try await host.shutDown(handle: handle)
                answered.add()
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(answered.value == 0, "shut downs answered while the engine was ending")
        engine.letEnd.say()
        for task in waiting { try await task.value }
        #expect(await first.value == nil)
        #expect(answered.value == Self.waiters)
        #expect(engine.ends.value == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondShutDownMadeWhileTheFirstIsEndingAnswersWhenThatEndFailsAndOnlyTheFirstIsTold() async throws {
        let engine = EndsOnAWord(failure: CraftError.Io(detail: "the session did not end"))
        let (host, handle, first) = try await whileEnding("fails-while-waited-for", engine)
        let answered = Flag()
        let second = Task {
            try await host.shutDown(handle: handle)
            answered.set()
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!answered.isSet, "the second shut down answered while the engine was still ending")
        engine.letEnd.say()
        try await second.value
        #expect(await first.value?.code == "io")
        #expect(engine.ends.value == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondShutDownWaitingForAnEndThatTheMemoryHasPushedOutStillWaitsForIt() async throws {
        let engine = EndsOnAWord()
        let (host, handle, first) = try await whileEnding("pushed-out", engine)
        let answered = Flag()
        let second = Task {
            try await host.shutDown(handle: handle)
            answered.set()
        }
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<Self.remembered {
            try await host.shutDown(handle: try await host.startEngine(noun: standInNoun, options: options))
        }
        let late = await failure { try await host.shutDown(handle: handle) }
        #expect(late?.code == "not-started", "a call made once the memory has forgotten the handle")
        try await Task.sleep(for: .milliseconds(200))
        #expect(!answered.isSet, "the second shut down answered while the engine was still ending")
        engine.letEnd.say()
        try await second.value
        #expect(await first.value == nil)
        #expect(engine.ends.value == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondShutDownWaitingWhenTheFlutterEngineDetachesStillWaitsForTheEngineToStop() async throws {
        let engine = EndsOnAWord()
        let (host, handle, first) = try await whileEnding("detach-while-waited-for", engine)
        let answered = Flag()
        let second = Task {
            try await host.shutDown(handle: handle)
            answered.set()
        }
        try await Task.sleep(for: .milliseconds(200))
        await host.detach().value
        try await Task.sleep(for: .milliseconds(200))
        #expect(!answered.isSet, "the detach let the second shut down answer before the engine stopped")
        engine.letEnd.say()
        try await second.value
        #expect(await first.value == nil)
        #expect(engine.ends.value == 1)
    }

    @Test func aShutDownWhoseEngineFailsTellsDartOnceAndTheEngineHasEndedAllTheSame() async throws {
        weak var ended: EndsOnAWord?
        let holder = Holder()
        EngineRegistry.register("fails-to-end") { _, _ in
            let engine = EndsOnAWord(failure: CraftError.Io(detail: "the session did not end"))
            engine.letEnd.say()
            holder.engine = engine
            return engine
        }
        let host = host()
        let handle = try await host.startEngine(noun: "fails-to-end", options: options)
        ended = holder.engine
        #expect(await failure { try await host.shutDown(handle: handle) }?.code == "io")
        try await host.shutDown(handle: handle)
        #expect(holder.engine?.ends.value == 1)
        #expect(try await host.runningEngines().isEmpty)
        let refused = await failure {
            _ = try await host.request(session: theSession, handle: handle, method: "echo", params: json("{}"))
        }
        #expect(refused?.code == "not-started")
        #expect(try await host.recovery(session: theSession, handle: handle).journal == ["journal"])
        holder.engine = nil
        #expect(ended == nil, "the host holds an engine whose end failed")
    }

    /// The plugin detaches its host when the Flutter engine's context goes and again when the object is deallocated.
    @Test(.timeLimit(.minutes(1)))
    func aSecondDetachEndsNothingMore() async throws {
        let engine = EndsOnAWord()
        EngineRegistry.register("detached-twice") { _, _ in engine }
        let host = host()
        _ = try await host.startEngine(noun: "detached-twice", options: options)
        engine.letEnd.say()
        await host.detach().value
        await host.detach().value
        #expect(engine.ends.value == 1)
    }

    /// What the plugin's watch of the context stands on. Flutter has no signal for a context going, and its header
    /// promises only that `destroyContext` releases the object's resources, so a Flutter that kept a channel's handler,
    /// or let it go later, would leave the plugin sending to a dead context: this fails first, by name. It must be gone
    /// by the time the call returns, since a send already queued on the main thread runs next.
    @Test @MainActor func flutterLetsGoOfAChannelHandlerBeforeDestroyContextReturns() {
        let engine = FlutterEngine(name: "context-watch", project: nil, allowHeadlessExecution: true)
        #expect(engine.run())
        weak var handed: NSObject?
        do {
            let object = NSObject()
            handed = object
            engine.binaryMessenger.setMessageHandlerOnChannel("dart_craft_example/context") { [object] _, reply in
                _ = object
                reply(nil)
            }
        }
        let heldWhileRunning = handed != nil
        #expect(heldWhileRunning, "Flutter did not hold the handler while the context ran")
        // The object is kept through the read: its deallocation would let go of the handler whatever the context did.
        let heldAfterTheEnd = withExtendedLifetime(engine) {
            engine.destroyContext()
            return handed != nil
        }
        #expect(!heldAfterTheEnd, "Flutter still holds a channel's handler after destroyContext returned")
    }

    @Test func aDetachWhileAnEngineIsEndingLeavesNothingOfItRemembered() async throws {
        let engine = EndsOnAWord()
        let (host, handle, first) = try await whileEnding("ends-across-detach", engine)
        await host.detach().value
        engine.letEnd.say()
        #expect(await first.value == nil)
        #expect(engine.ends.value == 1)
        #expect(await failure { try await host.shutDown(handle: handle) }?.code == "not-started")
        #expect(
            await failure { _ = try await host.recovery(session: theSession, handle: handle) }?.code
                == "not-started"
        )
    }

    @Test func everyOtherCallOfAnEndedHandleIsNotStartedAsItIsForAHandleNeverStarted() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        try await host.shutDown(handle: handle)
        for named in [handle, Self.unknown] {
            var refused: [String: PigeonError?] = [:]
            refused["request"] = await failure {
                _ = try await host.request(session: theSession, handle: named, method: "echo", params: json("{}"))
            }
            refused["mcp"] = await failure {
                _ = try await host.mcp(session: theSession, handle: named, line: json("line"))
            }
            refused["runJob"] = await failure {
                _ = try await host.runJob(
                    session: theSession, handle: named, job: try await host.reserveJob(), method: "echo",
                    params: json("{}"))
            }
            refused["frame"] = await failure {
                _ = try await host.frame(
                    session: theSession, handle: named, params: json("{}"), format: .bgra8Premultiplied)
            }
            refused["createPreview"] = await failure {
                _ = try await host.createPreview(
                    session: 1, handle: named, size: PreviewSizeMessage(width: 10, height: 10))
            }
            for (name, error) in refused {
                #expect(error?.code == "not-started", "\(name) on \(named)")
                #expect(error?.message == "no engine is running under handle \(named)", "\(name) on \(named)")
            }
            #expect(refused.count == 5)
        }
        #expect(try await host.runningEngines().isEmpty)
    }

    @Test func aHandleNeverStartedIsRefusedAShutDownAndARecoveryAsNotStarted() async throws {
        let host = host()
        #expect(await failure { try await host.shutDown(handle: Self.unknown) }?.code == "not-started")
        #expect(
            await failure { _ = try await host.recovery(session: theSession, handle: Self.unknown) }?.code
                == "not-started"
        )
        let other = self.host()
        let ofOther = try await other.startEngine(noun: standInNoun, options: options)
        try await other.shutDown(handle: ofOther)
        // Another Flutter engine's ended handle is no handle of this host's.
        #expect(await failure { try await host.shutDown(handle: ofOther) }?.code == "not-started")
        #expect(
            await failure { _ = try await host.recovery(session: theSession, handle: ofOther) }?.code == "not-started"
        )
    }

    @Test func onlyTheNewestSixtyFourEndedEnginesAreRemembered() async throws {
        let host = host()
        var handles: [Int64] = []
        for _ in 0..<(Self.remembered + 6) {
            handles.append(try await host.startEngine(noun: standInNoun, options: options))
        }
        for handle in handles { try await host.shutDown(handle: handle) }
        for forgotten in handles.prefix(6) {
            #expect(await failure { try await host.shutDown(handle: forgotten) }?.code == "not-started")
            #expect(
                await failure { _ = try await host.recovery(session: theSession, handle: forgotten) }?.code
                    == "not-started")
        }
        for kept in handles.dropFirst(6) {
            try await host.shutDown(handle: kept)
            #expect(try await host.recovery(session: theSession, handle: kept).journal == ["journal"])
        }
    }

    @Test func theDetachForgetsEveryEndedEngine() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        await host.detach().value
        #expect(await failure { try await host.shutDown(handle: handle) }?.code == "not-started")
        #expect(
            await failure { _ = try await host.recovery(session: theSession, handle: handle) }?.code
                == "not-started"
        )
    }

    @Test func aThousandEnginesStartedAndEndedLeaveNothingOfThemHeld() async throws {
        let made = made("many")
        let host = host()
        for _ in 0..<1000 {
            let handle = try await host.startEngine(noun: "many", options: options)
            try await host.shutDown(handle: handle)
        }
        made.forgetNewest()
        #expect(made.count == 1000)
        #expect(made.alive == 0, "the host holds an engine it ended")
        #expect(try await host.runningEngines().isEmpty)
        #expect(try await host.listJobs().isEmpty)
    }

    @Test func noEndedEnginesHandleIsEverGivenToAnother() async throws {
        let host = host()
        let first = try await host.startEngine(noun: standInNoun, options: options)
        try await host.shutDown(handle: first)
        let second = try await host.startEngine(noun: standInNoun, options: options)
        #expect(second != first)
        #expect(try await host.runningEngines().map(\.handle) == [second])
        #expect(
            text(
                try await host.request(
                    session: theSession, handle: second, method: "echo", params: json("{}")
                )) == "{}"
        )
    }

    /// An engine whose `recovery` is a journal of one text of `bytes` plain letters.
    private final class Reports: BridgeEngine, @unchecked Sendable {
        private let inner = StandInEngine()
        private let bytes: Int

        init(_ bytes: Int) { self.bytes = bytes }

        func request(_ method: String, params: String) async throws -> String {
            try await inner.request(method, params: params)
        }
        func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
        func recovery() throws -> EngineRecovery { EngineRecovery(journal: [String(repeating: "j", count: bytes)]) }
        func shutDown() async throws { try await inner.shutDown() }
    }

    /// Starts an engine of `host` whose report's text is `bytes` long, and answers its handle.
    private func reporting(_ bytes: Int, on host: CraftBridgeHost) async throws -> Int64 {
        // A noun is its first starter's for the process, so each size has its own.
        let noun = "reports-\(bytes)"
        EngineRegistry.register(noun) { _, _ in Reports(bytes) }
        return try await host.startEngine(noun: noun, options: options)
    }

    /// Ends an engine of `host` whose report's text is `bytes` long, and answers its handle.
    private func ended(_ bytes: Int, on host: CraftBridgeHost) async throws -> Int64 {
        let handle = try await reporting(bytes, on: host)
        try await host.shutDown(handle: handle)
        return handle
    }

    /// The report in the block a big one crossed in, which is given back here. Its JSON names its lists in any order.
    private func carried(_ report: RecoveryMessage) throws -> NSDictionary {
        let carried = try #require(report.carried)
        let crossed = bytes(carried)
        free(try #require(UnsafeMutableRawPointer(bitPattern: Int(carried.address))))
        return try #require(try JSONSerialization.jsonObject(with: crossed) as? NSDictionary)
    }

    /// What `recovery` of the engine under `handle` was refused with, as it compares.
    private func refusal(_ host: CraftBridgeHost, _ handle: Int64) async -> [String] {
        let refused = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        return [refused?.code ?? "", refused?.message ?? "", "\(refused?.details ?? "")"]
    }

    /// Whether `host` still has the report of each ended engine of `handles`: a later shut down answers either way.
    private func remembered(_ handles: [Int64], by host: CraftBridgeHost) async throws -> [Bool] {
        var kept: [Bool] = []
        for handle in handles {
            try await host.shutDown(handle: handle)
            do {
                let report = try await host.recovery(session: theSession, handle: handle)
                if report.carried != nil { _ = try carried(report) }
                kept.append(true)
            } catch let refused as PigeonError {
                #expect(refused.code == "not-started")
                #expect(refused.message == "no engine is running under handle \(handle)")
                kept.append(false)
            }
        }
        return kept
    }

    @Test func aReportTooLargeToCarryIsRefusedAfterTheEndAsBeforeItAndNeverFailsAStartOrAnEnd() async throws {
        let host = host()
        let handle = try await reporting(maxReplyBytes + 1, on: host)
        let before = await refusal(host, handle)
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        let after = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        #expect(after?.code == "reply-too-large")
        #expect(
            after?.message
                == "the reply is \(maxReplyBytes + 1) bytes, over the \(maxReplyBytes) bytes the bridge carries")
        #expect(
            after?.details as? [String: Int64] == ["size": Int64(maxReplyBytes + 1), "limit": Int64(maxReplyBytes)])
        #expect(await refusal(host, handle).prefix(2) == before.prefix(2))
        let other = await failure {
            _ = try await host.request(session: theSession, handle: handle, method: "echo", params: json("{}"))
        }
        #expect(other?.code == "not-started")
    }

    @Test func aReportTooLargeToCarryIsKeptAsItsRefusalAndNoneOfItsText() {
        let kept = KeptRecovery { EngineRecovery(journal: [String(repeating: "j", count: maxReplyBytes + 1)]) }
        guard case .failure(let refused) = kept.answer else {
            Issue.record("the host keeps a report it cannot carry")
            return
        }
        #expect(refused.code == "reply-too-large")
        #expect(kept.bytes == 0)
    }

    @Test func aReportOfExactlyTheBoundIsKeptAndAnswersAfterTheEndWhatItAnsweredBefore() async throws {
        // The text is at the limit and the JSON it crosses as is over it, so the carry refuses it, at both times.
        let host = host()
        let handle = try await reporting(maxReplyBytes, on: host)
        let before = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        #expect(before?.code == "reply-too-large")
        let size = (before?.details as? [String: Int64])?["size"] ?? 0
        #expect(size > Int64(maxReplyBytes), "a report the size of the limit is not refused for its text")
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        let after = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        #expect(after?.code == before?.code && after?.message == before?.message)
        #expect(after?.details as? [String: Int64] == before?.details as? [String: Int64])
    }

    @Test func aBigReportCrossesAfterTheEndAsItCrossedBefore() async throws {
        // Under the limit by more than the JSON a report crosses as adds to its text.
        let host = host()
        let handle = try await reporting(maxReplyBytes - 1024, on: host)
        let before = try carried(try await host.recovery(session: theSession, handle: handle))
        try await host.shutDown(handle: handle)
        let after = try carried(try await host.recovery(session: theSession, handle: handle))
        #expect(before == after, "the report is not the one before the end")
    }

    @Test func theReportsKeptAreTogetherWithinTheBoundTheOldestLetGoAndASecondShutDownStillSucceeds() async throws {
        let host = host()
        var handles: [Int64] = []
        for _ in 0..<6 { handles.append(try await ended(maxReplyBytes / 2, on: host)) }
        // Two fill the bound exactly, so whatever was ended before the newest two is let go, and no more than that.
        #expect(try await remembered(handles, by: host) == [false, false, false, false, true, true])
        // One byte more than the room two halves leave takes the room of one.
        let small = try await ended(1, on: host)
        #expect(try await remembered([handles[4], handles[5], small], by: host) == [false, true, true])
        // A report of the whole bound takes all the room there is, and the next one all of that.
        let whole = try await ended(maxReplyBytes, on: host)
        #expect(try await remembered([handles[4], handles[5], small], by: host) == [false, false, false])
        #expect(await refusal(host, whole).first == "reply-too-large")
        let next = try await ended(1, on: host)
        #expect(try await remembered([whole, next], by: host) == [false, true])
    }

    @Test func anEngineForgottenForTheCountGivesItsReportsRoomBack() async throws {
        let host = host()
        let oldest = try await ended(maxReplyBytes / 2, on: host)
        let half = try await ended(maxReplyBytes / 2, on: host)
        for _ in 0..<(Self.remembered - 1) { _ = try await ended(0, on: host) }
        #expect(await failure { try await host.shutDown(handle: oldest) }?.code == "not-started")
        let newest = try await ended(maxReplyBytes / 2 - 1, on: host)
        #expect(await failure { try await host.shutDown(handle: half) }?.code == "not-started")
        let last = try await ended(maxReplyBytes / 2, on: host)
        #expect(try await remembered([newest, last], by: host) == [true, true])
    }

    @Test func aReportThatTakesNoRoomIsNotLetGoForOneThatDoes() async throws {
        EngineRegistry.register("recovery-fails") { _, _ in RecoveryFails() }
        let host = host()
        let tooLarge = try await ended(maxReplyBytes + 1, on: host)
        let fails = try await host.startEngine(noun: "recovery-fails", options: options)
        try await host.shutDown(handle: fails)
        let empty = try await ended(0, on: host)
        for _ in 0..<3 { _ = try await ended(maxReplyBytes, on: host) }
        #expect(await refusal(host, tooLarge).first == "reply-too-large")
        #expect(await refusal(host, fails).first == "io")
        #expect(try await host.recovery(session: theSession, handle: empty).journal == [""])
        for handle in [tooLarge, fails, empty] { try await host.shutDown(handle: handle) }
    }

    /// A failure of an engine's that is an object, so that a test can see whether the host kept it.
    private final class Thrown: Error, CustomStringConvertible {
        var description: String { String(repeating: "w", count: maxFailureTextBytes + 1) }
    }

    @Test func aFailureIsKeptAsTheReportOfItThatCrossesAndNothingOfWhatTheEngineThrew() {
        weak var thrown: Thrown?
        let kept = KeptRecovery {
            let failure = Thrown()
            thrown = failure
            throw failure
        }
        #expect(thrown == nil, "the host keeps what the engine threw")
        guard case .failure(let failure) = kept.answer else {
            Issue.record("the failure is not kept")
            return
        }
        #expect(failure.code == "internal")
        #expect(failure.message?.utf8.count == maxFailureTextBytes)
        #expect(kept.bytes == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func enginesThatEndAtOnceWhileTheirReportsAreReadLeaveTheBoundsWorthOfThem() async throws {
        let host = host()
        var handles: [Int64] = []
        for _ in 0..<6 { handles.append(try await reporting(maxReplyBytes / 2, on: host)) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for handle in handles {
                group.addTask {
                    do {
                        let report = try await host.recovery(session: theSession, handle: handle)
                        _ = try self.carried(report)
                    } catch let refused as PigeonError {
                        #expect(refused.code == "not-started")
                    }
                }
                for _ in 0..<2 { group.addTask { try await host.shutDown(handle: handle) } }
            }
            try await group.waitForAll()
        }
        #expect(try await remembered(handles, by: host).filter(\.self).count == 2)
    }

    /// What a call of the host that races others may answer: a success, or the refusals of an ended handle. Anything
    /// else is recorded by name.
    private func lawful(_ call: () async throws -> Void) async -> String? {
        do {
            try await call()
            return nil
        } catch let refused as PigeonError {
            return ["not-started", "reply-too-large"].contains(refused.code) ? nil : "\(refused)"
        } catch {
            return "\(error)"
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func enginesEndedReadAndShutDownAgainFromManyTasksWithADetachInTheMiddleKeepTheBoundAndAnswerOnlyWhatIsLawful()
        async throws
    {
        let host = host()
        let sizes = [0, 1, 1 << 20, maxReplyBytes / 8, maxReplyBytes / 4, maxReplyBytes + 1]
        var bytesOf: [Int64: Int] = [:]
        for index in 0..<18 {
            bytesOf[try await reporting(sizes[index % sizes.count], on: host)] = sizes[index % sizes.count]
        }
        let handles = bytesOf.keys.sorted()

        func read(_ handle: Int64) async throws {
            let report = try await host.recovery(session: theSession, handle: handle)
            if report.carried != nil { _ = try carried(report) }
        }
        let unlawful = try await withThrowingTaskGroup(of: [String].self) { group in
            for task in 0..<4 {
                group.addTask {
                    var found: [String] = []
                    for round in 0..<10 {
                        for handle in handles.shuffled() {
                            let found1: String? =
                                switch (task + round + Int(handle)) % 3 {
                                case 0: await self.lawful { try await host.shutDown(handle: handle) }
                                case 1: await self.lawful { try await read(handle) }
                                default:
                                    await self.lawful {
                                        try await host.shutDown(handle: handle)
                                        try await read(handle)
                                    }
                                }
                            if let found1 { found.append(found1) }
                        }
                    }
                    return found
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
        #expect(unlawful == [])
        var weight = 0
        for handle in handles {
            try await host.shutDown(handle: handle)
            do {
                try await read(handle)
                weight += bytesOf[handle]!
            } catch let refused as PigeonError where refused.code == "reply-too-large" {
            } catch let refused as PigeonError {
                #expect(refused.code == "not-started")
            }
        }
        #expect(weight <= maxReplyBytes, "the reports kept weigh \(weight)")
        let racing = try await withThrowingTaskGroup(of: [String].self) { group in
            for _ in 0..<4 {
                group.addTask {
                    var found: [String] = []
                    for handle in handles {
                        if let refused = await self.lawful({
                            try await host.shutDown(handle: handle)
                            try await read(handle)
                        }) {
                            found.append(refused)
                        }
                    }
                    return found
                }
            }
            group.addTask {
                await host.detach().value
                return []
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
        #expect(racing == [])
        for handle in handles {
            let refused = await failure { try await host.shutDown(handle: handle) }
            #expect(refused?.code == "not-started")
        }
    }
}
