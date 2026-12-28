import CraftBridge
import Foundation
import dart_craft
import os

/// The noun the stand-in engine registers under.
let standInNoun = "stand-in"

/// An engine that is no Craft app's, for the bridge's own tests and the example app: it is registered through the
/// same registry a Craft plugin uses. Like the parent's engine it has one queue of its own, which runs every call
/// and resumes the caller from it.
///
/// Its methods, by the keys of their JSON parameters:
/// - `echo`: answers the parameters as they came.
/// - `fail` (`kind`, `detail`, `command`, `step`, `reason`): refuses with the parent's error of that kind; a `gpu` one
///   for the reason Dart names `reason` is in the words of `gpuWords`, in place of `detail`.
/// - `work` (`ms`): holds the engine's queue for that long.
/// - `big` (`bytes`): answers a JSON string of about that size, which it keeps until another size is asked, so a
///   program that walks the sizes up never has the smaller ones in memory beside the one it measures.
/// - `edit` (`bytes`): changes the engine's document, which is a count of the edits made, and answers as `big` does. A
///   reply the bridge refuses shows the change was made all the same.
/// - `edits`: answers the count of the document's edits, under `edits`.
/// - `memory`: answers how many bytes the system lets the app still allocate before it ends it, under `available`:
///   how a program that measures large replies says what sets its limit.
/// - `threads`: answers whether the last `recovery` ran on the main thread, under `recoveryOnMain`, or `null`
///   before one. It is what a test on a device can read of the bridge's threads here.
/// - `copyCost` (`width`, `height`, `reps`): copies its frame of that size into the bridge's own C memory `reps`
///   times and answers how many microseconds each allocation and each copy took.
/// - `previewCost` (`reps`): builds a preview's request of 1080 by 1920 pixels `reps` times and reads each back as a
///   frame's request is read, and answers how many microseconds each took: what the request costs a frame apart
///   from the frame.
/// - `previewRequest` (`source`, `seconds`, `width`, `height`): answers the request a preview's frame of `source` at
///   `seconds`, fitted inside `width` by `height`, is drawn from: a test hands it to the frame call to see what the
///   texture holds.
/// - `startFolders`: answers the folders this engine was started in, in the shape a start takes them: `container`,
///   `bundle`, `config`, `cache`, `models`, `staged`, `plugins` and `fonts`. It is how a test reads, from the engine
///   itself, where the host started it.
/// - `makeFile` (`name`): makes a file of that last part of `name` in the `config` folder it was started in and
///   answers its path under `path`. A name already there is refused with the `invalidParams` kind, and nothing is
///   overwritten. It makes nothing before it is asked to.
/// - anything else: refuses with the `notFound` kind.
///
/// As a job, `count` (`beats`, `ms`, `hold`, `latch`, `fail`) reports `beats` times, pausing `ms` before each report
/// and reading its cancel only there, as the parent's engine reads its own at a progress beat; it then holds the
/// queue `hold` ms more, refuses as `fail` says (a `fail` request's parameters) or answers how many it counted.
/// With `latch`, the pausing is the test's instead: the job waits at each report, and once more before it ends,
/// until a test opens the gate of that name to that step, so a test of a job waits on the job and not on a clock.
/// The `openLatch` request, answered before the engine's queue because the job is holding it, opens a gate from Dart.
/// Any other method runs as a job just as it runs as a request, and reports nothing.
///
/// Its frame is `width` by `height` pixels of premultiplied BGRA: the pixel at x, y is blue `7x + 1`, green `13y + 2`,
/// red `x + y + 3`, each the low byte, and opaque; the first pixel alone is translucent, the straight colour (200, 100,
/// 50) at an alpha of 128, which is the bytes 25, 50, 100, 128. Asked for straight RGBA it answers the same bytes under
/// that name, and asked for a PNG `standInPNG`. `claimWidth`, `claimHeight`, `drop` (bytes left off the end) and
/// `answerAs` (`png`, `rgba8Straight` or `bgra8Premultiplied`) make the answer wrong in that way, and `fail` refuses
/// the frame.
///
/// It can be previewed, and a request that carries a `preview` is a preview's frame, which answers `StandInPicture`
/// and none of the above. A preview's source is its own JSON: `width` and `height`, the pixel size of what it draws
/// (1080 by 1920 when left out); `background`, the colour behind it as `#rrggbb`; `opaque`, which asks for the frame
/// over that background, as a request that left `transparent` out would; `cost`, the milliseconds a frame holds the
/// engine's queue; `fail`, a `fail` request's parameters, which refuses the frame; and `failAfter`, how many frames of
/// such sources the engine draws before it refuses every later one. The request it builds from
/// one carries the source under `preview`, with the frame's `time`, its `width` and `height` fitted inside the size
/// asked and never above the content's own, and `transparent`.
final class StandInEngine: BridgeEngine, PreviewRequests, @unchecked Sendable {
    /// What the stand-in answers a frame asked for as a PNG with: a PNG file's first eight bytes, and its own name.
    static let standInPNG = Data([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]) + Data("stand-in".utf8)

    private let queue = DispatchQueue(label: "stand-in-engine")
    /// The folders the host started this engine in, as its start took them, or none while nothing started it.
    private let startFolders: Folders?

    init(startFolders: Folders? = nil) { self.startFolders = startFolders }
    private var big: (bytes: Int, text: String)?
    /// How many `edit` calls the engine has run: the stand-in's document, which a refused reply leaves changed.
    private var edits = 0
    private var frames: [String: Data] = [:]
    private var pictures: [String: [UInt8]] = [:]
    /// How many frames of a source that says `failAfter` the engine has drawn. Touched on the engine's queue only.
    private var failingFrames = 0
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
        // A test opening a gate, answered here and not on the engine's queue: a job waiting at a gate holds that queue.
        if method == "openLatch" {
            let opening = try object(params)
            guard let name = opening["name"] as? String, let to = opening["to"] as? Int else {
                throw CraftError.InvalidParams(detail: "a gate has a name and a step")
            }
            Self.latch(name).open(to: to)
            return "{}"
        }
        return try await onEngineQueue { try self.answer(method, params) }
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

    private let shutDowns = Counter()

    /// How many times the engine was asked to end: a host that ends an engine twice would show here.
    var shutDownCalls: Int { shutDowns.value }

    func shutDown() async throws {
        shutDowns.add()
        ending.set()
        try await onEngineQueue { self.isShutDown = true }
        Self.ended.add()
    }

    func job(_ method: String, params: String, progress: @escaping ProgressHandler) async throws -> String {
        // As the parent's job does: a cancel of the awaiting task is handed to the work, which reads it at its next
        // report; and as the work ends the call reads the cancel once more, so an answer given after that read is
        // thrown away and the cancel is what the call ends with. A failure of the engine's own stands, and it is
        // thrown before this last look.
        let stop = Flag()
        return try await withTaskCancellationHandler {
            let answered = try await onEngineQueue { try self.work(method, params, stop, progress) }
            if stop.isSet { throw CraftError.Cancelled }
            return answered
        } onCancel: {
            stop.set()
        }
    }

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        try await onEngineQueue { try self.render(params, format) }
    }

    func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams {
        try request(source, seconds, width, height)
    }

    private func previewCost(_ reps: Int) throws -> String {
        let source = try JSONSerialization.data(withJSONObject: [
            "width": StandInPicture.width, "height": StandInPicture.height,
        ])
        var builds: [UInt64] = []
        var reads: [UInt64] = []
        for rep in 0..<reps {
            let began = DispatchTime.now().uptimeNanoseconds
            let built = try request(source, Double(rep) / 30, StandInPicture.width, StandInPicture.height)
            let made = DispatchTime.now().uptimeNanoseconds
            _ = try object(built.params)["preview"]
            builds.append((made - began) / 1000)
            reads.append((DispatchTime.now().uptimeNanoseconds - made) / 1000)
        }
        return "{\"buildMicros\":\(builds),\"readMicros\":\(reads)}"
    }

    private func request(_ source: Data, _ seconds: Double, _ width: Int, _ height: Int) throws -> PreviewParams {
        guard let preview = try JSONSerialization.jsonObject(with: source) as? [String: Any] else {
            throw CraftError.InvalidParams(detail: "the source is no object")
        }
        let contentWidth = preview["width"] as? Int ?? StandInPicture.width
        let contentHeight = preview["height"] as? Int ?? StandInPicture.height
        // Fitted inside the size asked, and never above the content's own pixels.
        let scale = min(Double(width) / Double(contentWidth), Double(height) / Double(contentHeight), 1)
        let request: [String: Any] = [
            "preview": preview, "time": seconds,
            "width": max(1, Int((Double(contentWidth) * scale).rounded())),
            "height": max(1, Int((Double(contentHeight) * scale).rounded())),
            "transparent": !(preview["opaque"] as? Bool ?? false),
        ]
        return PreviewParams(
            params: String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self),
            contentWidth: contentWidth, contentHeight: contentHeight)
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
        let gate = (params["latch"] as? String).map(Self.latch)
        for beat in stride(from: 1, through: beats, by: 1) {
            if let gate {
                gate.pass(beat, stopped: { stop.isSet || ending.isSet })
            } else if pause > 0 {
                Thread.sleep(forTimeInterval: Double(pause) / 1000)
            }
            if stop.isSet || ending.isSet { throw CraftError.Cancelled }
            progress(UInt64(beat), UInt64(beats), beat == 1 ? nil : Double((beats - beat) * pause) / 1000)
        }
        if let gate {
            gate.pass(beats + 1, stopped: { stop.isSet || ending.isSet })
        } else if let hold = params["hold"] as? Int, hold > 0 {
            Thread.sleep(forTimeInterval: Double(hold) / 1000)
        }
        if let fail = params["fail"] as? [String: Any] { throw refusal(fail) }
        return "{\"counted\":\(beats)}"
    }

    private func render(_ text: String, _ asked: EngineFrameFormat) throws -> EngineFrame {
        if isShutDown { throw CraftError.Internal(detail: "the engine has been shut down") }
        let params = try object(text)
        if let preview = params["preview"] as? [String: Any] { return try renderPreview(params, preview, asked) }
        if let fail = params["fail"] as? [String: Any] { throw refusal(fail) }
        guard let width = params["width"] as? Int, let height = params["height"] as? Int else {
            throw CraftError.InvalidParams(detail: "a frame needs a width and a height")
        }
        let whole = asked == .png ? Self.standInPNG : frameOf(width, height)
        Self.largeAnswers.add()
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

    /// A frame of a preview, which the request says by carrying the preview's source.
    private func renderPreview(_ params: [String: Any], _ preview: [String: Any], _ format: EngineFrameFormat) throws
        -> EngineFrame
    {
        guard let width = params["width"] as? Int, let height = params["height"] as? Int else {
            throw CraftError.InvalidParams(detail: "a frame needs a width and a height")
        }
        if let fail = preview["fail"] as? [String: Any] {
            guard let after = preview["failAfter"] as? Int else { throw refusal(fail) }
            failingFrames += 1
            if failingFrames > after { throw refusal(fail) }
        }
        if let cost = preview["cost"] as? Int, cost > 0 { Thread.sleep(forTimeInterval: Double(cost) / 1000) }
        let background = params["transparent"] as? Bool ?? false ? nil : preview["background"] as? String ?? "#000000"
        // The picture is kept, as a real engine keeps what it has laid out, and each frame is a copy of its own: two
        // previews of one engine hold a frame each at the same moment.
        let key = "\(width)x\(height) \(background ?? "")"
        if pictures.count >= Self.picturesKept && pictures[key] == nil { pictures.removeAll() }
        var bytes = pictures[key] ?? StandInPicture.picture(width, height, background: background)
        pictures[key] = bytes
        StandInPicture.stamp(&bytes, width, height, seconds: params["time"] as? Double ?? 0)
        return EngineFrame(width: width, height: height, format: format, data: Data(bytes))
    }

    /// How many sizes of picture an engine keeps: a preview that is resized over and over holds no more.
    private static let picturesKept = 4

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
            Self.largeAnswers.add()
            return bigReply(params["bytes"] as? Int ?? 0)
        case "edit":
            edits += 1
            return bigReply(params["bytes"] as? Int ?? 0)
        case "edits": return "{\"edits\":\(edits)}"
        case "memory": return "{\"available\":\(os_proc_available_memory())}"
        case "threads":
            let onMain = recoveryRanOnMain.map { $0 ? "true" : "false" } ?? "null"
            return "{\"recoveryOnMain\":\(onMain)}"
        case "copyCost":
            return copyCost(params["width"] as? Int ?? 0, params["height"] as? Int ?? 0, params["reps"] as? Int ?? 0)
        case "previewCost": return try previewCost(params["reps"] as? Int ?? 0)
        case "previewRequest":
            guard let source = params["source"] as? [String: Any], let seconds = params["seconds"] as? Double,
                let width = params["width"] as? Int, let height = params["height"] as? Int
            else {
                throw CraftError.InvalidParams(
                    detail: "a preview's request needs a source, seconds, a width and a height")
            }
            return try request(JSONSerialization.data(withJSONObject: source), seconds, width, height).params
        case "startFolders": return try startFoldersJSON()
        case "makeFile": return try makeFile(params["name"] as? String ?? "")
        default: throw CraftError.NotFound(detail: "no method \(method)")
        }
    }

    /// What this engine was started in, as one JSON object in the shape a start takes its folders.
    private func startFoldersJSON() throws -> String {
        guard let folders = startFolders else {
            throw CraftError.Internal(detail: "no engine was started to be asked this")
        }
        return try json([
            "container": folders.container, "bundle": folders.bundle ?? NSNull(),
            "config": folders.config, "cache": folders.cache, "models": folders.models, "staged": folders.staged,
            "plugins": folders.plugins ?? NSNull(), "fonts": folders.fonts,
        ])
    }

    /// A file the test names, made in the config folder this engine was started in, answered by its path.
    private func makeFile(_ name: String) throws -> String {
        guard let folders = startFolders else {
            throw CraftError.Internal(detail: "no engine was started to be asked this")
        }
        let file = URL(fileURLWithPath: folders.config)
            .appendingPathComponent(name.components(separatedBy: "/").last ?? name)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path) {
            throw CraftError.InvalidParams(detail: "a file called \(name) is there already")
        }
        try Data("made\n".utf8).write(to: file, options: .withoutOverwriting)
        return try json(["path": file.path])
    }

    /// `object` as the JSON text an answer carries.
    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func frameOf(_ width: Int, _ height: Int) -> Data {
        if let kept = frames["\(width)x\(height)"] { return kept }
        let made = Self.pattern(width, height)
        frames["\(width)x\(height)"] = made
        return made
    }

    private func bigReply(_ bytes: Int) -> String {
        if let kept = big, kept.bytes == bytes { return kept.text }
        // Let go of before the next is made, so that the two are never held together.
        big = nil
        // Written in place, so that making a reply takes the reply's own size: a text joined from parts is copied as
        // it is joined, which would measure the stand-in's own memory and not the bridge's.
        let made = String(unsafeUninitializedCapacity: bytes + 2) { buffer in
            buffer.initialize(repeating: UInt8(ascii: "x"))
            buffer[0] = UInt8(ascii: "\"")
            buffer[bytes + 1] = UInt8(ascii: "\"")
            return bytes + 2
        }
        big = (bytes, made)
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
        case "gpu":
            return CraftError.Gpu(detail: (params["reason"] as? String).flatMap { Self.gpuWords[$0] } ?? detail)
        case "internal": return CraftError.Internal(detail: detail)
        case "busy": return CraftError.Busy(detail: detail)
        default: return NSError(domain: "stand-in", code: 1, userInfo: [NSLocalizedDescriptionKey: "no such kind"])
        }
    }

    /// Words the parent's core reads each reason of a GPU refusal in, by the name Dart knows the reason by. A
    /// `CraftError.Gpu` holds its words alone and the core reads the reason from them, so only these make one of a
    /// given reason.
    static let gpuWords = [
        "surfaceChanged": "the preview surface changed size or format; it is configured again, so the next frame draws",
        "surfaceLost": "the preview surface was lost; attach a new surface to preview again",
        "noSurface": "no surface",
        "noDevice": "there is no device to preview on",
        "surfaceRefused": "the preview surface does not offer Fifo, only [Mailbox]",
        "deviceError": "no Metal adapter",
    ]

    /// Runs `work` on the engine's queue and resumes the caller from it, as the parent's engine answers.
    private func onEngineQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { caller in
            queue.async {
                caller.resume(with: Result { try work() })
            }
        }
    }

    /// How many stand-in engines this process has started.
    static let started = Counter()

    /// How many of them have been shut down.
    static let ended = Counter()

    /// How many `big` replies, and frames that are no preview's, the engines have answered: what crosses in native memory
    /// where it is large. Each is counted before the bridge has it, so none it was answered is missing here.
    static let largeAnswers = Counter()

    /// The gates a test has named, under the name it gave them: asking twice asks for the same gate.
    static let latches = Latches()

    /// The gate called `name`, made if it is new: the test that named a gate in a job's parameters opens the gate that job waits at.
    static func latch(_ name: String) -> JobLatch { latches.named(name) }

    /// Registers the stand-in under its noun: the one thing an app's engine plugin does at attach.
    static func register() {
        EngineRegistry.register(standInNoun) { folders, _ in
            started.add()
            return StandInEngine(startFolders: folders)
        }
    }
}

/// A count several threads add to.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Counts one more.
    func add() { lock.withLock { count += 1 } }

    /// How many have been counted.
    var value: Int { lock.withLock { count } }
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

/// A gate a test opens: a job waiting at a gate waits until the test lets it take its next step. A step once opened
/// stays open, so a test hands over the next step and never has to race the engine for the one after it.
final class JobLatch: @unchecked Sendable {
    private let door = NSCondition()
    private var steps = 0

    /// Opens the gate to `to`: what waits at this step or an earlier one goes on, and what comes to those steps later waits for nothing.
    func open(to: Int) {
        door.lock()
        steps = max(steps, to)
        door.broadcast()
        door.unlock()
    }

    /// Waits for the gate to open to `step`, or until `stopped` says the engine was cancelled or is ending: a gate
    /// that never opens must not hold the engine's queue away from the cancel that would end its job. The wait wakes
    /// on its own often enough to see a stop set without a word to this gate, which is what a cancel and an engine's
    /// end are.
    func pass(_ step: Int, stopped: () -> Bool) {
        door.lock()
        while steps < step && !stopped() {
            door.wait(until: Date(timeIntervalSinceNow: 0.02))
        }
        door.unlock()
    }
}

/// The gates a test has named, kept by name: the same name always asks for the same gate.
final class Latches: @unchecked Sendable {
    private let lock = NSLock()
    private var gates: [String: JobLatch] = [:]

    /// The gate called `name`, made if it is new.
    func named(_ name: String) -> JobLatch {
        lock.withLock {
            if let gate = gates[name] { return gate }
            let gate = JobLatch()
            gates[name] = gate
            return gate
        }
    }
}
