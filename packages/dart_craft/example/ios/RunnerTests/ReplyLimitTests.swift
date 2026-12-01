import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// The largest reply the bridge carries, and the typed error above it, with the stand-in engine.
@Suite struct ReplyLimitTests: HostTesting {
    private let encoded = Encoded()

    /// A host that counts the replies it makes bytes of: a refused reply is never one of them.
    private func counting() -> CraftBridgeHost {
        let encoded = encoded
        return host(encode: {
            encoded.add()
            return Data($0.utf8)
        })
    }

    /// The words the bridge refuses a reply of `size` bytes with.
    private func words(_ size: Int) -> String {
        "the reply is \(size) bytes, over the \(maxReplyBytes) bytes the bridge carries"
    }

    // MARK: a request

    @Test func aReplyOfExactlyTheLimitCrosses() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        // The stand-in's reply is the letters between two quotes.
        let reply = try await host.request(
            session: theSession, handle: handle, method: "big", params: json(#"{"bytes":\#(maxReplyBytes - 2)}"#))
        #expect(reply.byteLength == Int64(maxReplyBytes))
    }

    @Test func aReplyOneByteOverTheLimitIsRefusedByNameSizeAndLimitAndNeverCopied() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "big", params: json(#"{"bytes":\#(maxReplyBytes - 1)}"#))
        }
        #expect(error?.code == "reply-too-large")
        #expect(error?.message == words(maxReplyBytes + 1))
        let parts = error?.details as? [String: Int64]
        #expect(parts == ["size": Int64(maxReplyBytes + 1), "limit": Int64(maxReplyBytes)])
        #expect(encoded.count == 0)
    }

    @Test func aCommandWhoseReplyIsRefusedHasStillChangedTheDocument() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "edit", params: json(#"{"bytes":\#(maxReplyBytes * 2)}"#))
        }
        #expect(error?.code == "reply-too-large")
        let edits = try await host.request(session: theSession, handle: handle, method: "edits", params: json("{}"))
        #expect(text(edits) == #"{"edits":1}"#)
    }

    @Test func theEngineGoesOnAfterARefusalAndTheNextCallAnswers() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        _ = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "big", params: json(#"{"bytes":\#(maxReplyBytes * 2)}"#))
        }
        let reply = try await host.request(
            session: theSession, handle: handle, method: "echo", params: json(#"{"after":true}"#))
        #expect(text(reply) == #"{"after":true}"#)
        #expect(encoded.count == 1)
    }

    @Test func aReplyIsHeldToItsBytesNotToItsCharacters() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        // Two bytes a letter: under the limit in characters, and over it in bytes.
        let letters = maxReplyBytes / 2
        let params = #"{"a":"\#(String(repeating: "é", count: letters + 1))"}"#
        let size = params.utf8.count
        #expect(params.count < maxReplyBytes && size > maxReplyBytes)
        let error = await failure {
            _ = try await host.request(session: theSession, handle: handle, method: "echo", params: json(params))
        }
        #expect(error?.message == words(size))
        let fits = #"{"a":"\#(String(repeating: "é", count: letters - 10))"}"#
        let reply = try await host.request(session: theSession, handle: handle, method: "echo", params: json(fits))
        #expect(reply.byteLength == Int64(fits.utf8.count))
    }

    // MARK: an mcp line

    @Test func anMcpReplyOverTheLimitIsRefusedAsARequestsIs() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        // The stand-in answers `re:` and the line.
        let atLimit = String(repeating: "x", count: maxReplyBytes - 3)
        #expect(
            try await host.mcp(session: theSession, handle: handle, line: json(atLimit))?.byteLength
                == Int64(maxReplyBytes))
        let encodedBefore = encoded.count
        let error = await failure {
            _ = try await host.mcp(session: theSession, handle: handle, line: json(atLimit + "x"))
        }
        #expect(error?.code == "reply-too-large")
        #expect(error?.message == words(maxReplyBytes + 1))
        #expect(encoded.count == encodedBefore)
    }

    // MARK: a job's result

    @Test func aJobsResultOverTheLimitFailsTheJobsOwnCallAndTheAnswerIsTheSameWhenItIsJoined() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        let error = await failure {
            _ = try await host.runJob(
                session: theSession, handle: handle, job: job, method: "big",
                params: json(#"{"bytes":\#(maxReplyBytes - 1)}"#))
        }
        #expect(error?.code == "reply-too-large")
        #expect(error?.message == words(maxReplyBytes + 1))
        #expect(encoded.count == 0)
        // A Dart that restarted joins the job the host still holds, and is told the same.
        let joined = await failure { _ = try await host.awaitJob(session: theSession, job: job) }
        #expect(joined?.message == words(maxReplyBytes + 1))
        #expect(encoded.count == 0)
        try await host.forgetJob(job: job)
        let next = try await host.reserveJob()
        let reply = try await host.runJob(
            session: theSession, handle: handle, job: next, method: "echo", params: json("{}"))
        #expect(text(reply) == "{}")
    }

    @Test func aJobsResultOfExactlyTheLimitCrosses() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        let reply = try await host.runJob(
            session: theSession, handle: handle, job: job,
            method: "big", params: json(#"{"bytes":\#(maxReplyBytes - 2)}"#)
        )
        #expect(reply.byteLength == Int64(maxReplyBytes))
    }

    // MARK: a failure's words

    private var cut: String { " [cut: a failure's text crosses as at most \(maxFailureTextBytes) bytes]" }

    @Test func everyTextOfAFailureIsHeldToItsLimitAndTheFailureKeepsItsKindAndStep() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let long = String(repeating: "é", count: maxFailureTextBytes)
        let error = await failure {
            _ = try await host.request(
                session: theSession, handle: handle, method: "fail",
                params: json(#"{"kind":"commandFailed","detail":"\#(long)","command":"\#(long)","step":3}"#))
        }
        #expect(error?.code == "commandFailed")
        let parts = error?.details as? [String: any Sendable]
        #expect(parts?["step"] as? Int64 == 3)
        for text in [error?.message, parts?["detail"] as? String, parts?["command"] as? String] {
            #expect(text?.hasSuffix(cut) == true)
            #expect((text?.utf8.count ?? .max) <= maxFailureTextBytes)
        }
    }

    @Test func aJobsFailureIsHeldTooAndReadsTheSameWhenItIsJoined() async throws {
        let host = host()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        let long = String(repeating: "x", count: maxFailureTextBytes * 2)
        let ran = await failure {
            _ = try await host.runJob(
                session: theSession, handle: handle, job: job, method: "fail",
                params: json(#"{"kind":"notFound","detail":"\#(long)"}"#))
        }
        let joined = await failure { _ = try await host.awaitJob(session: theSession, job: job) }
        let detail = (ran?.details as? [String: any Sendable])?["detail"] as? String
        #expect(detail?.utf8.count == maxFailureTextBytes)
        #expect(detail == (joined?.details as? [String: any Sendable])?["detail"] as? String)
    }

    @Test func aTextOfExactlyTheLimitIsNotCutAndOneByteMoreIs() {
        let exact = String(repeating: "x", count: maxFailureTextBytes)
        #expect(exact.heldToFailureLimit() == exact)
        let held = (exact + "x").heldToFailureLimit()
        #expect(held.hasSuffix(cut))
        #expect(held.utf8.count == maxFailureTextBytes)
        #expect(held.heldToFailureLimit() == held)
    }

    // Kotlin's test of this rule holds the same figures, so both sides cut a text to the same text.
    @Test func aCutKeepsWholeCharactersAndAsManyOfThemAsFitForEveryWidthOfOne() {
        for (character, width) in [("é", 2), ("日", 3), ("🎞", 4)] {
            for padding in 0...3 {
                let held =
                    (String(repeating: "x", count: padding) + String(repeating: character, count: maxFailureTextBytes))
                    .heldToFailureLimit()
                let room = maxFailureTextBytes - cut.utf8.count - padding
                #expect(
                    held == String(repeating: "x", count: padding) + String(repeating: character, count: room / width)
                        + cut)
            }
        }
    }

    @Test func theWordsOfAnMcpLineTheEngineRefusesAndOfAnEngineThatFailsToStartAreHeldToo() async throws {
        let long = String(repeating: "é", count: maxFailureTextBytes)
        EngineRegistry.register("refusing-mcp") { _, _ in RefusingMcp(words: long) }
        EngineRegistry.register("failing-start") { _, _ in throw CraftError.NotFound(detail: long) }
        let host = host()
        let handle = try await host.startEngine(noun: "refusing-mcp", options: options)
        let refused = await failure { _ = try await host.mcp(session: theSession, handle: handle, line: json("{}")) }
        let notStarted = await failure { _ = try await host.startEngine(noun: "failing-start", options: options) }
        for error in [refused, notStarted] {
            #expect(error?.code == "notFound")
            #expect(error?.message?.hasSuffix(cut) == true)
            #expect(
                (error?.details as? [String: any Sendable])?["detail"] as? String == String(
                    repeating: "é", count: (maxFailureTextBytes - cut.utf8.count) / 2) + cut)
            #expect((error?.message?.utf8.count ?? .max) <= maxFailureTextBytes)
        }
    }

    // MARK: a recovery report

    @Test func aRecoveryReportOverTheLimitIsRefusedCountingEveryList() throws {
        let text = String(repeating: "x", count: 10)
        let note = RecoveryNoteMessage(path: text, reason: text)
        let reports = [
            RecoveryMessage(removed: [text, text], untouched: [], refused: [], failed: [], journal: []),
            RecoveryMessage(removed: [], untouched: [text, text], refused: [], failed: [], journal: []),
            RecoveryMessage(removed: [], untouched: [], refused: [note], failed: [], journal: []),
            RecoveryMessage(removed: [], untouched: [], refused: [], failed: [note], journal: []),
            RecoveryMessage(removed: [], untouched: [], refused: [], failed: [], journal: [text, text]),
        ]
        for report in reports {
            _ = try report.refusedIfOver(20)
            #expect(throws: PigeonError.self) { _ = try report.refusedIfOver(19) }
            do {
                _ = try report.refusedIfOver(19)
            } catch let error as PigeonError {
                #expect(error.code == "reply-too-large")
                #expect(error.message == "the reply is 20 bytes, over the 19 bytes the bridge carries")
            }
        }
    }

    @Test func theHostHoldsARecoveryReportToTheLimit() async throws {
        EngineRegistry.register("long-recovery") { _, _ in LongRecovery() }
        let host = host()
        // The start succeeded, and the refusal is made again each time the report is asked for.
        let handle = try await host.startEngine(noun: "long-recovery", options: options)
        for _ in 0..<2 {
            let error = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
            #expect(error?.code == "reply-too-large")
            #expect(error?.message == words(maxReplyBytes + 1))
        }
    }

    @Test func theHostHoldsARecoveryReportToTheLimitAfterTheEngineHasEnded() async throws {
        EngineRegistry.register("long-recovery-ended") { _, _ in LongRecovery() }
        let host = host()
        // The report over the limit fails neither the start, nor the end, nor a second shut down of the engine.
        let handle = try await host.startEngine(noun: "long-recovery-ended", options: options)
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        // The report the host remembers is held to the limit as what a live engine answers is.
        for _ in 0..<2 {
            let error = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
            #expect(error?.code == "reply-too-large")
            #expect(error?.message == words(maxReplyBytes + 1))
        }
    }

    @Test func aRecoveryThatFailedAnswersTheSameCutFailureAfterTheEnd() async throws {
        let long = String(repeating: "é", count: maxFailureTextBytes)
        EngineRegistry.register("long-recovery-fails") { _, _ in LongRecovery(failure: CraftError.Io(detail: long)) }
        let host = host()
        // The failure is held at the start and told, cut to the limit, while the engine runs; the end of the engine
        // is clean, as the report is no failure of it; and the words the host remembers answer as the same bytes,
        // of the same kind, however often they are asked.
        let handle = try await host.startEngine(noun: "long-recovery-fails", options: options)
        let before = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        try await host.shutDown(handle: handle)
        try await host.shutDown(handle: handle)
        let after = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        let again = await failure { _ = try await host.recovery(session: theSession, handle: handle) }
        #expect(before?.code == "io")
        for error in [before, after, again] {
            #expect(error?.code == "io")
            #expect(error?.message?.hasSuffix(cut) == true)
            #expect((error?.message?.utf8.count ?? .max) <= maxFailureTextBytes)
        }
        // The host keeps the failure whole and cuts it each time it crosses, to the same bytes each time.
        #expect(after?.message == before?.message && again?.message == before?.message)
        let beforeDetail = (before?.details as? [String: any Sendable])?["detail"] as? String
        let afterDetail = (after?.details as? [String: any Sendable])?["detail"] as? String
        let againDetail = (again?.details as? [String: any Sendable])?["detail"] as? String
        #expect(beforeDetail?.hasSuffix(cut) == true)
        #expect(afterDetail == beforeDetail && againDetail == beforeDetail)
    }

    // MARK: a frame is no reply

    @Test func aFrameLargerThanAReplyMayBeCrossesBecauseOnlyItsAddressDoes() async throws {
        let memory = CountingMemory()
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let frame = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":2200,"height":2000}"#),
            format: .bgra8Premultiplied)
        #expect(frame.byteLength == 2200 * 2000 * 4)
        #expect(Int(frame.byteLength) > maxReplyBytes)
    }
}

/// An engine whose recovery report is one byte over the limit, in two long texts and a short one, or whose `recovery`
/// fails with `failure` when it is given one.
private final class LongRecovery: BridgeEngine {
    private let inner = FirstFourOnly()
    private let failure: CraftError?

    init(failure: CraftError? = nil) { self.failure = failure }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery {
        if let failure { throw failure }
        let line = String(repeating: "x", count: maxReplyBytes / 2)
        return EngineRecovery(removed: [line, line, "x"], untouched: [], refused: [], failed: [], journal: [])
    }
    func shutDown() async throws { try await inner.shutDown() }
}

/// An engine whose `mcp` refuses every line with a `notFound` of `words`.
private final class RefusingMcp: BridgeEngine {
    private let inner = FirstFourOnly()
    private let words: String

    init(words: String) { self.words = words }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { throw CraftError.NotFound(detail: words) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
}

/// How many replies were made into bytes.
/// How many replies a host made bytes of with its own encoder; the tests of the reply's forms count with it too.
final class Encoded: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0
    func add() { lock.withLock { made += 1 } }
    var count: Int { lock.withLock { made } }
}
