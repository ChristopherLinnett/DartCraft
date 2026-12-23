import CraftBridge
import Flutter
import Testing
import UIKit

@testable import Runner
@testable import dart_craft

/// What crosses the bridge's native side, its engines and its threads, with the stand-in engine.
@Suite struct RunnerTests: HostTesting {
    // MARK: what crosses

    @Test func anyMethodCrossesAsUTF8JSONBothWays() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let reply = try await host.request(
            session: theSession, handle: handle, method: "echo", params: json(#"{"é":[1,"ü"]}"#))
        #expect(text(reply) == #"{"é":[1,"ü"]}"#)
    }

    @Test func anMcpLineCrossesAsUTF8AndALineWithNoAnswerIsNil() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        #expect(try await host.mcp(session: theSession, handle: handle, line: json("é")).map(text) == "re:é")
        #expect(try await host.mcp(session: theSession, handle: handle, line: json("")) == nil)
    }

    @Test func recoveryCarriesEveryPartOfTheReport() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let report = try await host.recovery(session: theSession, handle: handle)
        #expect(report.removed == ["removed"] && report.untouched == ["untouched"] && report.journal == ["journal"])
        #expect(report.refused == [RecoveryNoteMessage(path: "refused", reason: "a link")])
        #expect(report.failed == [RecoveryNoteMessage(path: "failed", reason: "busy")])
    }

    // MARK: failures

    @Test(arguments: ["invalidParams", "notFound", "unsupported", "io", "internal", "busy"])
    func eachKindTheParentRefusesWithCrossesAsItsKindWordItsWordsAndItsParts(kind: String) async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail",
                params: json(#"{"kind":"\#(kind)","detail":"the detail"}"#))
        }
        #expect(error?.code == kind)
        #expect(error?.message?.contains("the detail") == true)
        #expect(error?.details as? [String: String] == ["detail": "the detail"])
    }

    /// A GPU failure in words the core knows no reason in is a `deviceError`, as the core reads it.
    @Test func aGpuFailureCrossesWithTheReasonTheCoreReadsInIt() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail",
                params: json(#"{"kind":"gpu","detail":"the detail"}"#))
        }
        #expect(error?.code == "gpu" && error?.message?.contains("the detail") == true)
        #expect(error?.details as? [String: String] == ["detail": "the detail", "reason": "deviceError"])
    }

    @Test func cancelledCarriesNoDetail() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail", params: json(#"{"kind":"cancelled"}"#))
        }
        #expect(error?.code == "cancelled")
        #expect(error?.message?.isEmpty == false)
        #expect((error?.details as? [String: String])?.isEmpty == true)
    }

    @Test func aFailedCommandCarriesItsCommandAndItsStep() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let withStep = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail",
                params: json(#"{"kind":"commandFailed","command":"c.d","step":3}"#))
        }
        #expect(withStep?.code == "commandFailed")
        let parts = withStep?.details as? [String: any Sendable]
        #expect(parts?["command"] as? String == "c.d")
        #expect(parts?["step"] as? Int64 == 3)
        let noStep = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail",
                params: json(#"{"kind":"commandFailed","command":"c.d"}"#))
        }
        #expect((noStep?.details as? [String: any Sendable])?["step"] == nil)
    }

    @Test func aFailureThatIsNoRefusalOfTheParentIsTheInternalKindInItsOwnWords() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail", params: json(#"{"kind":"nothing-like-it"}"#))
        }
        #expect(error?.code == "internal")
        #expect(error?.message?.hasPrefix("the native side failed: ") == true)
    }

    // MARK: the folders the platform answers for itself

    @Test func theCallAnswersTheFoldersTheHostResolvesForItself() async throws {
        #expect(sameFolders(try await host().appDefaultFolders(), .appDefault))
    }

    @Test func theCallAnswersAnotherHostsOwnFoldersNotThisOnes() async throws {
        let here = Folders(
            container: "/here", bundle: nil, config: "/here/config", cache: "/here/cache",
            models: "/here/models", staged: "/here/staged", plugins: nil, fonts: [])
        let there = Folders(
            container: "/there", bundle: "/there/bundle", config: "/there/config", cache: "/there/cache",
            models: "/there/models", staged: "/there/staged", plugins: "/there/plugins", fonts: ["/there/font"])
        #expect(sameFolders(try await host(defaultFolders: { here }).appDefaultFolders(), here))
        #expect(sameFolders(try await host(defaultFolders: { there }).appDefaultFolders(), there))
    }

    @Test func theCallCreatesNothingItAnswers() async throws {
        let room = URL.temporaryDirectory.appending(
            path: "default-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: room) }
        let working = ["config", "cache", "models", "staged"].map {
            room.appending(path: $0, directoryHint: .isDirectory).path
        }
        let folders = Folders(
            container: room.path, bundle: nil, config: working[0], cache: working[1],
            models: working[2], staged: working[3], plugins: nil, fonts: [])
        _ = try await host(defaultFolders: { folders }).appDefaultFolders()
        #expect(try FileManager.default.contentsOfDirectory(atPath: room.path).isEmpty)
    }

    @Test func aStartNamingNoFoldersReadsTheOneResolverTheCallAnswers() async throws {
        let elsewhere = Folders(
            container: "/z", bundle: "/z/bundle", config: "/z/config", cache: "/z/cache", models: "/z/models",
            staged: "/z/staged", plugins: "/z/plugins", fonts: ["/z/font"])
        let host = host(defaultFolders: { elsewhere })
        let answered = try await host.appDefaultFolders()
        #expect(sameFolders(answered, elsewhere))
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let reply = try await host.request(
            session: theSession, handle: handle, method: "startFolders", params: json("{}"))
        let startedIn = try #require(
            JSONSerialization.jsonObject(with: Data(text(reply).utf8)) as? [String: Any])
        #expect(startedIn["container"] as? String == answered.container)
        #expect(startedIn["bundle"] as? String == answered.bundle)
        #expect(startedIn["config"] as? String == answered.config)
        #expect(startedIn["cache"] as? String == answered.cache)
        #expect(startedIn["models"] as? String == answered.models)
        #expect(startedIn["staged"] as? String == answered.staged)
        #expect(startedIn["plugins"] as? String == answered.plugins)
        #expect(startedIn["fonts"] as? [String] == answered.fonts)
    }

    /// Whether `answer` carries each folder of `folders` as its own.
    private func sameFolders(_ answer: FoldersMessage, _ folders: Folders) -> Bool {
        answer.container == folders.container && answer.bundle == folders.bundle
            && answer.config == folders.config && answer.cache == folders.cache
            && answer.models == folders.models && answer.staged == folders.staged
            && answer.plugins == folders.plugins && answer.fonts == folders.fonts
    }

    // MARK: engines

    @Test func anUnknownNounIsRefusedAndNamed() async {
        let error = await failure { _ = try await host().startEngine(noun: "nothing", options: options) }
        #expect(error?.code == "unknown-noun")
        #expect(error?.message == "no Craft plugin registered an engine under \"nothing\"")
    }

    @Test func aSecondStartOfOneNounIsASecondEngineUnderItsOwnHandle() async throws {
        let host = host()
        let first = try await host.startEngine(noun: standInNoun, options: options)
        let second = try await host.startEngine(noun: standInNoun, options: options)
        #expect(first != second)
        #expect(try await host.runningEngines().map(\.handle) == [first, second])
    }

    @Test func registeringANounAgainKeepsTheStarterItHad() async throws {
        let started = StartCount()
        EngineRegistry.register("twice") { _, _ in
            started.add()
            return StandInEngine()
        }
        EngineRegistry.register("twice") { _, _ in fatalError("the second registration replaced the first") }
        _ = try await host().startEngine(noun: "twice", options: options)
        #expect(started.value == 1)
    }

    @Test func aCallOnAHandleThatIsNotRunningIsNotStarted() async throws {
        let host = host()
        let unknown = await failure {
            _ = try await host.request(session: theSession, handle: 404, method: "echo", params: json("{}"))
        }
        #expect(unknown?.code == "not-started")
        #expect(unknown?.message == "no engine is running under handle 404")
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        try await host.shutDown(handle: handle)
        let after = await failure {
            _ = try await host.request(session: theSession, handle: handle, method: "echo", params: json("{}"))
        }
        #expect(after?.code == "not-started")
        // The parent's engine answers a second shut down with success, and so does the bridge for an engine it ended.
        try await host.shutDown(handle: handle)
    }

    @Test func aHostAskedAgainAfterARestartOfDartFindsItsEnginesUnderTheSameHandles() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let found = try await host.runningEngines()
        #expect(found.count == 1 && found[0].handle == handle && found[0].noun == standInNoun)
        #expect(
            text(
                try await host.request(
                    session: theSession, handle: found[0].handle, method: "echo", params: json("{}")
                ))
                == "{}")
    }

    @Test func twoFlutterEnginesInOneProcessEachEndOnlyTheirOwnEnginesWhenTheyDetach() async throws {
        let first = host()
        let second = host()
        let ofFirst = try await first.startEngine(noun: standInNoun, options: options)
        let ofSecond = try await second.startEngine(noun: standInNoun, options: options)
        #expect(ofFirst != ofSecond)
        await first.detach().value
        let gone = await failure {
            _ = try await first.request(session: theSession, handle: ofFirst, method: "echo", params: json("{}"))
        }
        #expect(gone?.code == "not-started")
        #expect(
            text(try await second.request(session: theSession, handle: ofSecond, method: "echo", params: json("{}")))
                == "{}")
        // The registry is the process's: the detach took no starter.
        _ = try await host().startEngine(noun: standInNoun, options: options)
    }

    @Test func aDetachEndsTheEnginesTheHostStarted() async throws {
        let watched = WatchedEngines()
        EngineRegistry.register("watched") { _, _ in watched.make() }
        let host = host()
        _ = try await host.startEngine(noun: "watched", options: options)
        #expect(watched.engine?.isShutDown == false)
        await host.detach().value
        #expect(watched.engine?.isShutDown == true)
        #expect(try await host.runningEngines().isEmpty)
    }

    @Test func aStartAfterTheDetachIsRefused() async {
        let host = host()
        await host.detach().value
        let error = await failure { _ = try await host.startEngine(noun: standInNoun, options: options) }
        #expect(error?.code == "not-started")
    }

    // MARK: threads

    /// No body is on the main thread even when the call is made from it: the host's methods are nonisolated, and
    /// what a body does without suspending is where a main-actor isolation would show. That is the folders a start
    /// asks for, the encoding of a reply and of a line, and the engine's `recovery`, which the start reads once and a call of it reads again.
    @Test @MainActor func theBodyRunsOffTheMainThread() async throws {
        let watched = WatchedEngines()
        EngineRegistry.register("main-watch") { _, _ in watched.make() }
        let onMain = Recorded()
        let host = CraftBridgeHost(
            defaultFolders: {
                onMain.add(Thread.isMainThread)
                return .appDefault
            },
            encodeReply: {
                onMain.add(Thread.isMainThread)
                return Data($0.utf8)
            })
        let handle = try await host.startEngine(noun: "main-watch", options: options)
        #expect(Thread.isMainThread)
        #expect(watched.engine?.recoveryRanOnMain == false, "the report the start reads")
        _ = try await host.request(session: theSession, handle: handle, method: "echo", params: json("{}"))
        _ = try await host.mcp(session: theSession, handle: handle, line: json("line"))
        _ = try await host.recovery(session: theSession, handle: handle)
        #expect(onMain.values == [false, false, false])
        #expect(watched.engine?.recoveryRanOnMain == false)
    }

    @Test func twoHundredMillisecondCallsToTwoEnginesRunTogether() async throws {
        let host = host()
        let first = try await host.startEngine(noun: standInNoun, options: options)
        let second = try await host.startEngine(noun: standInNoun, options: options)
        let clock = ContinuousClock()
        let took = try await clock.measure {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for handle in [first, second] {
                    group.addTask {
                        _ = try await host.request(
                            session: theSession, handle: handle, method: "work", params: json(#"{"ms":200}"#))
                    }
                }
                try await group.waitForAll()
            }
        }
        #expect(took < .milliseconds(300))
    }

    @Test func aOneKilobyteCallAnswersAtOnceWhileATenMegabyteReplyIsBeingEncoded() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let large = json(#"{"bytes":10000000}"#)
        _ = try await host.request(session: theSession, handle: handle, method: "big", params: large)
        let small = json(#"{"s":"\#(String(repeating: "y", count: 1000))"}"#)
        var fastest = Duration.seconds(10)
        for _ in 0..<5 {
            async let big = host.request(session: theSession, handle: handle, method: "big", params: large)
            fastest = min(
                fastest,
                try await ContinuousClock().measure {
                    _ = try await host.request(session: theSession, handle: handle, method: "echo", params: small)
                })
            _ = try await big
        }
        #expect(fastest < .milliseconds(50))
    }
}

private final class StartCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private final class WatchedEngines: @unchecked Sendable {
    private let lock = NSLock()
    private var made: StandInEngine?
    func make() -> StandInEngine {
        let engine = StandInEngine()
        lock.withLock { made = engine }
        return engine
    }
    var engine: StandInEngine? { lock.withLock { made } }
}
