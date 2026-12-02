import Foundation
import Testing

@testable import Runner

/// A system task that records what it was told, in place of the one the system starts.
@MainActor
final class StandInTask: ExportSystemTask {
    private(set) var reports: [[Int64]] = []
    private(set) var ended: [Bool] = []
    private var expiry: (@Sendable () -> Void)?

    func report(completed: Int64, total: Int64) { reports.append([completed, total]) }
    func onExpiry(_ handler: @escaping @Sendable () -> Void) { expiry = handler }
    func end(success: Bool) { ended.append(success) }

    /// The system says that it takes its time back, and what that starts has yet to run.
    func sayExpired() { expiry?() }

    /// The system takes its time back, as it says so: from a thread of its own. Returns once what that starts has run.
    func expire() async {
        let expiry = expiry
        await Task.detached { expiry?() }.value
        await settled()
    }
}

/// What was put off to a later time, which a test brings about itself.
@MainActor
final class Postponed {
    private var blocks: [(after: Duration, run: @MainActor () -> Void)] = []

    func later(_ delay: Duration, _ block: @escaping @MainActor () -> Void) { blocks.append((delay, block)) }

    /// Runs what was put off by `delay`, all of it, in the order it was.
    func pass(_ delay: Duration) {
        let due = blocks.filter { $0.after == delay }
        blocks.removeAll { $0.after == delay }
        for block in due { block.run() }
    }
}

/// Lets what was handed to the main actor run.
@MainActor
func settled() async {
    for _ in 0..<20 { await Task.yield() }
}

/// The rules of the example's system task for an export, which no system is needed to hold: a task of the test's own
/// stands in for the one the system starts.
@MainActor
@Suite struct ExportRulesTests {
    /// A session, with what its start was answered and how often its export was stopped.
    @MainActor final class Fixture {
        private(set) var answers: [NoSystemTask?] = []
        private(set) var stops: [String] = []
        let postponed = Postponed()
        let session: ExportTaskSession
        /// The token the last start named: what every later message of that export names it by.
        private(set) var named: Int64 = 0

        init() { session = ExportTaskSession(later: postponed.later) }

        @discardableResult
        func start(_ export: String = "the export") -> Int {
            named += 1
            return session.asked(
                token: named, stop: { self.stops.append(export) }, answer: { self.answers.append($0) })
        }

        /// A start whose task the system has started.
        func held(_ export: String = "the export") -> StandInTask {
            let task = StandInTask()
            start(export)
            session.arrived(task)
            return task
        }
    }

    private let fixture = Fixture()

    @Test func theBarIsOpenEndedUntilTheEngineSaysHowManyFramesThereAreAndNeverPastItsEnd() {
        #expect(progressUnits(done: 0, total: 0) == (0, 0))
        #expect(progressUnits(done: 5, total: 0) == (0, 0))
        #expect(progressUnits(done: 3, total: 30) == (3, 30))
        #expect(progressUnits(done: 31, total: 30) == (30, 30))
        #expect(progressUnits(done: -1, total: 30) == (0, 30))
    }

    @Test func theTaskIsTheBundlesOwnIdentifierWithTheTasksNameAndTheInfoPlistPermitsItAndNoOther() throws {
        #expect(exportTaskIdentifier(bundle: "a.b.c") == "a.b.c.export")
        let bundle = try #require(Bundle.main.bundleIdentifier)
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        #expect(permitted == [exportTaskIdentifier(bundle: bundle)])
    }

    @Test func whatTheSystemRefusedATaskWithIsToldByItsOwnNameAndNumber() {
        #expect(NoSystemTask.refused(NSError(domain: "AnyDomain", code: 7)).reason == "AnyDomain 7")
    }

    @Test func aStartIsAnsweredOnceTheSystemHasStartedItsTaskAndProgressReachesTheTask() {
        let task = StandInTask()
        fixture.start()
        #expect(fixture.answers.isEmpty)
        fixture.session.arrived(task)
        #expect(fixture.answers == [nil])
        fixture.session.report(token: fixture.named, done: 3, total: 30)
        fixture.session.report(token: fixture.named, done: 40, total: 30)
        #expect(task.reports == [[3, 30], [30, 30]])
        #expect(task.ended.isEmpty)
        fixture.session.finish(token: fixture.named, success: true)
        #expect(task.ended == [true])
        fixture.session.report(token: fixture.named, done: 4, total: 30)
        #expect(task.reports.count == 2)
    }

    @Test(arguments: [true, false]) func theTaskEndsAsTheExportDidAndOnlyOnce(success: Bool) {
        let task = fixture.held()
        fixture.session.finish(token: fixture.named, success: success)
        fixture.session.finish(token: fixture.named, success: !success)
        fixture.session.dartGone()
        #expect(task.ended == [success])
    }

    @Test func aStartWhoseTaskTheSystemRefusedIsAnsweredWithWhyAndALateTaskIsEnded() {
        let late = StandInTask()
        fixture.session.gaveUp(wait: fixture.start(), .beforeIOS26)
        #expect(fixture.answers == [.beforeIOS26])
        fixture.session.arrived(late)
        #expect(late.ended == [false])
    }

    @Test func aStartWhoseTaskTheSystemNeverStartsIsAnsweredOnceItsPatienceIsOver() {
        let late = StandInTask()
        fixture.start()
        fixture.postponed.pass(ExportTaskSession.startPatience)
        #expect(fixture.answers == [.notStarted])
        fixture.session.arrived(late)
        #expect(late.ended == [false])
    }

    @Test func aWaitThatGivesUpNeverEndsTheWaitOfAStartThatCameAfterIt() {
        let first = fixture.start()
        fixture.session.gaveUp(wait: first, .beforeIOS26)
        fixture.start()
        fixture.session.gaveUp(wait: first, .notStarted)
        #expect(fixture.answers == [.beforeIOS26])
        let task = StandInTask()
        fixture.session.arrived(task)
        #expect(fixture.answers == [.beforeIOS26, nil])
        fixture.session.finish(token: fixture.named, success: true)
        #expect(task.ended == [true])
    }

    @Test func theStartOfAnExportThatIsHeldIsNotGivenUpOnWhenItsPatienceIsOver() {
        let task = fixture.held()
        fixture.postponed.pass(ExportTaskSession.startPatience)
        #expect(fixture.answers == [nil])
        #expect(task.ended.isEmpty)
        fixture.session.finish(token: fixture.named, success: true)
        #expect(task.ended == [true])
    }

    @Test(arguments: [true, false]) func anEndAskedWhileTheStartWaitsIsTakenOnceTheTaskHasArrived(success: Bool) {
        let task = StandInTask()
        fixture.start()
        fixture.session.finish(token: fixture.named, success: success)
        #expect(task.ended.isEmpty)
        fixture.session.arrived(task)
        #expect(fixture.answers == [nil])
        #expect(task.ended == [success])
        let other = StandInTask()
        fixture.session.arrived(other)
        #expect(other.ended == [false])
    }

    @Test func aStartAfterAnEndThatWaitsTakesTheEndBackAndBothAreAnswered() {
        let first = fixture.start("the first")
        fixture.session.finish(token: fixture.named, success: true)
        fixture.start("the second")
        fixture.session.gaveUp(wait: first, .notStarted)
        let task = StandInTask()
        fixture.session.arrived(task)
        #expect(fixture.answers == [nil, nil])
        #expect(task.ended.isEmpty)
    }

    @Test func anEndAskedWhileTheStartWaitsDoesNotEndTheNextStartsTask() {
        let first = fixture.start()
        fixture.session.finish(token: fixture.named, success: true)
        fixture.session.gaveUp(wait: first, .notStarted)
        #expect(fixture.held().ended.isEmpty)
    }

    @Test func aTaskNobodyAskedForIsEndedAtOnce() {
        let task = StandInTask()
        fixture.session.arrived(task)
        #expect(task.ended == [false])
        #expect(fixture.answers.isEmpty)
    }

    @Test func aSecondTaskForAnExportThatHoldsOneIsEndedAtOnceAndTheFirstIsKept() {
        let task = fixture.held()
        let second = StandInTask()
        fixture.session.arrived(second)
        #expect(second.ended == [false])
        #expect(task.ended.isEmpty)
    }

    @Test func theSystemTakingItsTimeBackStopsTheExportWhoseEndEndsTheTask() async {
        let task = fixture.held()
        await task.expire()
        #expect(fixture.stops == ["the export"])
        #expect(task.ended.isEmpty)
        fixture.session.finish(token: fixture.named, success: false)
        #expect(task.ended == [false])
    }

    @Test func aTaskThatHasEndedStopsNoExportWhenTheSystemTakesItsTimeBack() async {
        let before = fixture.held("the first")
        fixture.session.finish(token: fixture.named, success: true)
        await before.expire()
        #expect(fixture.stops.isEmpty)
        let task = fixture.held("the second")
        await before.expire()
        #expect(fixture.stops.isEmpty)
        await task.expire()
        #expect(fixture.stops == ["the second"])
    }

    @Test func aStartAfterAnExportThatNobodyEndedEndsThatExportsTask() {
        let before = fixture.held()
        let task = fixture.held()
        #expect(before.ended == [false])
        #expect(fixture.answers == [nil, nil])
        #expect(task.ended.isEmpty)
    }

    @Test func theTaskEndsWhenTheDartThatStartedItsExportIsGoneAndNobodyIsToldToStop() async {
        let task = fixture.held()
        fixture.session.dartGone()
        #expect(task.ended == [false])
        await task.expire()
        #expect(fixture.stops.isEmpty)
    }

    @Test func aTaskThatArrivesOnceTheDartThatAskedForItIsGoneIsEndedAndNothingIsAnswered() {
        let task = StandInTask()
        fixture.start()
        fixture.session.dartGone()
        fixture.session.arrived(task)
        #expect(task.ended == [false])
        #expect(fixture.answers.isEmpty)
    }

    @Test func progressAndFinishOfAnEarlierExportChangeNothingOfTheLaterOneAndTheCurrentExportsFinishStillEndsItsTask()
    {
        fixture.held("the earlier")
        let earlier = fixture.named
        let task = fixture.held("the later")
        fixture.session.report(token: earlier, done: 3, total: 30)
        fixture.session.finish(token: earlier, success: true)
        fixture.session.report(token: nil, done: 3, total: 30)
        fixture.session.finish(token: nil, success: true)
        #expect(task.reports.isEmpty)
        #expect(task.ended.isEmpty)
        fixture.session.report(token: fixture.named, done: 4, total: 30)
        fixture.session.finish(token: fixture.named, success: true)
        #expect(task.reports == [[4, 30]])
        #expect(task.ended == [true])
    }
}
