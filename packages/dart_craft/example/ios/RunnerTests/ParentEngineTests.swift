import CraftBridge
import Foundation
import Testing

@testable import dart_craft

/// What a stand-in door was asked, in order, from whichever thread asked.
private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var held = Held()

    fileprivate struct Held {
        var requests: [Pair] = []
        var mcps: [String] = []
        var frames: [(params: String, format: PixelFormat)] = []
        var jobs: [Pair] = []
        var jobsHeld: [Pair] = []
        var systemHeld: [Bool] = []
        var recoveries = 0
        var shutDowns = 0
        var cancels = 0
        var total = 0
    }

    struct Pair: Equatable {
        var method: String
        var params: String
    }

    var requests: [Pair] { lock.withLock { held.requests } }
    var mcps: [String] { lock.withLock { held.mcps } }
    var frames: [(params: String, format: PixelFormat)] { lock.withLock { held.frames } }
    var jobs: [Pair] { lock.withLock { held.jobs } }
    /// The jobs started held by a task of the system.
    var jobsHeld: [Pair] { lock.withLock { held.jobsHeld } }
    /// What the parent was told of the system's hold on its jobs, after their starts.
    var systemHeld: [Bool] { lock.withLock { held.systemHeld } }
    var recoveries: Int { lock.withLock { held.recoveries } }
    var shutDowns: Int { lock.withLock { held.shutDowns } }
    var cancels: Int { lock.withLock { held.cancels } }
    /// Every call the door answered, of any of the six.
    var total: Int { lock.withLock { held.total } }

    func note(_ change: (inout Held) -> Void) {
        lock.withLock {
            change(&held)
            held.total += 1
        }
    }

    /// Notes a cancel, which is no call of the door's six.
    func cancelled() { lock.withLock { held.cancels += 1 } }

    /// Notes a word of the system's hold, which is none either.
    func told(systemHeld: Bool) { lock.withLock { held.systemHeld.append(systemHeld) } }
}

/// What a call of a door nobody gave an answer for is answered with.
private let unexpected = CraftError.Internal(detail: "a call the test did not expect")

/// A stand-in for the parent's engine door: it notes every call and answers as the test says, and a call the test
/// gave no answer for fails.
private func door(
    _ calls: Calls,
    request: @escaping ParentEngineDoor.RequestCall = { _, _ in throw unexpected },
    mcp: @escaping ParentEngineDoor.McpCall = { _ in throw unexpected },
    frame: @escaping ParentEngineDoor.FrameCall = { _, _ in throw unexpected },
    job: @escaping ParentEngineDoor.ParentJobCall = { _, _, _ in throw unexpected },
    jobHeld: ParentEngineDoor.ParentJobCall? = nil,
    recovery: @escaping ParentEngineDoor.RecoveryCall = { throw unexpected },
    shutDown: @escaping ParentEngineDoor.ShutDownCall = { throw unexpected }
) -> ParentEngineDoor {
    var held: ParentEngineDoor.ParentJobCall?
    if let jobHeld {
        held = { method, params, progress in
            calls.note { $0.jobsHeld.append(.init(method: method, params: params)) }
            return try await jobHeld(method, params, progress)
        }
    }
    return ParentEngineDoor(
        request: { method, params in
            calls.note { $0.requests.append(.init(method: method, params: params)) }
            return try await request(method, params)
        },
        mcp: { line in
            calls.note { $0.mcps.append(line) }
            return try await mcp(line)
        },
        frame: { params, format in
            calls.note { $0.frames.append((params, format)) }
            return try await frame(params, format)
        },
        parentJob: { method, params, progress in
            calls.note { $0.jobs.append(.init(method: method, params: params)) }
            return try await job(method, params, progress)
        },
        recovery: {
            calls.note { $0.recoveries += 1 }
            return try recovery()
        },
        shutDown: {
            calls.note { $0.shutDowns += 1 }
            try await shutDown()
        },
        parentJobHeld: held)
}

/// A job that answers `answer` at once.
private func answering(_ answer: String, calls: Calls) -> ParentJob {
    ParentJob(cancel: { calls.cancelled() }, result: { answer }, systemHeld: { calls.told(systemHeld: $0) })
}

/// Waits, for at most five seconds, until `done` says so.
private func waitUntil(_ done: @Sendable () -> Bool) async {
    for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
}

/// The bytes of `text`: the adapter hands a text on spelt as it was, which `==` on a `String` does not compare, since
/// it holds two spellings of one letter equal.
private func utf8(_ text: String) -> [UInt8] { Array(text.utf8) }

/// JSON as an engine or Dart may write it, each of which a reader and a writer of JSON on the way would change.
private let writtenJSON = [
    // A whole number written with a point keeps it, so Dart holds a double as it does on Android.
    "2.0", "-0.0", #"{"duration":100.0,"opacity":1.0}"#, "[3,0.5,1000000,2.50]",
    // Keys keep the engine's order, which is not alphabetical here.
    #"{"b":1,"a":2,"B":3,"aa":{"z":1,"y":2}}"#,
    // Whole numbers above 2 to the power 53 keep every digit and never take the exponent form, and one no `Double`
    // holds stays as it was.
    "9007199254740993", "9007199254740994", "18446744073709551616", "-9007199254740993", "1e23", "1E+2", "1e400",
    // What JSON holds beside numbers.
    "null", "true", "false", "{}", "[]", #"{"a":[{"b":[[],{},null]},[[[1]]]],"c":{"d":{"e":{"f":false}}}}"#,
    // Text with quotes, backslashes, line breaks, characters outside ASCII, slashes and escapes, as it was written.
    #""say \"hi\" \\ then\nnew line\ttab é 日本語 😀 \u0001 é /tmp/a/b.mp4 \/""#,
    // A letter spelt both ways, with a combining accent and as one character: a text normalised to either form
    // changes the other.
    #"{"decomposed":"Cafe\#u{301}","composed":"Caf\#u{e9}"}"#,
    // The white space the engine wrote, and the order of a duplicated key.
    "{ \"a\" : 1 ,\n \"a\" : 2 }", "[3, 0.5]",
]

/// Text that is not JSON, the trailing comma Apple's decoder reads among it.
private let notJSON = ["", "{", "not json", #"{"a":}"#, "{'a':1}", "NaN", "[1,]", #"{"a":1,}"#]

/// The adapter that turns the parent's engine door into the engine the bridge calls, held by a stand-in door written
/// here: no Craft app's engine is started.
@Suite struct ParentEngineTests {
    private let calls = Calls()

    /// What the adapter answers a request and a job with when the door answers each with `text`.
    private func replies(to text: String) async throws -> (request: String, job: String) {
        let engine = door(calls, request: { _, _ in text }, job: { _, _, _ in answering(text, calls: calls) })
            .asBridgeEngine()
        return (
            try await engine.request("exec", params: "{}"),
            try await engine.job("export", params: "{}", progress: { _, _, _ in })
        )
    }

    // MARK: requests and their replies

    @Test func aRequestCrossesAsTheMethodAndItsParametersTextAndAnswersTheReplyTextAsItIs() async throws {
        let params = #"{"command":"comp.new","params":{"width":64,"fps":29.97,"tags":["a",null,true]}}"#
        let engine = door(calls, request: { _, _ in #"{"id":7,"name":"Card"}"# }).asBridgeEngine()
        let text = try await engine.request("exec", params: params)
        #expect(calls.requests == [.init(method: "exec", params: params)])
        #expect(text == #"{"id":7,"name":"Card"}"#)
    }

    @Test func aReplyIsTheEnginesTextByteForByteWhateverItHolds() async throws {
        for text in writtenJSON {
            let (request, job) = try await replies(to: text)
            #expect(utf8(request) == utf8(text), "request \(text)")
            #expect(utf8(job) == utf8(text), "job \(text)")
        }
    }

    @Test func aReplyThatIsNoJSONIsHandedOnToo() async throws {
        // Reading a reply is Dart's, which refuses it with the typed error the bridge gives; the adapter reads none.
        for text in notJSON + ["oops"] {
            let (request, job) = try await replies(to: text)
            #expect(utf8(request) == utf8(text), "request \(text)")
            #expect(utf8(job) == utf8(text), "job \(text)")
        }
    }

    @Test func parametersReachTheDoorExactlyAsGiven() async throws {
        let picture = FrameBytes(width: 1, height: 1, format: .png, data: Data([9]))
        let engine = door(
            calls, request: { _, _ in "null" }, frame: { _, _ in picture },
            job: { _, _, _ in answering("null", calls: calls) }
        ).asBridgeEngine()
        let texts = writtenJSON + notJSON
        for text in texts {
            _ = try await engine.request("exec", params: text)
            _ = try await engine.frame(params: text, format: .png)
            _ = try await engine.job("export", params: text, progress: { _, _, _ in })
        }
        #expect(calls.requests.map { utf8($0.params) } == texts.map(utf8), "requests")
        #expect(calls.frames.map { utf8($0.params) } == texts.map(utf8), "frames")
        #expect(calls.jobs.map { utf8($0.params) } == texts.map(utf8), "jobs")
    }

    @Test func textThatIsNotJSONIsRefusedByTheDoorAndTheAdaptersAnswerIsTheDoorsOwn() async throws {
        // The engine refuses text that is not JSON with the typed error Kotlin's engine gives; the adapter holds no
        // reader of its own, so the error is the door's.
        let refusal = CraftError.InvalidParams(detail: "the parameters are not JSON")
        let engine = door(
            calls, request: { _, _ in throw refusal }, frame: { _, _ in throw refusal },
            job: { _, _, _ in throw refusal }
        ).asBridgeEngine()
        for text in notJSON {
            await #expect(throws: refusal, "request \(text)") { try await engine.request("exec", params: text) }
            await #expect(throws: refusal, "frame \(text)") {
                try await engine.frame(params: text, format: .bgra8Premultiplied)
            }
            await #expect(throws: refusal, "job \(text)") {
                try await engine.job("export", params: text, progress: { _, _, _ in })
            }
        }
        // Each reached the door as it was, to be refused there.
        #expect(calls.requests.map(\.params) == notJSON)
        #expect(calls.frames.map(\.params) == notJSON)
        #expect(calls.jobs.map(\.params) == notJSON)
    }

    // MARK: MCP

    @Test func anMCPLineAndItsReplyCrossAsTheyAreAndNoReplyIsNil() async throws {
        let engine = door(calls, mcp: { $0.contains("notifications") ? nil : "re:" + $0 }).asBridgeEngine()
        #expect(try await engine.mcp(#"{"id":1}"#) == #"re:{"id":1}"#)
        #expect(try await engine.mcp(#"{"method":"notifications/initialized"}"#) == nil)
        // A line is the transport's, not a request's: text that is no JSON is the engine's to answer.
        #expect(try await engine.mcp("not json") == "re:not json")
        #expect(calls.mcps == [#"{"id":1}"#, #"{"method":"notifications/initialized"}"#, "not json"])
    }

    // MARK: frames

    @Test func aFrameIsAskedForInEachFormatAndAnsweredWithTheSizeTheFormatAndTheSameBytes() async throws {
        let pairs: [(EngineFrameFormat, PixelFormat)] = [
            (.png, .png), (.rgba8Straight, .rgba8Straight), (.bgra8Premultiplied, .bgra8Premultiplied),
        ]
        let bytes = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for (asked, parents) in pairs {
            let engine = door(
                calls, frame: { _, _ in FrameBytes(width: 32, height: 32, format: parents, data: bytes) }
            ).asBridgeEngine()
            let frame = try await engine.frame(params: #"{"comp":"Card","time":1.5}"#, format: asked)
            #expect(calls.frames.last?.format == parents)
            #expect(calls.frames.last?.params == #"{"comp":"Card","time":1.5}"#)
            #expect(frame == EngineFrame(width: 32, height: 32, format: asked, data: bytes))
            // The pixels are the ones the parent made, not a copy of them.
            let same = frame.data.withUnsafeBytes { made in
                bytes.withUnsafeBytes { given in made.baseAddress == given.baseAddress }
            }
            #expect(same, "\(asked)")
        }
        #expect(calls.frames.count == 3)
    }

    @Test func theFramesFormatIsTheOneTheDoorAnsweredNotTheOneAsked() async throws {
        let engine = door(
            calls, frame: { _, _ in FrameBytes(width: 1, height: 2, format: .rgba8Straight, data: Data(count: 8)) }
        ).asBridgeEngine()
        let frame = try await engine.frame(params: "{}", format: .bgra8Premultiplied)
        #expect(frame.format == .rgba8Straight && frame.width == 1 && frame.height == 2)
    }

    // MARK: jobs

    @Test func aJobHearsItsProgressAndAnswersItsResultTextAsItIs() async throws {
        let heard = Heard()
        let engine = door(
            calls,
            job: { _, _, progress in
                progress(1, 4, 3.5)
                progress(4, 4, nil)
                return answering(#"{"rendered":true,"frames":120.0}"#, calls: calls)
            }
        ).asBridgeEngine()
        let text = try await engine.job(
            "export", params: #"{"output":"/tmp/a.mp4"}"#, progress: { heard.add($0, $1, $2) })
        #expect(calls.jobs == [.init(method: "export", params: #"{"output":"/tmp/a.mp4"}"#)])
        #expect(text == #"{"rendered":true,"frames":120.0}"#)
        #expect(heard.all == [Report(1, 4, 3.5), Report(4, 4, nil)])
        #expect(calls.cancels == 0)
    }

    @Test func cancellingTheTaskThatAwaitsAJobCancelsTheParentsJobAndTheCallThrowsCancelled() async throws {
        let stopped = Flag()
        let engine = door(
            calls,
            job: { _, _, _ in
                ParentJob(
                    cancel: {
                        calls.cancelled()
                        stopped.raise()
                    },
                    result: {
                        // The parent's job reads its cancel at its next report, so it ends a moment after the cancel.
                        await waitUntil { stopped.isRaised }
                        if stopped.isRaised { throw CraftError.Cancelled }
                        throw CraftError.Internal(detail: "the job was never cancelled")
                    },
                    systemHeld: { _ in })
            }
        ).asBridgeEngine()
        let task = Task { try await engine.job("export", params: "{}", progress: { _, _, _ in }) }
        await waitUntil { calls.jobs.count == 1 }
        #expect(calls.cancels == 0)
        task.cancel()
        await #expect(throws: CraftError.Cancelled) { try await task.value }
        #expect(calls.cancels >= 1)
    }

    /// The parent's `ExportJob` cannot be made here, so the door a plugin builds is held up to the job it would answer:
    /// the call is handed the job's method, its parameters and its progress, and what it throws is the job's failure.
    @Test func theJobCallAPluginHandsOverHearsTheMethodItsParametersAndItsProgress() async throws {
        let heard = Heard()
        let engine = ParentEngineDoor(
            request: { _, _ in throw unexpected }, mcp: { _ in throw unexpected },
            frame: { _, _ in throw unexpected },
            job: { [calls] method, params, progress in
                calls.note { $0.jobs.append(.init(method: method, params: params)) }
                progress(1, 2, nil)
                throw CraftError.Unsupported(detail: "no such job")
            },
            recovery: { throw unexpected }, shutDown: { throw unexpected }
        ).asBridgeEngine()
        await #expect(throws: CraftError.Unsupported(detail: "no such job")) {
            try await engine.job("export", params: #"{"output":"/tmp/a.mp4"}"#, progress: { heard.add($0, $1, $2) })
        }
        #expect(calls.jobs == [.init(method: "export", params: #"{"output":"/tmp/a.mp4"}"#)])
        #expect(heard.all == [Report(1, 2, nil)])
    }

    // MARK: jobs a task of the system holds

    @Test func aJobStartedHeldIsStartedThroughTheHeldCallAndAnyOtherThroughThePlainOne() async throws {
        let heard = Heard()
        let started: ParentEngineDoor.ParentJobCall = { [calls] method, _, progress in
            progress(1, 1, nil)
            return answering(#""\#(method)""#, calls: calls)
        }
        let engine = door(calls, job: started, jobHeld: started).asBridgeEngine()
        for (method, held) in [("export", true), ("template.render", false)] {
            let text = try await engine.job(
                method, params: #"{"output":"\#(method)"}"#, hold: SystemHold(fromTheStart: held),
                progress: { heard.add($0, $1, $2) })
            #expect(text == #""\#(method)""#)
        }
        _ = try await engine.job("contentFill.generate", params: "{}", progress: { heard.add($0, $1, $2) })
        #expect(calls.jobsHeld == [.init(method: "export", params: #"{"output":"export"}"#)])
        #expect(
            calls.jobs == [
                .init(method: "template.render", params: #"{"output":"template.render"}"#),
                .init(method: "contentFill.generate", params: "{}"),
            ])
        #expect(heard.all == Array(repeating: Report(1, 1, nil), count: 3))
        // How a job was started is the start's to say, and no word after it.
        #expect(calls.systemHeld.isEmpty)
    }

    @Test func eachWordOfAJobsHoldReachesTheParentOnceInTheOrderItWasSaidWhetherTheJobHasStartedOrNot() async throws {
        let (asked, start, end) = (Word(), Word(), Word())
        let engine = door(
            calls,
            job: { [calls] _, _, _ in
                asked.say()
                await start.heard()
                return ParentJob(
                    cancel: {},
                    result: {
                        await end.heard()
                        return "{}"
                    },
                    systemHeld: { calls.told(systemHeld: $0) })
            }
        ).asBridgeEngine()
        let hold = SystemHold(fromTheStart: false, waiting: [true])
        async let answer = engine.job("export", params: "{}", hold: hold, progress: { _, _, _ in })
        // The parent has been asked for the job and has not answered it: there is no job to say a word of yet.
        await asked.heard()
        await hold.say(held: false)
        #expect(calls.systemHeld.isEmpty)
        start.say()
        await waitUntil { calls.systemHeld.count == 2 }
        await hold.say(held: true)
        #expect(calls.systemHeld == [true, false, true])
        end.say()
        #expect(try await answer == "{}")
        #expect(calls.systemHeld == [true, false, true])
    }

    @Test func aJobStartedHeldOnADoorWithoutTheHeldCallIsAJobLikeAnyOther() async throws {
        let engine = door(calls, job: { [calls] _, _, _ in answering("{}", calls: calls) }).asBridgeEngine()
        let hold = SystemHold(fromTheStart: true)
        #expect(try await engine.job("export", params: "{}", hold: hold, progress: { _, _, _ in }) == "{}")
        #expect(calls.jobs == [.init(method: "export", params: "{}")])
    }

    /// A held start with no controller to take the hold back again is half of an offer, so it is not used. The parent's
    /// controller cannot be made here: `effects_dart`'s `SystemHoldTests` hold both halves, over a real engine.
    @Test func aPluginThatHandsOverTheHeldStartWithoutTheControllerHasItsJobsStartedPlain() async throws {
        let engine = ParentEngineDoor(
            request: { _, _ in throw unexpected }, mcp: { _ in throw unexpected },
            frame: { _, _ in throw unexpected }, job: { _, _, _ in throw CraftError.Unsupported(detail: "plain") },
            recovery: { throw unexpected }, shutDown: { throw unexpected },
            jobHeld: { _, _, _ in throw CraftError.Unsupported(detail: "held") }
        ).asBridgeEngine()
        await #expect(throws: CraftError.Unsupported(detail: "plain")) {
            try await engine.job(
                "export", params: "{}", hold: SystemHold(fromTheStart: true), progress: { _, _, _ in })
        }
    }

    // MARK: recovery and shut down

    @Test func theRecoveryReportCrossesFieldByField() async throws {
        let engine = door(
            calls,
            recovery: {
                Recovery(
                    removed: ["r1", "r2"], untouched: ["u1"],
                    refused: [RecoveryNote(path: "/out", reason: "outside the container")],
                    failed: [
                        RecoveryNote(path: "/stuck", reason: "read-only"), RecoveryNote(path: "/x", reason: "busy"),
                    ],
                    journal: ["j1", "j2", "j3"])
            }
        ).asBridgeEngine()
        #expect(
            try engine.recovery()
                == EngineRecovery(
                    removed: ["r1", "r2"], untouched: ["u1"],
                    refused: [EngineRecoveryNote(path: "/out", reason: "outside the container")],
                    failed: [
                        EngineRecoveryNote(path: "/stuck", reason: "read-only"),
                        EngineRecoveryNote(path: "/x", reason: "busy"),
                    ],
                    journal: ["j1", "j2", "j3"]))
        #expect(calls.recoveries == 1)
    }

    @Test func aShutDownReachesTheDoorOnce() async throws {
        let engine = door(calls, shutDown: {}).asBridgeEngine()
        try await engine.shutDown()
        #expect(calls.shutDowns == 1)
        #expect(calls.total == 1)
    }

    @Test func thePreviewRequestsAPluginGivesAnswerAPreviewBesideEveryCallOfTheDoor() async throws {
        struct Requests: PreviewRequests {
            func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams {
                PreviewParams(
                    params: "\(source.count) \(seconds) \(width) \(height)", contentWidth: 3, contentHeight: 4)
            }
        }
        let frameBytes = FrameBytes(width: 1, height: 1, format: .png, data: Data([9]))
        let open = door(
            calls, request: { _, _ in "5" }, mcp: { _ in "pong" }, frame: { _, _ in frameBytes },
            job: { _, _, _ in answering("6", calls: calls) },
            recovery: { Recovery(removed: [], untouched: [], refused: [], failed: [], journal: []) }, shutDown: {})
        #expect(open.asBridgeEngine() as? any PreviewRequests == nil)
        let engine = open.asBridgeEngine(previewRequests: Requests())
        let requests = try #require(engine as? any PreviewRequests)
        let asked = try await requests.previewParams(source: Data([1, 2]), seconds: 0.5, width: 30, height: 40)
        #expect(asked.params == "2 0.5 30 40")
        // Requests that know no turn answer one asked on a turn all the same.
        let onATurn = try await requests.previewParams(
            source: Data([1, 2]), seconds: 0.5, width: 30, height: 40, turn: .unlessBusy)
        #expect(onATurn.params == asked.params)
        #expect(asked.contentWidth == 3)
        #expect(asked.contentHeight == 4)
        #expect(try await engine.request("exec", params: "{}") == "5")
        #expect(try await engine.mcp("ping") == "pong")
        #expect(try await engine.frame(params: "{}", format: .png).data == Data([9]))
        #expect(try await engine.job("export", params: "{}", progress: { _, _, _ in }) == "6")
        #expect(try engine.recovery() == EngineRecovery())
        try await engine.shutDown()
        #expect(calls.total == 6)
    }

    @Test func anEngineAnsweredAsAPreviewingOneAsksItsOwnMethodForARequest() async throws {
        let reply = #"{"requestText":"the request text","contentWidth":3,"contentHeight":4}"#
        let engine = door(calls, request: { _, _ in reply }).asPreviewingBridgeEngine()
        let requests = try #require(engine as? any PreviewRequests)
        let asked = try await requests.previewParams(source: Data("{}".utf8), seconds: 0.5, width: 10, height: 20)
        #expect(asked.params == "the request text" && asked.contentWidth == 3 && asked.contentHeight == 4)
        #expect(
            calls.requests == [.init(method: "previewRequest", params: #"{"time":0.5,"width":10,"height":20}"#)])
        #expect(try await engine.request("exec", params: "{}") == reply)
        #expect(calls.total == 2)
    }

    @Test func theGPUChoiceIsTheParentsOwnName() {
        #expect(EngineGpu.preferred.parentChoice == .preferred)
        #expect(EngineGpu.cpuOnly.parentChoice == .cpuOnly)
    }

    // MARK: failures

    private static let failures: [CraftError] = [
        .InvalidParams(detail: "bad key"), .CommandFailed(command: "comp.new", detail: "no name", step: 2),
        .CommandFailed(command: "comp.new", detail: "no name", step: nil), .NotFound(detail: "no layer"),
        .Unsupported(detail: "not here"), .Cancelled, .Io(detail: "disk full"), .Gpu(detail: "lost"),
        .Internal(detail: "closed"),
    ]

    @Test(arguments: failures) func everyFailureTheDoorThrowsReachesTheBridgeUnchanged(failure: CraftError) async throws
    {
        let engine = door(
            calls,
            request: { _, _ in throw failure },
            mcp: { _ in throw failure },
            frame: { _, _ in throw failure },
            job: { method, _, _ in
                if method == "fails-to-start" { throw failure }
                return ParentJob(cancel: {}, result: { throw failure }, systemHeld: { _ in })
            },
            recovery: { throw failure },
            shutDown: { throw failure }
        ).asBridgeEngine()
        await #expect(throws: failure) { try await engine.request("exec", params: "{}") }
        await #expect(throws: failure) { try await engine.mcp("line") }
        await #expect(throws: failure) { try await engine.frame(params: "{}", format: .png) }
        await #expect(throws: failure) {
            try await engine.job("fails-to-start", params: "{}", progress: { _, _, _ in })
        }
        await #expect(throws: failure) {
            try await engine.job("fails-in-the-job", params: "{}", progress: { _, _, _ in })
        }
        #expect(throws: failure) { try engine.recovery() }
        await #expect(throws: failure) { try await engine.shutDown() }
    }

    @Test func aFailureThatIsNoCraftErrorIsRethrownAsItIsToo() async throws {
        struct Odd: Error, Equatable { var word: String }
        let engine = door(calls, request: { _, _ in throw Odd(word: "odd") }, shutDown: { throw Odd(word: "end") })
            .asBridgeEngine()
        await #expect(throws: Odd(word: "odd")) { try await engine.request("exec", params: "{}") }
        await #expect(throws: Odd(word: "end")) { try await engine.shutDown() }
    }
}

/// One report of a job's progress.
private struct Report: Equatable {
    var done: UInt64
    var total: UInt64
    var secondsLeft: Double?

    init(_ done: UInt64, _ total: UInt64, _ secondsLeft: Double?) {
        self.done = done
        self.total = total
        self.secondsLeft = secondsLeft
    }
}

/// What a progress handler was told, from the engine's thread.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [Report] = []

    func add(_ done: UInt64, _ total: UInt64, _ secondsLeft: Double?) {
        lock.withLock { reports.append(Report(done, total, secondsLeft)) }
    }

    var all: [Report] { lock.withLock { reports } }
}

/// A word one thread says and another reads.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    func raise() { lock.withLock { raised = true } }

    var isRaised: Bool { lock.withLock { raised } }
}
