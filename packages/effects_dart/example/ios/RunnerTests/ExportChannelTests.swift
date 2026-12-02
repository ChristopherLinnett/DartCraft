import Flutter
import Testing

@testable import Runner

/// What the export's channel does with the calls of its Dart, over a messenger and a system of the test's own.
@MainActor
@Suite(.serialized) struct ExportChannelTests {
    /// A messenger that keeps the channel's handler, as Flutter's does until the context of its engine goes, and what
    /// was sent to Dart.
    final class Messenger: NSObject, FlutterBinaryMessenger {
        private let codec = FlutterStandardMethodCodec.sharedInstance()
        private var handler: FlutterBinaryMessageHandler?
        private(set) var told: [String] = []

        func send(onChannel channel: String, message: Data?) {
            send(onChannel: channel, message: message, binaryReply: nil)
        }

        func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
            guard channel == ExportChannel.name, let message else { return }
            told.append(codec.decodeMethodCall(message).method)
        }

        func setMessageHandlerOnChannel(
            _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
        ) -> FlutterBinaryMessengerConnection {
            if channel == ExportChannel.name { self.handler = handler }
            return 0
        }

        func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}

        /// Calls `method` as Dart does, and hands what it is answered to `answered`.
        func call(
            _ method: String, _ arguments: [String: Any]? = nil,
            _ answered: @escaping (Any?) -> Void = { _ in }
        ) {
            let call = FlutterMethodCall(methodName: method, arguments: arguments)
            handler?(codec.encode(call)) { [codec] reply in answered(reply.map { codec.decodeEnvelope($0) } ?? nil) }
        }

        /// The context of the Flutter engine goes, and every channel's handler with it.
        func contextGoes() { handler = nil }
    }

    /// A channel over a messenger, and what it asked of the system and answered Dart.
    @MainActor final class Fixture {
        let messenger = Messenger()
        let postponed = Postponed()
        private(set) var asked = 0
        private(set) var answers: [Any?] = []
        var refusal: (any Error)?
        private(set) weak var channel: ExportChannel?
        /// The token the last start named: what every later message of that export names it by.
        private(set) var named: Int64 = 0

        init() {
            let made = ExportChannel(
                messenger: messenger, later: postponed.later,
                askForTask: { [weak self] in
                    self?.asked += 1
                    if let refusal = self?.refusal { throw refusal }
                })
            channel = made
        }

        func call(_ method: String, _ arguments: [String: Any]? = nil) {
            messenger.call(method, arguments) { self.answers.append($0) }
        }

        /// A start, naming its export with a fresh token.
        func start() {
            named += 1
            call("start", ["token": named])
        }

        /// A start whose task the system has started.
        func held() -> StandInTask {
            let task = StandInTask()
            start()
            ExportChannel.started(task)
            return task
        }
    }

    private let fixture = Fixture()

    @Test func aStartAsksTheSystemForATaskAndIsAnsweredNothingOnceTheSystemHasStartedIt() {
        let task = StandInTask()
        fixture.start()
        #expect(fixture.asked == 1)
        #expect(fixture.answers.isEmpty)
        ExportChannel.started(task)
        #expect(fixture.answers.count == 1 && fixture.answers[0] == nil)
        #expect(task.ended.isEmpty)
    }

    @Test func aStartThatNamesNoExportIsRefusedAndAsksNothingOfTheSystem() {
        fixture.call("start")
        #expect((fixture.answers.last as? FlutterError)?.code == "bad-arguments")
        #expect(fixture.asked == 0)
    }

    @Test func aStartTheSystemRefusesIsAnsweredWithWhy() {
        fixture.refusal = NoSystemTask(reason: "not now")
        fixture.start()
        fixture.refusal = NSError(domain: "AnyDomain", code: 7)
        fixture.start()
        #expect(fixture.answers as? [String] == ["not now", "AnyDomain 7"])
    }

    @Test func progressReachesTheTaskAndTheEndOfTheExportEndsItAsTheExportEnded() {
        let task = fixture.held()
        fixture.call("progress", ["done": 3, "total": 30, "token": fixture.named])
        #expect(task.reports == [[3, 30]])
        #expect(task.ended.isEmpty)
        fixture.call("finish", ["success": true, "token": fixture.named])
        #expect(task.ended == [true])
        let failed = fixture.held()
        fixture.call("finish", ["success": false, "token": fixture.named])
        #expect(failed.ended == [false])
        let unsaid = fixture.held()
        fixture.call("finish", ["token": fixture.named])
        #expect(unsaid.ended == [false])
    }

    @Test func theMessagesOfAnExportThatEndedBeforeTheNextOneStartedReachNoTaskOfTheLaterOne() {
        let before = fixture.held()
        let earlier = fixture.named
        fixture.call("finish", ["success": true, "token": earlier])
        #expect(before.ended == [true])
        let task = fixture.held()
        fixture.call("progress", ["done": 5, "total": 30, "token": earlier])
        fixture.call("finish", ["success": true, "token": earlier])
        #expect(task.reports.isEmpty)
        #expect(task.ended.isEmpty)
    }

    @Test func aReportWithoutItsTwoNumbersIsRefusedAndReachesNoTask() {
        let task = fixture.held()
        fixture.call("progress", ["done": 3])
        #expect((fixture.answers.last as? FlutterError)?.code == "bad-arguments")
        #expect(task.reports.isEmpty)
    }

    @Test func aCallTheChannelDoesNotHaveIsAnsweredAsNoneAndAsksNothing() {
        fixture.call("rewind")
        #expect(fixture.answers.count == 1 && fixture.answers[0] == nil)
        #expect(fixture.asked == 0)
    }

    @Test func theSystemTakingItsTimeBackIsToldToDartAsACancel() async {
        let task = fixture.held()
        #expect(fixture.messenger.told.isEmpty)
        await task.expire()
        #expect(fixture.messenger.told == ["cancel"])
        #expect(task.ended.isEmpty)
    }

    @Test func theTaskEndsWithTheContextOfTheFlutterEngineAndNothingIsSentToIt() async {
        let task = fixture.held()
        fixture.messenger.contextGoes()
        await task.expire()
        #expect(task.ended == [false])
        #expect(fixture.messenger.told.isEmpty)
    }

    @Test func anExpiryTheContextGoesUnderIsNotToldToIt() async {
        let task = fixture.held()
        task.sayExpired()
        fixture.messenger.contextGoes()
        await settled()
        #expect(task.ended == [false])
        #expect(fixture.messenger.told.isEmpty)
    }

    @Test func aTaskThatArrivesOnceTheContextIsGoneIsEndedAndNothingIsAnswered() async {
        let task = StandInTask()
        fixture.start()
        fixture.messenger.contextGoes()
        ExportChannel.started(task)
        fixture.postponed.pass(ExportTaskSession.startPatience)
        await settled()
        #expect(task.ended == [false])
        #expect(fixture.answers.isEmpty)
    }

    /// A hot restart runs the new Dart in an isolate of its own, as the first run of an engine does, which is how this
    /// brings a change of isolate about.
    @Test func theTaskEndsWhenFlutterRunsDartInAnotherIsolateAndTheNextDartIsToldNothing() async throws {
        let engine = FlutterEngine(name: "export-isolate", project: nil, allowHeadlessExecution: true)
        fixture.channel?.follow(engine)
        let task = fixture.held()
        #expect(engine.run())
        for _ in 0..<200 where task.ended.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(task.ended == [false])
        await task.expire()
        #expect(fixture.messenger.told.isEmpty)
        engine.destroyContext()
    }

    /// The handler is what keeps the channel, so this is held against a real engine too: a Flutter that kept a handler
    /// past the end of its context would keep the task of an export nobody can end.
    @Test func flutterLetsGoOfTheChannelWithTheContextOfItsEngine() async {
        let engine = FlutterEngine(name: "export-channel", project: nil, allowHeadlessExecution: true)
        #expect(engine.run())
        weak var channel: ExportChannel?
        do {
            let made = ExportChannel(messenger: engine.binaryMessenger, later: { _, _ in }, askForTask: {})
            channel = made
        }
        #expect(channel != nil)
        engine.destroyContext()
        #expect(channel == nil)
    }
}
