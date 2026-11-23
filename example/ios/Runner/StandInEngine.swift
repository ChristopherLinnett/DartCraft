import CraftBridge
import Foundation
import dart_craft

/// The noun the stand-in engine registers under.
let standInNoun = "stand-in"

/// An engine that is no Craft app's, for the bridge's own tests and the example app: it is registered through the
/// same registry a Craft plugin uses. Like the parent's engine it has one queue of its own, which runs every call
/// and resumes the caller from it.
///
/// Its methods, by the keys of their JSON parameters:
/// - `echo`: answers the parameters as they came.
/// - `fail` (`kind`, `detail`, `command`, `step`): refuses with the parent's error of that kind.
/// - `work` (`ms`): holds the engine's queue for that long.
/// - `big` (`bytes`): answers a JSON string of about that size, which it keeps.
/// - `threads`: answers whether the last `recovery` ran on the main thread, under `recoveryOnMain`, or `null`
///   before one. It is what a test on a device can read of the bridge's threads here.
/// - `copyCost` (`width`, `height`, `reps`): copies its frame of that size into the bridge's own C memory `reps`
///   times and answers how many microseconds each allocation and each copy took.
/// - anything else: refuses with the `notFound` kind.
///
/// As a job, `count` (`beats`, `ms`, `hold`, `fail`) reports `beats` times, pausing `ms` before each report and
/// reading its cancel only there, as the parent's engine reads its own at a progress beat; it then holds the queue
/// `hold` ms more, refuses as `fail` says (a `fail` request's parameters) or answers how many it counted. Any other
/// method runs as a job just as it runs as a request, and reports nothing.
///
/// Its frame is `width` by `height` pixels of premultiplied BGRA: the pixel at x, y is blue `7x + 1`, green
/// `13y + 2`, red `x + y + 3`, each the low byte, and opaque; the first pixel alone is translucent, the straight
/// colour (200, 100, 50) at an alpha of 128, which is the bytes 25, 50, 100, 128. Asked for a PNG it answers
/// `standInPNG`. `claimWidth`, `claimHeight`, `drop` (bytes left off the end) and `answerAs` (`png`,
/// `rgba8Straight` or `bgra8Premultiplied`) make the answer wrong in that way, and `fail` refuses the frame.
final class StandInEngine: BridgeEngine, @unchecked Sendable {
    /// What the stand-in answers a frame asked for as a PNG with: a PNG file's first eight bytes, and its own name.
    static let standInPNG = Data([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]) + Data("stand-in".utf8)

    private let queue = DispatchQueue(label: "stand-in-engine")
    private var big: [Int: String] = [:]
    private var frames: [String: Data] = [:]
    private(set) var isShutDown = false
    /// Set when the engine is asked to end, so that a job under way stops at its next report, as the parent's does.
    private let ending = Flag()
    private let recovered = NSLock()
    private var onMain: Bool?

    /// Whether the last `recovery` ran on the main thread. It is the one call of an engine that does not suspend, so
    /// it runs on the thread of the bridge's body that made it, which a body isolated to the main actor would make
    /// the main thread. An `async` call shows nothing of the kind: Swift runs it off every actor, whoever calls.
    var recoveryRanOnMain: Bool? { recovered.withLock { onMain } }

    func request(_ method: String, params: String) async throws -> String {
        try await onEngineQueue { try self.answer(method, params) }
    }

    func mcp(_ line: String) async throws -> String? {
        try await onEngineQueue { line.isEmpty ? nil : "re:" + line }
    }

    func recovery() throws -> EngineRecovery {
        recovered.withLock { onMain = Thread.isMainThread }
        return EngineRecovery(
            removed: ["removed"], untouched: ["untouched"],
            refused: [EngineRecoveryNote(path: "refused", reason: "a link")],
            failed: [EngineRecoveryNote(path: "failed", reason: "busy")], journal: ["journal"])
    }

    func shutDown() async throws {
        ending.set()
        try await onEngineQueue { self.isShutDown = true }
    }

    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        // As the parent's job does: a cancel of the awaiting task is handed to the work, which reads it at its next
        // report, and the work's own answer is what the call ends with.
        let stop = Flag()
        return try await withTaskCancellationHandler {
            try await onEngineQueue { try self.work(method, params, stop, progress) }
        } onCancel: {
            stop.set()
        }
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        try await onEngineQueue { try self.render(params, format) }
    }

    private func object(_ text: String) throws -> [String: Any] {
        guard let params = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw CraftError.InvalidParams(detail: "the parameters are no object")
        }
        return params
    }

    private func work(_ method: String, _ text: String, _ stop: Flag, _ progress: ProgressHandler) throws -> String {
        guard method == "count" else { return try answer(method, text) }
        if isShutDown { throw CraftError.Internal(detail: "the engine has been shut down") }
        let params = try object(text)
        let beats = params["beats"] as? Int ?? 0
        let pause = params["ms"] as? Int ?? 0
        for beat in stride(from: 1, through: beats, by: 1) {
            if pause > 0 { Thread.sleep(forTimeInterval: Double(pause) / 1000) }
            if stop.isSet || ending.isSet { throw CraftError.Cancelled }
            progress(UInt64(beat), UInt64(beats), beat == 1 ? nil : Double((beats - beat) * pause) / 1000)
        }
        if let hold = params["hold"] as? Int, hold > 0 { Thread.sleep(forTimeInterval: Double(hold) / 1000) }
        if let fail = params["fail"] as? [String: Any] { throw refusal(fail) }
        return "{\"counted\":\(beats)}"
    }

    private func render(_ text: String, _ asked: EngineFrameFormat) throws -> EngineFrame {
        if isShutDown { throw CraftError.Internal(detail: "the engine has been shut down") }
        let params = try object(text)
        if let fail = params["fail"] as? [String: Any] { throw refusal(fail) }
        guard let width = params["width"] as? Int, let height = params["height"] as? Int else {
            throw CraftError.InvalidParams(detail: "a frame needs a width and a height")
        }
        let whole = asked == .png ? Self.standInPNG : frameOf(width, height)
        let format: EngineFrameFormat
        switch params["answerAs"] as? String {
        case "png": format = .png
        case "rgba8Straight": format = .rgba8Straight
        case "bgra8Premultiplied": format = .bgra8Premultiplied
        default: format = asked
        }
        return EngineFrame(
            width: params["claimWidth"] as? Int ?? width, height: params["claimHeight"] as? Int ?? height,
            format: format, data: (params["drop"] as? Int).map { Data(whole.prefix(whole.count - $0)) } ?? whole)
    }

    private static func pattern(_ width: Int, _ height: Int) -> Data {
        var bytes = [UInt8](repeating: 0xff, count: width * height * 4)
        bytes.withUnsafeMutableBufferPointer { pixels in
            var at = 0
            for y in 0..<height {
                for x in 0..<width {
                    pixels[at] = UInt8(truncatingIfNeeded: x * 7 + 1)
                    pixels[at + 1] = UInt8(truncatingIfNeeded: y * 13 + 2)
                    pixels[at + 2] = UInt8(truncatingIfNeeded: x + y + 3)
                    at += 4
                }
            }
        }
        // Straight (200, 100, 50) at an alpha of 128, premultiplied, blue first.
        bytes.replaceSubrange(0..<4, with: [25, 50, 100, 128])
        return Data(bytes)
    }

    private func answer(_ method: String, _ text: String) throws -> String {
        if isShutDown { throw CraftError.Internal(detail: "the engine has been shut down") }
        let params = try object(text)
        switch method {
        case "echo": return text
        case "fail": throw refusal(params)
        case "work":
            let ms = params["ms"] as? Int ?? 0
            Thread.sleep(forTimeInterval: Double(ms) / 1000)
            return "{\"worked\":\(ms)}"
        case "big":
            let bytes = params["bytes"] as? Int ?? 0
            if let kept = big[bytes] { return kept }
            let made = "\"" + String(repeating: "x", count: bytes) + "\""
            big[bytes] = made
            return made
        case "threads":
            let onMain = recoveryRanOnMain.map { $0 ? "true" : "false" } ?? "null"
            return "{\"recoveryOnMain\":\(onMain)}"
        case "copyCost":
            return copyCost(params["width"] as? Int ?? 0, params["height"] as? Int ?? 0, params["reps"] as? Int ?? 0)
        default: throw CraftError.NotFound(detail: "no method \(method)")
        }
    }

    private func frameOf(_ width: Int, _ height: Int) -> Data {
        if let kept = frames["\(width)x\(height)"] { return kept }
        let made = Self.pattern(width, height)
        frames["\(width)x\(height)"] = made
        return made
    }

    private func copyCost(_ width: Int, _ height: Int, _ reps: Int) -> String {
        let frame = frameOf(width, height)
        let memory = CLibraryMemory()
        var allocations: [UInt64] = []
        var copies: [UInt64] = []
        for _ in 0..<reps {
            let began = DispatchTime.now().uptimeNanoseconds
            guard let block = memory.allocate(frame.count) else { break }
            let allocated = DispatchTime.now().uptimeNanoseconds
            memory.copy(frame, to: block)
            let copied = DispatchTime.now().uptimeNanoseconds
            memory.free(block)
            allocations.append((allocated - began) / 1000)
            copies.append((copied - allocated) / 1000)
        }
        return "{\"bytes\":\(frame.count),\"allocateMicros\":\(allocations),\"copyMicros\":\(copies)}"
    }

    private func refusal(_ params: [String: Any]) -> any Error {
        let detail = params["detail"] as? String ?? "the detail"
        switch params["kind"] as? String {
        case "invalidParams": return CraftError.InvalidParams(detail: detail)
        case "commandFailed":
            return CraftError.CommandFailed(
                command: params["command"] as? String ?? "layer.new", detail: detail,
                step: (params["step"] as? Int).map { UInt32($0) })
        case "notFound": return CraftError.NotFound(detail: detail)
        case "unsupported": return CraftError.Unsupported(detail: detail)
        case "cancelled": return CraftError.Cancelled
        case "io": return CraftError.Io(detail: detail)
        case "gpu": return CraftError.Gpu(detail: detail)
        case "internal": return CraftError.Internal(detail: detail)
        default: return NSError(domain: "stand-in", code: 1, userInfo: [NSLocalizedDescriptionKey: "no such kind"])
        }
    }

    /// Runs `work` on the engine's queue and resumes the caller from it, as the parent's engine answers.
    private func onEngineQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { caller in
            queue.async {
                caller.resume(with: Result { try work() })
            }
        }
    }

    /// Registers the stand-in under its noun: the one thing an app's engine plugin does at attach.
    static func register() {
        EngineRegistry.register(standInNoun) { _, _ in StandInEngine() }
    }
}

/// A flag one thread sets and another reads.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    /// Sets the flag, for good.
    func set() { lock.withLock { value = true } }

    /// Whether the flag has been set.
    var isSet: Bool { lock.withLock { value } }
}
