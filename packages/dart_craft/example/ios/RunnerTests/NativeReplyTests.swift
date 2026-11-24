import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// A reply above `nativeReplyBytes` crosses as native memory, which is freed exactly once.
@Suite struct NativeReplyTests: HostTesting {
    private let memory = CountingMemory()
    private let encoded = Encoded()

    private func counting() -> CraftBridgeHost {
        let encoded = encoded
        return host(
            memory: memory,
            encode: {
                encoded.add()
                return Data($0.utf8)
            })
    }

    /// The stand-in's `big` of a reply of `size` bytes: its letters between two quotes.
    private func big(_ size: Int) -> FlutterStandardTypedData { json(#"{"bytes":\#(size - 2)}"#) }

    private func inBytes(_ reply: ReplyMessage) -> Bool {
        reply.bytes != nil && reply.address == 0 && reply.byteLength == Int64(reply.bytes?.data.count ?? -1)
    }

    private func inBlock(_ reply: ReplyMessage) -> Bool {
        guard reply.bytes == nil, let block = UnsafeMutableRawPointer(bitPattern: Int(reply.address)) else {
            return false
        }
        return memory.blocks[block] != nil
    }

    // MARK: which form a reply crosses in

    @Test func aReplyOfExactlyTheSizeCrossesAsBytesAndOneByteMoreAsNativeMemory() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let small = try await host.request(handle: handle, method: "big", params: big(nativeReplyBytes))
        #expect(inBytes(small))
        #expect(small.byteLength == Int64(nativeReplyBytes))
        let large = try await host.request(handle: handle, method: "big", params: big(nativeReplyBytes + 1))
        #expect(inBlock(large))
        #expect(large.byteLength == Int64(nativeReplyBytes + 1))
        // Below the size the path is the one it always was: the host's own encoder made the bytes.
        #expect(encoded.count == 1)
    }

    @Test func everyPathAReplyCrossesByMakesTheSameTwoForms() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        let line = String(repeating: "x", count: nativeReplyBytes - 3)
        let atSize = [
            try #require(try await host.mcp(handle: handle, line: json(line))),
            try await host.runJob(handle: handle, job: job, method: "big", params: big(nativeReplyBytes)),
            try await host.awaitJob(job: job),
        ]
        #expect(atSize.allSatisfy { inBytes($0) && $0.byteLength == Int64(nativeReplyBytes) })
        let longer = try await host.reserveJob()
        let over = [
            try #require(try await host.mcp(handle: handle, line: json(line + "x"))),
            try await host.runJob(handle: handle, job: longer, method: "big", params: big(nativeReplyBytes + 1)),
            try await host.awaitJob(job: longer),
        ]
        #expect(over.allSatisfy { inBlock($0) && $0.byteLength == Int64(nativeReplyBytes + 1) })
    }

    @Test func theBlockHoldsTheRepliesBytesWhateverTheCharacters() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        for width in ["é", "日", "🎞", "a🎞", "é日🎞x"] {
            let text = #"{"a":""# + String(repeating: width, count: nativeReplyBytes / width.count) + #""}"#
            let reply = try await host.request(handle: handle, method: "echo", params: json(text))
            #expect(inBlock(reply), Comment(rawValue: width))
            #expect(bytes(reply) == Data(text.utf8), Comment(rawValue: width))
            #expect(reply.byteLength == Int64(text.utf8.count), Comment(rawValue: width))
        }
        #expect(encoded.count == 0)
    }

    @Test func aReplyOverTheLimitAllocatesNothing() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(handle: handle, method: "big", params: big(maxReplyBytes + 1))
        }
        #expect(error?.code == "reply-too-large")
        #expect(memory.blocks.isEmpty)
    }

    // MARK: the block is Dart's once the answer is sent, and the host's until then

    @Test func aReplyThatIsSentIsNotFreedByTheHost() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let reply = try await host.request(handle: handle, method: "big", params: big(nativeReplyBytes + 1))
        #expect(Set(memory.blocks.keys.map { Int64(Int(bitPattern: $0)) }) == [reply.address])
        #expect(memory.frees.isEmpty)
    }

    @Test func withNoMemoryForTheReplyNothingIsFreedAndTheCallSaysSo() async throws {
        memory.full = true
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.request(handle: handle, method: "big", params: big(nativeReplyBytes + 1))
        }
        #expect(error?.code == "no-memory")
        #expect(error?.message == "there is no memory for a reply of \(nativeReplyBytes + 1) bytes")
        #expect(memory.blocks.isEmpty && memory.frees.isEmpty)
    }

    @Test func aCopyThatFailsAfterTheAllocationFreesTheBlockOnceOnEveryPath() async throws {
        memory.copyFails = true
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let job = try await host.reserveJob()
        let line = String(repeating: "x", count: nativeReplyBytes)
        let calls: [() async throws -> Void] = [
            { _ = try await host.request(handle: handle, method: "big", params: self.big(nativeReplyBytes + 1)) },
            { _ = try await host.mcp(handle: handle, line: self.json(line)) },
            {
                _ = try await host.runJob(
                    handle: handle, job: job, method: "big", params: self.big(nativeReplyBytes + 1))
            },
            { _ = try await host.awaitJob(job: job) },
        ]
        for call in calls { #expect(await failure(call)?.code == "internal") }
        #expect(memory.blocks.count == 4)
        #expect(memory.frees.count == 4)
        #expect(Set(memory.frees.values) == [1])
        #expect(Set(memory.frees.keys) == Set(memory.blocks.keys))
    }

    @Test func aCallCancelledAfterTheAllocationFreesTheBlockOnce() async throws {
        let began = DispatchSemaphore(value: 0)
        memory.copyBegan = began
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let params = big(nativeReplyBytes + 1)
        let call = Task { try await host.request(handle: handle, method: "big", params: params).address }
        await withCheckedContinuation { reached in
            DispatchQueue.global().async {
                began.wait()
                reached.resume()
            }
        }
        call.cancel()
        memory.copyMayEnd.signal()
        let error = await failure { _ = try await call.value }
        #expect(error?.code == "cancelled")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
    }

    @Test func aReplyMadeForAFlutterEngineThatDetachedMeanwhileFreesTheBlockOnce() async throws {
        let began = DispatchSemaphore(value: 0)
        memory.copyBegan = began
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let params = big(nativeReplyBytes + 1)
        let call = Task { try await host.request(handle: handle, method: "big", params: params).address }
        // The Flutter engine goes while the copy is under way: no Dart is left to take the block over.
        await withCheckedContinuation { reached in
            DispatchQueue.global().async {
                began.wait()
                reached.resume()
            }
        }
        await host.detach().value
        memory.copyMayEnd.signal()
        let error = await failure { _ = try await call.value }
        #expect(error?.code == "not-started")
        #expect(error?.message == "the Flutter engine this reply was made for has detached")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
    }

    @Test func anEngineThatEndsAfterItsReplyWasSentFreesNothingOfIt() async throws {
        let host = counting()
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let reply = try await host.request(handle: handle, method: "big", params: big(nativeReplyBytes + 1))
        try await host.shutDown(handle: handle)
        #expect(inBlock(reply))
        #expect(memory.frees.isEmpty)
    }

    @Test func theBlockHoldsWhatTheTextsOwnUtf8IsForNulsAndEveryWidth() async throws {
        let tail = String(repeating: "y", count: nativeReplyBytes)
        let texts = [
            String(repeating: "\0", count: nativeReplyBytes + 7),
            "é" + tail, "日" + tail, "🎞" + tail, tail + "🎞",
            String(repeating: "é日🎞x", count: nativeReplyBytes / 10 + 1),
        ]
        for (index, text) in texts.enumerated() {
            let noun = "fixed-text-\(index)"
            EngineRegistry.register(noun) { _, _ in FixedReply(text) }
            let host = counting()
            let handle = try await host.startEngine(noun: noun, options: options)
            let reply = try await host.request(handle: handle, method: "any", params: json("{}"))
            #expect(inBlock(reply))
            #expect(bytes(reply) == Data(text.utf8))
        }
    }

    // MARK: a recovery report

    @Test func aRecoveryReportOfExactlyTheSizeCrossesAsItsListsAndNoBlockIsMade() async throws {
        let text = String(repeating: "x", count: (nativeReplyBytes - 6) / 5)
        EngineRegistry.register("report-at-size") { _, _ in ReportingEngine(text) }
        let host = counting()
        let handle = try await host.startEngine(noun: "report-at-size", options: options)
        let report = try await host.recovery(handle: handle)
        #expect(report.carried == nil)
        #expect(report.removed == [text])
        #expect(report.untouched == [marked(text, "u")])
        #expect(report.journal == [marked(text, "j")])
        #expect(report.refused.first?.path == text)
        #expect(report.failed.first?.path == marked(text, "f"))
        #expect(report.failed.first?.reason == "why")
        #expect(memory.blocks.isEmpty)
    }

    @Test func aRecoveryReportAboveTheSizeCrossesWholeAsOneBlockWhichTheHostDoesNotFree() async throws {
        let text = String(repeating: "é", count: nativeReplyBytes / 10 + 1)
        EngineRegistry.register("report-above") { _, _ in ReportingEngine(text) }
        let host = counting()
        let handle = try await host.startEngine(noun: "report-above", options: options)
        let report = try await host.recovery(handle: handle)
        #expect(report.removed.isEmpty && report.untouched.isEmpty && report.refused.isEmpty)
        #expect(report.failed.isEmpty && report.journal.isEmpty)
        let carried = try #require(report.carried)
        #expect(inBlock(carried))
        let tree = try #require(try JSONSerialization.jsonObject(with: bytes(carried)) as? [String: Any])
        let texts = ["removed": text, "untouched": marked(text, "u"), "journal": marked(text, "j")]
        for (name, expected) in texts { #expect(tree[name] as? [String] == [expected]) }
        for (name, path) in ["refused": text, "failed": marked(text, "f")] {
            #expect(tree[name] as? [[String: String]] == [["path": path, "reason": "why"]])
        }
        #expect(memory.frees.isEmpty)
    }

    @Test func aRecoveryReportWhoseCopyFailsFreesItsBlockOnce() async throws {
        let text = String(repeating: "x", count: nativeReplyBytes / 5 + 1)
        EngineRegistry.register("report-copy-fails") { _, _ in ReportingEngine(text) }
        memory.copyFails = true
        let host = counting()
        let handle = try await host.startEngine(noun: "report-copy-fails", options: options)
        #expect(await failure { _ = try await host.recovery(handle: handle) }?.code == "internal")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
    }
}

/// An engine that answers every request with one text.
private final class FixedReply: BridgeEngine {
    private let inner = FirstFourOnly()
    private let text: String

    init(_ text: String) { self.text = text }

    func request(_ method: String, params: String) async throws -> String { text }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
}

/// [text] with its last character replaced by `tag`: the same size where that character is one byte.
private func marked(_ text: String, _ tag: String) -> String { String(text.dropLast()) + tag }

/// An engine whose report holds one text in each of its five lists, each list's own marked, so a list that crossed
/// under another's name shows.
private final class ReportingEngine: BridgeEngine {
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
