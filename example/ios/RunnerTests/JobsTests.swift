import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// The job a long call is, on the bridge's native side, with the stand-in engine.
@Suite struct JobsTests: HostTesting {
    private let heard = RecordingSink()
    private let sender = JobEventSender()

    init() {
        sender.onListen(withArguments: nil, sink: heard.sink)
    }

    /// Starts `method` as a job the way Dart does, and answers its id and the call that will answer it.
    private func start(
        _ host: CraftBridgeHost, _ handle: Int64, _ method: String, _ params: String
    ) async throws -> (job: Int64, call: Task<String, any Error>) {
        let job = try await host.reserveJob()
        let sent = Data(params.utf8)
        // Pigeon starts the call and goes on: its answer comes when the job ends.
        let call = Task {
            String(
                decoding: try await host.runJob(
                    handle: handle, job: job, method: method, params: FlutterStandardTypedData(bytes: sent)
                ).data, as: UTF8.self)
        }
        return (job, call)
    }

    /// Starts a call that joins the held `job` the way Dart does, and answers it once the call has looked the job up:
    /// the call runs on an executor that takes its jobs in turn, and its lookup comes before its first suspension.
    @available(iOS 18.0, *)
    private func join(_ job: Int64, on host: CraftBridgeHost) async -> Task<String, any Error> {
        await InTurn().started { self.text(try await host.awaitJob(job: job)) }
    }

    /// Waits until the host runs `job`: its call has arrived, and a cancel now reaches the engine. This is polled
    /// because nothing signals a job's begin: the call is a `Task` that hops off the caller's executor, and the host's
    /// table is the only place that says it has begun. Started on `InTurn` it would have begun by the time `start`
    /// returned, but every job test starts its jobs here, and iOS 17, the oldest system they are built for, has no
    /// task executors.
    private func running(_ job: Int64, on host: CraftBridgeHost) async throws {
        try await waitFor { try await host.listJobs().contains { $0.job == job } }
    }

    private func waitFor(_ what: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(try await what()) {
            try #require(ContinuousClock.now < deadline, "what the test waited for did not come")
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Lets the main queue run what was posted to it with no delay.
    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    private func failure(of call: Task<String, any Error>) async -> PigeonError? {
        await failure { _ = try await call.value }
    }

    // MARK: progress, completion, failure

    @Test func aJobReportsItsProgressUnderItsIdInOrderAndAnswersTheEnginesReply() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        // The job holds a moment after its last report: a report still on its way when the job ends is dropped.
        let (job, call) = try await start(host, handle, "count", #"{"beats":3,"ms":30,"hold":100}"#)
        #expect(try await call.value == #"{"counted":3}"#)
        await settle()
        #expect(
            heard.events == [
                JobEventMessage(job: job, done: 1, total: 3, secondsLeft: nil),
                JobEventMessage(job: job, done: 2, total: 3, secondsLeft: 0.03),
                JobEventMessage(job: job, done: 3, total: 3, secondsLeft: 0),
            ])
    }

    @Test func anyMethodRunsAsAJobAndAnswersAsItAnswersARequest() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (_, call) = try await start(host, handle, "echo", #"{"é":[1,"ü"]}"#)
        #expect(try await call.value == #"{"é":[1,"ü"]}"#)
    }

    @Test func aJobThatFailsAnswersWithTheEnginesRefusalAfterItsProgress() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (_, call) = try await start(
            host, handle, "count", #"{"beats":1,"hold":100,"fail":{"kind":"io","detail":"the disk is full"}}"#)
        let error = await failure(of: call)
        #expect(error?.code == "io")
        #expect(error?.message?.contains("the disk is full") == true)
        #expect(error?.details as? [String: String] == ["detail": "the disk is full"])
        await settle()
        #expect(heard.events.count == 1)
    }

    /// The body is not on the main thread even when the call is made from it.
    @Test @MainActor func aJobsReplyIsEncodedOffTheMainThread() async throws {
        StandInEngine.register()
        let encoded = Recorded()
        let host = CraftBridgeHost(
            defaultFolders: { .appDefault },
            encodeReply: {
                encoded.add(Thread.isMainThread)
                return Data($0.utf8)
            }, events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        _ = try await host.runJob(handle: handle, job: job, method: "count", params: json(#"{"beats":1}"#))
        #expect(encoded.values == [false])
    }

    @Test func aJobOnAHandleThatIsNotRunningIsNotStartedAndItsIdIsUsedUp() async throws {
        let host = host(events: sender)
        let job = try await host.reserveJob()
        let error = await failure {
            _ = try await host.runJob(handle: 404, job: job, method: "count", params: json("{}"))
        }
        #expect(error?.code == "not-started")
        #expect(error?.message == "no engine is running under handle 404")
        let again = await failure {
            _ = try await host.runJob(handle: 404, job: job, method: "count", params: json("{}"))
        }
        #expect(again?.code == "unknown-job")
    }

    @Test func anIdNobodyReservedAndOneThatIsRunningAreRefused() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let never = await failure {
            _ = try await host.runJob(handle: handle, job: 987_654_321, method: "count", params: json("{}"))
        }
        #expect(never?.code == "unknown-job")
        #expect(never?.message == "no job is reserved under id 987654321")
        let (job, call) = try await start(host, handle, "count", #"{"beats":1,"ms":100}"#)
        try await running(job, on: host)
        let twice = await failure {
            _ = try await host.runJob(handle: handle, job: job, method: "count", params: json("{}"))
        }
        #expect(twice?.message == "no job is reserved under id \(job)")
        _ = try await call.value
    }

    @Test func twoFlutterEnginesInOneProcessNeverGiveTwoJobsOneId() async throws {
        var ids: [Int64] = []
        for host in [host(events: sender), host(events: sender)] {
            for _ in 0..<3 { ids.append(try await host.reserveJob()) }
        }
        #expect(Set(ids).count == ids.count)
    }

    // MARK: cancel

    @Test func aCancelledJobStopsInTheEngineAndAnswersAsCancelledInTheEnginesWords() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":1000,"ms":10}"#)
        await heard.awaitEvents { !$0.isEmpty }
        try await host.cancelJob(job: job)
        let error = await failure(of: call)
        #expect(error?.code == "cancelled")
        #expect(error?.message == CraftError.Cancelled.errorDescription)
        #expect((error?.details as? [String: String])?.isEmpty == true)
        #expect(heard.events.count < 500)
    }

    @Test func aJobCancelledBeforeItsFirstReportEndsAsCancelledHavingReportedNothing() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":5,"ms":150}"#)
        try await running(job, on: host)
        try await host.cancelJob(job: job)
        let error = await failure(of: call)
        #expect(error?.code == "cancelled")
        #expect(error?.message == CraftError.Cancelled.errorDescription)
        await settle()
        #expect(heard.events.isEmpty)
    }

    @Test func aJobCancelledBeforeItRunsNeverReachesTheEngine() async throws {
        let asked = Recorded()
        EngineRegistry.register("counted-jobs") { _, _ in CountingJobs(asked) }
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: "counted-jobs", options: options)
        let job = try await host.reserveJob()
        try await host.cancelJob(job: job)
        let error = await failure {
            _ = try await host.runJob(handle: handle, job: job, method: "count", params: json(#"{"beats":3}"#))
        }
        #expect(error?.code == "cancelled")
        #expect(error?.message == "the call was cancelled")
        #expect((error?.details as? [String: String])?.isEmpty == true)
        #expect(asked.values.isEmpty)
    }

    @Test func aJobCancelledAfterItsLastReportEndsAsCancelledInTheBridgesWords() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":2,"ms":5,"hold":200}"#)
        await heard.awaitEvents { events in events.contains { $0.done == 2 } }
        try await host.cancelJob(job: job)
        // The engine reads its cancel at a report, so this job ran to its end and its engine answered it. The cancel
        // reached the job while it ran, so the job ends as cancelled all the same, as it does on Android.
        let error = await failure(of: call)
        #expect(error?.code == "cancelled")
        #expect(error?.message == "the call was cancelled")
        #expect((error?.details as? [String: String])?.isEmpty == true)
        // A call that joins it is told the same.
        let joined = await failure { _ = try await host.awaitJob(job: job) }
        #expect(joined?.message == "the call was cancelled")
    }

    @Test func aCancelThatComesAfterAJobHasEndedLeavesItItsAnswer() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":1}"#)
        #expect(try await call.value == #"{"counted":1}"#)
        try await host.cancelJob(job: job)
        // The job is still held, since nobody said its answer was heard: the cancel changed nothing of it.
        #expect(text(try await host.awaitJob(job: job)) == #"{"counted":1}"#)
    }

    @Test func aTaskCancelledWithNoAnswerFromTheEngineIsCancelledInTheBridgesWords() {
        let error = crossing(CancellationError())
        #expect(error.code == "cancelled")
        #expect(error.message == "the call was cancelled")
        #expect((error.details as? [String: String])?.isEmpty == true)
    }

    @Test func cancellingAJobThatHasEndedOrThatNeverWasChangesNothing() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":1}"#)
        #expect(try await call.value == #"{"counted":1}"#)
        try await host.cancelJob(job: job)
        try await host.cancelJob(job: 424_242_424)
        let never = await failure {
            _ = try await host.runJob(handle: handle, job: 424_242_424, method: "count", params: json("{}"))
        }
        #expect(never?.code == "unknown-job")
    }

    // MARK: after a restart of Dart

    @Test func aRunningJobIsListedAndACallThatJoinsItGetsItsAnswerToo() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":4,"ms":40}"#)
        try await running(job, on: host)
        // A hot restart replaces Dart's objects, not the host: the next Dart asks what is held, and joins it.
        let listed = try await host.listJobs()
        #expect(listed == [HeldJobMessage(job: job, handle: handle, method: "count")])
        #expect(text(try await host.awaitJob(job: job)) == #"{"counted":4}"#)
        #expect(try await call.value == #"{"counted":4}"#)
    }

    @Test func aJobThatHasEndedIsHeldListedAndAnsweredUntilDartSaysItHeardItsAnswer() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":1}"#)
        let (refused, refusal) = try await start(host, handle, "count", #"{"beats":1,"fail":{"kind":"io"}}"#)
        // The Dart that started them restarted, and never took the answers of their own calls.
        _ = await call.result
        _ = await refusal.result
        #expect(try await host.listJobs().map(\.job) == [job, refused])
        #expect(text(try await host.awaitJob(job: job)) == #"{"counted":1}"#)
        #expect(text(try await host.awaitJob(job: job)) == #"{"counted":1}"#)
        #expect(await failure { _ = try await host.awaitJob(job: refused) }?.code == "io")
        try await host.forgetJob(job: job)
        #expect(try await host.listJobs().map(\.job) == [refused])
        let gone = await failure { _ = try await host.awaitJob(job: job) }
        #expect(gone?.code == "unknown-job")
        #expect(gone?.message == "no job is held under id \(job)")
        try await host.forgetJob(job: refused)
        try await host.forgetJob(job: refused)
        #expect(try await host.listJobs().isEmpty)
    }

    @Test func aJobStillRunningIsNotLetGoOfWhenDartSaysItHeardIt() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":3,"ms":40}"#)
        try await running(job, on: host)
        try await host.forgetJob(job: job)
        #expect(try await host.listJobs().map(\.job) == [job])
        #expect(text(try await host.awaitJob(job: job)) == #"{"counted":3}"#)
        _ = await call.result
    }

    @Test func theAnswersOfTheSixteenNewestJobsThatEndedUnheardAreKeptAndNoMore() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        var ended: [Int64] = []
        for _ in 0..<18 {
            let (job, call) = try await start(host, handle, "count", #"{"beats":1}"#)
            _ = await call.result
            ended.append(job)
        }
        #expect(try await host.listJobs().map(\.job) == Array(ended.dropFirst(2)))
        #expect(await failure { _ = try await host.awaitJob(job: ended[1]) }?.code == "unknown-job")
        #expect(text(try await host.awaitJob(job: ended[2])) == #"{"counted":1}"#)
    }

    @Test func anEngineThatIsShutDownTakesTheAnswersOfItsJobsWithItAndNoOtherEngines() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let other = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":1}"#)
        let (kept, keptCall) = try await start(host, other, "count", #"{"beats":1}"#)
        _ = await call.result
        _ = await keptCall.result
        // A job the shutdown itself ends is not held either: its engine is gone when it ends.
        let (running, stopped) = try await start(host, handle, "count", #"{"beats":1000,"ms":10}"#)
        try await self.running(running, on: host)
        try await host.shutDown(handle: handle)
        #expect(await failure(of: stopped)?.code == "cancelled")
        #expect(try await host.listJobs().map(\.job) == [kept])
        #expect(await failure { _ = try await host.awaitJob(job: job) }?.code == "unknown-job")
    }

    @Test func aJobThatIsOnlyReservedIsNotListedAndCannotBeJoined() async throws {
        let host = host(events: sender)
        let job = try await host.reserveJob()
        #expect(try await host.listJobs().isEmpty)
        let unjoined = await failure { _ = try await host.awaitJob(job: job) }
        #expect(unjoined?.message == "no job is held under id \(job)")
    }

    @Test func aJobThatFailsAnswersEveryCallThatJoinedItWithTheSameRefusal() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (job, call) = try await start(host, handle, "count", #"{"beats":2,"ms":40,"fail":{"kind":"gpu"}}"#)
        try await running(job, on: host)
        let joined = await failure { _ = try await host.awaitJob(job: job) }
        #expect(joined?.code == "gpu")
        #expect(await failure(of: call)?.code == "gpu")
    }

    @Test func aJobGoesOnReportingToTheSinkARestartedDartListensWith() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (_, call) = try await start(host, handle, "count", #"{"beats":6,"ms":30}"#)
        await heard.awaitEvents { !$0.isEmpty }
        // Nobody listens while Dart restarts; then the new Dart does.
        sender.onCancel(withArguments: nil)
        let again = RecordingSink()
        sender.onListen(withArguments: nil, sink: again.sink)
        _ = try await call.value
        await settle()
        #expect(!again.events.isEmpty)
        #expect(again.events.map(\.done) == again.events.map(\.done).sorted())
        #expect((again.events.first?.done ?? 0) > (heard.events.last?.done ?? 0))
    }

    // MARK: the sender

    @Test func everyEventIsSentOnTheMainThreadWhicheverThreadTheEngineReportsOn() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (_, call) = try await start(host, handle, "count", #"{"beats":5,"ms":20,"hold":100}"#)
        _ = try await call.value
        await settle()
        #expect(heard.events.count == 5)
        #expect(heard.onMain == [true, true, true, true, true])
    }

    @Test func aJobGetsOneEventEvery16MsAndTheNewestReportReplacesOneThatWaits() {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.onListen(withArguments: nil, sink: heard.sink)
        func report(_ done: Int64) -> JobEventMessage {
            JobEventMessage(job: 7, done: done, total: 100, secondsLeft: nil)
        }
        one.follow(7)
        one.post(report(1))
        time.advance()
        #expect(heard.events == [report(1)])
        // Four more within the interval: one send is posted for them, for when the interval is over.
        time.advance(5)
        for done in 2...5 { one.post(report(Int64(done))) }
        time.advance(10)
        #expect(heard.events == [report(1)])
        time.advance(1)
        #expect(heard.events == [report(1), report(5)])
        // After a quiet interval a report goes at once.
        time.advance(16)
        one.post(report(6))
        time.advance()
        #expect(heard.events == [report(1), report(5), report(6)])
        #expect(time.delays == [0, 11, 0])
    }

    @Test func eachJobKeepsItsOwnInterval() {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.onListen(withArguments: nil, sink: heard.sink)
        one.follow(1)
        one.follow(2)
        one.post(JobEventMessage(job: 1, done: 1, total: 9, secondsLeft: nil))
        one.post(JobEventMessage(job: 2, done: 1, total: 9, secondsLeft: nil))
        time.advance()
        #expect(heard.events.map(\.job) == [1, 2])
    }

    @Test func aHundredReportsAtOnceAreOneEventAndNothingIsSentOnceTheJobHasEnded() async throws {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.onListen(withArguments: nil, sink: heard.sink)
        let host = host(events: one)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (_, call) = try await start(host, handle, "count", #"{"beats":100}"#)
        #expect(try await call.value == #"{"counted":100}"#)
        // The first report's send was posted, and the other ninety-nine replaced one another behind it; the job ended
        // before the main thread ran any of it, so its answer is all Dart hears.
        #expect(time.delays == [0])
        time.advance(100)
        #expect(heard.events.isEmpty)
    }

    @Test func anEventWithNobodyListeningIsDropped() {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.follow(1)
        one.post(JobEventMessage(job: 1, done: 1, total: 9, secondsLeft: nil))
        time.advance()
        one.onListen(withArguments: nil, sink: heard.sink)
        one.post(JobEventMessage(job: 1, done: 2, total: 9, secondsLeft: nil))
        time.advance(16)
        one.onCancel(withArguments: nil)
        one.post(JobEventMessage(job: 1, done: 3, total: 9, secondsLeft: nil))
        time.advance(16)
        #expect(heard.events.map(\.done) == [2])
    }

    @Test func aReportForAJobThatHasNotBegunOrThatHasEndedIsDroppedAndNothingIsKeptForIt() {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.onListen(withArguments: nil, sink: heard.sink)
        one.post(JobEventMessage(job: 1, done: 1, total: 9, secondsLeft: nil))
        one.follow(1)
        one.post(JobEventMessage(job: 1, done: 2, total: 9, secondsLeft: nil))
        time.advance()
        one.forget(1)
        // An engine that goes on reporting after its job's call has answered.
        one.post(JobEventMessage(job: 1, done: 3, total: 9, secondsLeft: nil))
        time.advance(100)
        #expect(heard.events.map(\.done) == [2])
        #expect(time.delays == [0])
    }

    // MARK: the moment a cancel meets a job's end

    /// Sets a cancel against the end of a job, `rounds` times: the cancel first, the end first, and both at once. The
    /// engine ends each job as `method` says when the test says so, whatever was cancelled meanwhile: the work was
    /// done when the cancel was read. Answers what the callers were told, by how the cancel and the end met, and
    /// records an issue unless every caller of one job is told the same.
    private func met(_ noun: String, _ method: String, rounds: Int) async throws -> [Set<String>] {
        let engine = OnAWord()
        EngineRegistry.register(noun) { _, _ in engine }
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: noun, options: options)
        func outcome(_ answer: () async throws -> String) async -> String {
            do { return try await answer() } catch { return told(error) }
        }
        var outcomes: [Set<String>] = [[], [], []]
        for round in 0..<rounds {
            let (reached, word) = engine.next()
            let (job, call) = try await start(host, handle, method, "{}")
            await reached.heard()
            let joined = Task { self.text(try await host.awaitJob(job: job)) }
            switch round % 3 {
            case 0:
                // The cancel first, wholly; then the engine's end.
                try await host.cancelJob(job: job)
                word.say()
            case 1:
                // The engine's end first, until the job has ended; then the cancel.
                word.say()
                _ = await call.result
                try await host.cancelJob(job: job)
            default:
                // Both at once.
                async let cancel: Void = host.cancelJob(job: job)
                word.say()
                try await cancel
            }
            let first = await outcome { try await call.value }
            // The call that ran the job, the call that joined it while it ran, a call that asks afterwards, and one that
            // asks after another cancel: all four are told the same.
            #expect(await outcome { try await joined.value } == first)
            #expect(await outcome { self.text(try await host.awaitJob(job: job)) } == first)
            try await host.cancelJob(job: job)
            #expect(await outcome { self.text(try await host.awaitJob(job: job)) } == first)
            outcomes[round % 3].insert(first)
            try await host.forgetJob(job: job)
        }
        return outcomes
    }

    /// What a caller is told by a call that failed with `error`: the report's kind and its words.
    private func told(_ error: any Error) -> String {
        let refused = error as? PigeonError
        return "\(refused?.code ?? "?"): \(refused?.message ?? "\(error)")"
    }

    @Test func aCancelThatMeetsAJobsEndGivesEveryCallerOneOutcome() async throws {
        let finished = #"{"finished":true}"#
        let cancelled = "cancelled: the call was cancelled"
        let outcomes = try await met("ends-on-a-word", OnAWord.answers, rounds: 90)
        #expect(outcomes[0] == [cancelled])
        #expect(outcomes[1] == [finished])
        #expect(outcomes[2].subtracting([finished, cancelled]).isEmpty)
    }

    @Test func whatAnEngineFailedAJobWithStandsOverACancelWhicheverCameFirst() async throws {
        let failed = told(crossing(OnAWord.failure))
        #expect(failed.hasPrefix("io: "))
        let outcomes = try await met("fails-on-a-word", OnAWord.fails, rounds: 60)
        // A failure is no answer for a cancel to take the place of: the app is told what went wrong, and never one
        // thing or the other by which came first.
        #expect(outcomes == [[failed], [failed], [failed]])
    }

    // MARK: answers nobody has heard

    @available(iOS 18.0, *)
    @Test func aJobOlderThanSixteenAnswersThatEndedUnheardIsNotHeldAfterItsEndAndItsCallersAreStillAnswered()
        async throws
    {
        let engine = OnAWord()
        EngineRegistry.register("one-long-job") { _, _ in engine }
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: "one-long-job", options: options)
        let (reached, word) = engine.next()
        let (long, longCall) = try await start(host, handle, OnAWord.answers, "{}")
        await reached.heard()
        var short: [Int64] = []
        for _ in 0..<17 {
            let (job, call) = try await start(host, handle, "echo", "{}")
            _ = await call.result
            short.append(job)
        }
        // While it runs it is held, whatever ended after it began: the bound is on answers nobody has heard.
        #expect(try await host.listJobs().map(\.job) == [long] + short.dropFirst())
        let joined = await join(long, on: host)
        word.say()
        // The call that ran it and the call that had joined it are answered.
        #expect(try await longCall.value == #"{"finished":true}"#)
        #expect(try await joined.value == #"{"finished":true}"#)
        // It is the oldest of seventeen unheard answers now, so it is the one let go.
        #expect(try await host.listJobs().map(\.job) == Array(short.dropFirst()))
        let gone = await failure { _ = try await host.awaitJob(job: long) }
        #expect(gone?.message == "no job is held under id \(long)")
    }

    @Test func anAnswerNobodyEverSaysItHeardIsKeptThroughAnyNumberOfAnswersThatAreHeard() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let (dropped, droppedCall) = try await start(host, handle, "echo", #"{"never":"forgotten"}"#)
        _ = await droppedCall.result
        for _ in 0..<40 {
            let (job, call) = try await start(host, handle, "echo", "{}")
            _ = await call.result
            try await host.forgetJob(job: job)
        }
        #expect(try await host.listJobs().map(\.job) == [dropped])
        #expect(text(try await host.awaitJob(job: dropped)) == #"{"never":"forgotten"}"#)
        // Asked for and still not said to be heard: it stays, until its engine ends.
        #expect(try await host.listJobs().map(\.job) == [dropped])
        try await host.shutDown(handle: handle)
        #expect(try await host.listJobs().isEmpty)
    }

    @Test func sayingAJobWasHeardThatNeverWasOrThatIsOnlyReservedChangesNothing() async throws {
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        try await host.forgetJob(job: 535_353_535)
        let reserved = try await host.reserveJob()
        try await host.forgetJob(job: reserved)
        // The reservation stands: the job runs under it.
        #expect(text(try await host.runJob(handle: handle, job: reserved, method: "echo", params: json("{}"))) == "{}")
        let never = await failure {
            _ = try await host.runJob(handle: handle, job: 535_353_535, method: "echo", params: json("{}"))
        }
        #expect(never?.code == "unknown-job")
    }

    // MARK: the sender's window, through a job

    @Test func anEngineThatReportsAfterItsJobHasAnsweredSendsNothingAndTheNextJobsFirstReportGoesAtOnce()
        async throws
    {
        let time = ManualMain()
        let one = JobEventSender(main: { delay, work in time.post(delay, work) }, now: { time.now })
        one.onListen(withArguments: nil, sink: heard.sink)
        let engine = OnAWord()
        EngineRegistry.register("reports-late") { _, _ in engine }
        let host = host(events: one)
        let handle = try await host.startEngine(noun: "reports-late", options: options)
        let (reached, word) = engine.next()
        let (_, call) = try await start(host, handle, OnAWord.answers, "{}")
        await reached.heard()
        word.say()
        #expect(try await call.value == #"{"finished":true}"#)
        // The engine goes on reporting for a job that has answered: nothing is posted, so nothing is sent.
        let late = try #require(engine.lastProgress)
        late(1, 2, nil)
        late(2, 2, nil)
        time.advance(100)
        #expect(time.delays.isEmpty)
        #expect(heard.events.isEmpty)
        // Nothing of it is left behind either: the next job's first report waits for nothing.
        let (next, nextCall) = try await start(host, handle, "count", #"{"beats":1,"hold":200}"#)
        await time.awaitFirstPost()
        time.advance()
        #expect(heard.events == [JobEventMessage(job: next, done: 1, total: 1, secondsLeft: nil)])
        #expect(time.delays == [0])
        _ = try await nextCall.value
    }

    // MARK: an engine whose plugin gave it no job

    @Test func aJobRefusedAsUnsupportedEndsAsAnyJobDoesHeldUntilDartSaysItHeardItsIdUsedUp() async throws {
        EngineRegistry.register("no-jobs-held") { _, _ in FirstFourOnly() }
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: "no-jobs-held", options: options)
        let job = try await host.reserveJob()
        let refused = await failure {
            _ = try await host.runJob(handle: handle, job: job, method: "export", params: json("{}"))
        }
        #expect(refused?.code == "unsupported")
        // It began and ended at the refusal: it is an answer nobody has heard, as any job's is, until Dart says so.
        #expect(try await host.listJobs().map(\.job) == [job])
        let joined = await failure { _ = try await host.awaitJob(job: job) }
        #expect(joined?.message == "this engine's plugin offers no jobs")
        try await host.forgetJob(job: job)
        #expect(try await host.listJobs().isEmpty)
        let again = await failure {
            _ = try await host.runJob(handle: handle, job: job, method: "export", params: json("{}"))
        }
        #expect(again?.message == "no job is reserved under id \(job)")
    }

    @Test func aJobOnAnEngineWhosePluginOffersNoneIsRefusedAsUnsupported() async throws {
        EngineRegistry.register("no-jobs") { _, _ in FirstFourOnly() }
        let host = host(events: sender)
        let handle = try await host.startEngine(noun: "no-jobs", options: options)
        let job = try await host.reserveJob()
        let error = await failure {
            _ = try await host.runJob(handle: handle, job: job, method: "export", params: json("{}"))
        }
        #expect(error?.code == "unsupported")
        #expect(error?.message == "this engine's plugin offers no jobs")
        #expect(error?.details as? [String: String] == ["detail": "this engine's plugin offers no jobs"])
    }
}

/// An engine whose job says it was asked for, and whose every other call is the stand-in's.
private final class CountingJobs: BridgeEngine {
    private let inner = StandInEngine()
    private let asked: Recorded

    init(_ asked: Recorded) { self.asked = asked }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        asked.add(true)
        return try await inner.job(method, params: params, progress: progress)
    }
    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        try await inner.frame(params: params, format: format)
    }
}
