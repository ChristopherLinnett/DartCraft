import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// The frame call on the bridge's native side, with the stand-in engine and memory that counts.
@Suite struct FramesTests: HostTesting {
    private let memory = CountingMemory()

    /// The stand-in's frame, as its own description gives it.
    private func pattern(_ width: Int, _ height: Int) -> Data {
        var bytes = Data(count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let at = (y * width + x) * 4
                bytes[at] = UInt8(truncatingIfNeeded: x * 7 + 1)
                bytes[at + 1] = UInt8(truncatingIfNeeded: y * 13 + 2)
                bytes[at + 2] = UInt8(truncatingIfNeeded: x + y + 3)
                bytes[at + 3] = 0xff
            }
        }
        bytes.replaceSubrange(0..<4, with: [25, 50, 100, 128])
        return bytes
    }

    // MARK: the frame

    @Test func aFrameIsCopiedOnceIntoNativeMemoryAndAnsweredAsWhereItIs() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let frame = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        #expect(frame.width == 5 && frame.height == 3 && frame.byteLength == 60)
        #expect(memory.bytes(at: frame.address) == pattern(5, 3))
        // The translucent pixel as the engine gave it: premultiplied, blue first.
        #expect(Array(memory.bytes(at: frame.address).prefix(4)) == [25, 50, 100, 128])
        #expect(memory.blocks.count == 1)
        #expect(memory.copiedOnMain.count == 1)
        // The block is the delivery's now, and Dart's once Dart takes it: the host never frees it.
        #expect(memory.frees.isEmpty)
    }

    @Test func theEngineIsAskedForPremultipliedBGRAForStraightRGBAOrForAPNGAsDartAsked() async throws {
        let asked = AskedFormats()
        EngineRegistry.register("watched-frames") { _, _ in WatchedFrames(asked) }
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: "watched-frames", options: options)
        _ = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":2,"height":2}"#), format: .bgra8Premultiplied)
        _ = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":2,"height":2}"#), format: .rgba8Straight)
        _ = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":2,"height":2}"#), format: .png)
        #expect(asked.values == [.bgra8Premultiplied, .rgba8Straight, .png])
    }

    @Test func aStraightRGBAFrameIsCopiedAsItIsWithTheSizeTheEngineGave() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let frame = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":5,"height":3}"#), format: .rgba8Straight)
        #expect(frame.width == 5 && frame.height == 3 && frame.byteLength == 60)
        // Nothing is converted on the way: the bytes are the ones the engine answered.
        #expect(memory.bytes(at: frame.address) == pattern(5, 3))
        #expect(memory.blocks.count == 1)
        #expect(memory.frees.isEmpty)
    }

    @Test func aPNGIsCopiedAsItIsWithTheSizeTheEngineGave() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let frame = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":640,"height":360}"#), format: .png)
        #expect(frame.width == 640 && frame.height == 360)
        #expect(frame.byteLength == Int64(StandInEngine.standInPNG.count))
        // Compared as a whole: a difference of two long runs of bytes takes the test library minutes to describe.
        #expect(memory.bytes(at: frame.address).elementsEqual(StandInEngine.standInPNG))
    }

    /// The copy is not on the main thread even when the call is made from it.
    @Test @MainActor func theCopyRunsOffTheMainThread() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        _ = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":4,"height":4}"#), format: .bgra8Premultiplied)
        #expect(memory.copiedOnMain == [false])
    }

    // MARK: the copy's time, for a program that measures

    @Test func theTimeTheHostHoldsIsOfTheCopyAlone() async throws {
        let timed = WaitingMemory()
        let host = host(memory: timed)
        let before = FrameCopyClock.copies
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let frame = try await host.frame(
            session: theSession, handle: handle, params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        #expect(frame.byteLength == 60)
        #expect(timed.counted.copiedOnMain.count == 1)
        #expect(FrameCopyClock.copies == before + 1)
        // The copy waits `copyNanos` and the allocation four times as long, so a span that left the copy out is under
        // the copy's own wait, and one that took the allocation in with the copy is over both together: what is left
        // between the two bounds is a span that is the copy and nothing beside it.
        let nanos = FrameCopyClock.lastNanos
        #expect(nanos >= copyNanos, "the span is \(nanos) ns, below the copy's own wait")
        #expect(nanos < allocateNanos, "the span is \(nanos) ns, reaching into the allocation's wait beside the copy's")
    }

    @Test func aFrameThatWasNeverCopiedTimesNothingWhetherTheCopyFailedOrThereWasNoMemoryForIt() async throws {
        let before = FrameCopyClock.copies
        let failing = CountingMemory()
        failing.copyFails = true
        let broken = host(memory: WaitingMemory(counted: failing))
        let brokenHandle = try await broken.startEngine(noun: standInNoun, options: options)
        let copy = await failure {
            _ = try await broken.frame(
                session: theSession, handle: brokenHandle, params: json(#"{"width":5,"height":3}"#),
                format: .bgra8Premultiplied)
        }
        #expect(copy?.code == "internal")
        let empty = CountingMemory()
        empty.full = true
        let without = host(memory: WaitingMemory(counted: empty))
        let withoutHandle = try await without.startEngine(noun: standInNoun, options: options)
        let none = await failure {
            _ = try await without.frame(
                session: theSession, handle: withoutHandle, params: json(#"{"width":5,"height":3}"#),
                format: .bgra8Premultiplied)
        }
        #expect(none?.code == "no-memory")
        #expect(FrameCopyClock.copies == before)
    }

    // MARK: every path that sends no answer frees the block itself, once

    @Test func aCopyThatFailsAfterTheAllocationFreesTheBlockOnce() async throws {
        memory.copyFails = true
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        }
        #expect(error?.code == "internal")
        #expect(error?.message?.hasPrefix("the native side failed: ") == true)
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
        #expect(Set(memory.frees.keys) == Set(memory.blocks.keys))
    }

    @Test func aCallCancelledAfterTheAllocationFreesTheBlockOnce() async throws {
        let began = DispatchSemaphore(value: 0)
        memory.copyBegan = began
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let params = Data(#"{"width":5,"height":3}"#.utf8)
        let call = Task {
            try await host.frame(
                session: theSession, handle: handle, params: FlutterStandardTypedData(bytes: params),
                format: .bgra8Premultiplied
            )
            .address
        }
        // The block exists and the copy is under way when the cancel lands; the copy then finishes.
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
        #expect(error?.message == "the call was cancelled")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
    }

    @Test func aFrameRenderedForAFlutterEngineThatDetachedMeanwhileFreesTheBlockOnce() async throws {
        let began = DispatchSemaphore(value: 0)
        memory.copyBegan = began
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let params = Data(#"{"width":5,"height":3}"#.utf8)
        let call = Task {
            try await host.frame(
                session: theSession, handle: handle, params: FlutterStandardTypedData(bytes: params),
                format: .bgra8Premultiplied
            )
            .address
        }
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
        #expect(error?.message == "the Flutter engine this frame was rendered for has detached")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
    }

    @Test func aFrameWhoseFlutterEngineDetachedWhileTheEngineRenderedItFreesTheBlockOnce() async throws {
        let engine = OnAWord()
        EngineRegistry.register("renders-on-a-word") { _, _ in engine }
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: "renders-on-a-word", options: options)
        let (reached, word) = engine.next()
        let params = Data(#"{"width":5,"height":3}"#.utf8)
        let call = Task {
            try await host.frame(
                session: theSession, handle: handle, params: FlutterStandardTypedData(bytes: params),
                format: .bgra8Premultiplied
            )
            .address
        }
        // The Flutter engine goes before the frame is even rendered: nothing is allocated yet.
        await reached.heard()
        await host.detach().value
        #expect(memory.blocks.isEmpty)
        word.say()
        let error = await failure { _ = try await call.value }
        #expect(error?.code == "not-started")
        #expect(error?.message == "the Flutter engine this frame was rendered for has detached")
        #expect(memory.blocks.count == 1)
        #expect(Array(memory.frees.values) == [1])
        // A frame asked for now finds no engine: it is refused before anything is rendered or allocated.
        let after = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        }
        #expect(after?.message == "no engine is running under handle \(handle)")
        #expect(memory.blocks.count == 1)
    }

    @Test func aFrameOnAnEngineWhosePluginOffersNoneIsRefusedAsUnsupportedAndAllocatesNothing() async throws {
        EngineRegistry.register("no-frames") { _, _ in FirstFourOnly() }
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: "no-frames", options: options)
        let error = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        }
        #expect(error?.code == "unsupported")
        #expect(error?.message == "this engine's plugin offers no frames")
        #expect(error?.details as? [String: String] == ["detail": "this engine's plugin offers no frames"])
        #expect(memory.blocks.isEmpty)
    }

    @Test func withNoMemoryForTheFrameNothingIsFreedAndTheCallSaysSo() async throws {
        memory.full = true
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3}"#), format: .bgra8Premultiplied)
        }
        #expect(error?.code == "no-memory")
        #expect(error?.message == "there is no memory for a frame of 60 bytes")
        #expect(memory.frees.isEmpty)
    }

    // MARK: what the engine answers wrongly, or refuses

    @Test(arguments: [
        (
            #"{"width":5,"height":3,"drop":4}"#,
            "a 5 by 3 frame of premultiplied BGRA in 56 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"drop":1}"#,
            "a 5 by 3 frame of premultiplied BGRA in 59 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"claimWidth":6}"#,
            "a 6 by 3 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"claimHeight":2}"#,
            "a 5 by 2 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"claimWidth":0}"#,
            "a 0 by 3 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"claimHeight":0}"#,
            "a 5 by 0 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"claimWidth":-5,"claimHeight":-3}"#,
            "a -5 by -3 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"drop":60}"#,
            "a 5 by 3 frame of premultiplied BGRA in 0 bytes where premultiplied BGRA"
        ),
        // Bytes that are no whole number of pixels, though a count of whole pixels would fit the size.
        (
            #"{"width":4,"height":4,"drop":1,"claimWidth":5,"claimHeight":3}"#,
            "a 5 by 3 frame of premultiplied BGRA in 63 bytes where premultiplied BGRA"
        ),
        // Pixels that are no whole number of rows, though a count of whole rows would fit the height.
        (
            #"{"width":5,"height":3,"claimWidth":7,"claimHeight":2}"#,
            "a 7 by 2 frame of premultiplied BGRA in 60 bytes where premultiplied BGRA"
        ),
        (
            #"{"width":5,"height":3,"answerAs":"rgba8Straight"}"#,
            "a 5 by 3 frame of straight RGBA in 60 bytes where premultiplied BGRA"
        ),
        (#"{"width":5,"height":3,"answerAs":"png"}"#, "a 5 by 3 frame of PNG in 60 bytes where premultiplied BGRA"),
    ])
    func eachBadSizeAndEachWrongFormatIsRefusedBeforeAnythingIsAllocated(params: String, words: String) async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle, params: json(params), format: .bgra8Premultiplied)
        }
        #expect(error?.code == "bad-frame")
        #expect(error?.message == "the engine answered \(words) was asked for")
        #expect(memory.blocks.isEmpty)
    }

    @Test(arguments: [
        (#"{"width":5,"height":3,"drop":4}"#, "a 5 by 3 frame of straight RGBA in 56 bytes"),
        (#"{"width":5,"height":3,"drop":1}"#, "a 5 by 3 frame of straight RGBA in 59 bytes"),
        (#"{"width":5,"height":3,"claimWidth":6}"#, "a 6 by 3 frame of straight RGBA in 60 bytes"),
        (#"{"width":5,"height":3,"claimHeight":0}"#, "a 5 by 0 frame of straight RGBA in 60 bytes"),
        (
            #"{"width":5,"height":3,"answerAs":"bgra8Premultiplied"}"#,
            "a 5 by 3 frame of premultiplied BGRA in 60 bytes"
        ),
        (#"{"width":5,"height":3,"answerAs":"png"}"#, "a 5 by 3 frame of PNG in 60 bytes"),
    ])
    func eachBadSizeAndEachWrongFormatOfAStraightRGBAFrameIsRefusedBeforeAnythingIsAllocated(
        params: String, words: String
    ) async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.frame(session: theSession, handle: handle, params: json(params), format: .rgba8Straight)
        }
        #expect(error?.code == "bad-frame")
        #expect(error?.message == "the engine answered \(words) where straight RGBA was asked for")
        #expect(memory.blocks.isEmpty)
    }

    @Test func aPNGThatIsNotOneOrIsEmptyIsRefused() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let wrong = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3,"answerAs":"bgra8Premultiplied"}"#), format: .png)
        }
        #expect(
            wrong?.message
                == "the engine answered a 5 by 3 frame of premultiplied BGRA in 16 bytes where PNG was asked for")
        let empty = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle, params: json(#"{"width":5,"height":3,"drop":16}"#), format: .png)
        }
        #expect(empty?.message == "the engine answered a 5 by 3 frame of PNG in 0 bytes where PNG was asked for")
        let flat = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3,"claimHeight":0}"#), format: .png
            )
        }
        #expect(flat?.message == "the engine answered a 5 by 0 frame of PNG in 16 bytes where PNG was asked for")
        let thin = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"width":5,"height":3,"claimWidth":0}"#), format: .png)
        }
        #expect(thin?.message == "the engine answered a 0 by 3 frame of PNG in 16 bytes where PNG was asked for")
        #expect(memory.blocks.isEmpty)
    }

    @Test func whatTheEngineRefusesAFrameWithCrossesAsItsKindAndAllocatesNothing() async throws {
        let host = host(memory: memory)
        let handle = try await host.startEngine(noun: standInNoun, options: options)
        let error = await failure {
            _ = try await host.frame(
                session: theSession, handle: handle,
                params: json(#"{"fail":{"kind":"notFound","detail":"no comp called main"}}"#),
                format: .bgra8Premultiplied)
        }
        #expect(error?.code == "notFound")
        #expect(error?.message?.contains("no comp called main") == true)
        let unknown = await failure {
            _ = try await host.frame(session: theSession, handle: 404, params: json("{}"), format: .bgra8Premultiplied)
        }
        #expect(unknown?.code == "not-started")
        #expect(memory.blocks.isEmpty)
    }
}

/// The formats an engine was asked for, in the order it was asked.
private final class AskedFormats: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [EngineFrameFormat] = []
    func add(_ value: EngineFrameFormat) { lock.withLock { seen.append(value) } }
    var values: [EngineFrameFormat] { lock.withLock { seen } }
}

/// An engine whose frame says what it was asked for, and whose every other call is the stand-in's.
private final class WatchedFrames: BridgeEngine {
    private let inner = StandInEngine()
    private let asked: AskedFormats

    init(_ asked: AskedFormats) { self.asked = asked }

    func request(_ method: String, params: String) async throws -> String {
        try await inner.request(method, params: params)
    }
    func mcp(_ line: String) async throws -> String? { try await inner.mcp(line) }
    func recovery() throws -> EngineRecovery { try inner.recovery() }
    func shutDown() async throws { try await inner.shutDown() }
    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        try await inner.job(method, params: params, progress: progress)
    }
    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        asked.add(format)
        return try await inner.frame(params: params, format: format)
    }
}

/// How long the waiting memory waits in its copy, and the same wait in seconds, which is what it sleeps for.
private let copyNanos = 60 * 1_000 * 1_000
private let copySeconds = Double(copyNanos) / 1_000_000_000

/// How long it waits in its allocation: four times the copy's own wait.
private let allocateNanos = 4 * copyNanos
private let allocateSeconds = Double(allocateNanos) / 1_000_000_000

/// A memory that waits a known time in its copy, and a longer known time in its allocation, so that a timed span can
/// be told from a wider one. The waits are all it adds: what it copies it copies as `CountingMemory` does.
private final class WaitingMemory: FrameMemory, @unchecked Sendable {
    /// The memory the blocks are held by, and what it counts.
    let counted: CountingMemory

    init(counted: CountingMemory = CountingMemory()) { self.counted = counted }

    func allocate(_ size: Int) -> UnsafeMutableRawPointer? {
        Thread.sleep(forTimeInterval: allocateSeconds)
        return counted.allocate(size)
    }

    func copy(_ bytes: Data, to block: UnsafeMutableRawPointer) throws {
        Thread.sleep(forTimeInterval: copySeconds)
        try counted.copy(bytes, to: block)
    }

    func free(_ block: UnsafeMutableRawPointer) { counted.free(block) }
}
