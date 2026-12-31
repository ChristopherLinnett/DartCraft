import Flutter
import Foundation
import ObjectiveC
import Testing
import UIKit

@testable import dart_craft

/// What the words of the system's hold do to an export of a real engine, through the host Pigeon calls, the app's own
/// registration of the plugin and the parent's own background controller. The simulator's system gives no continued
/// processing task, and a test cannot leave the foreground, so the one thing stood in for is what UIKit answers the
/// controller: the task it asks UIKit for is the test's to run out.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2))) struct SystemHoldTests {
    private static let frameRate = 30
    /// The seconds of the exported composition: enough that the export still runs as a test ends the time it runs in.
    private static let seconds = 4

    /// An engine with a composition of ``seconds`` seconds, an empty folder for its export, and what UIKit answers.
    @MainActor private final class Fixture {
        let time: EngineBackgroundTime
        let folder = URL.temporaryDirectory.appending(path: "system-hold-\(UUID().uuidString)")
        private let plugin = DartCraftPlugin(textures: KeptTextures())
        private var engine: Int64 = 0
        private var session: Int64 = 0

        init(_ time: EngineBackgroundTime) async throws {
            self.time = time
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            session = try await plugin.host.beginSession().session
            engine = try await plugin.host.startEffects(gpu: .cpuOnly)
            try await plugin.host.exec(
                "comp.new",
                [
                    "width": 320, "height": 180, "frameRate": SystemHoldTests.frameRate,
                    "duration": SystemHoldTests.seconds,
                ], on: engine, session: session)
            try await plugin.host.exec("layer.newSolid", ["color": "#3366ff"], on: engine, session: session)
        }

        /// Starts the export as Dart's `export` does, and answers its job and its end once the engine has asked UIKit
        /// for the time it runs in, which is when it has begun.
        func export(systemHeld: Bool) async throws -> (job: Int64, end: Task<Void, any Error>) {
            let params = try JSONSerialization.data(withJSONObject: [
                "output": folder.appending(path: "shot.png").path(percentEncoded: false), "format": "png",
            ])
            let job = try await plugin.host.reserveJob()
            let end = Task { [plugin, session, engine] in
                _ = try await plugin.host.runJob(
                    session: session, handle: engine, job: job, method: "export",
                    params: FlutterStandardTypedData(bytes: params), systemHeld: systemHeld)
            }
            try await time.isAsked()
            return (job, end)
        }

        /// Runs out the time the export runs in. It fails where the export has ended by then, since one that no longer
        /// runs goes on past nothing.
        func runOut() throws {
            try #require(time.running == 1, "the export ended before its time ran out")
            time.runOut()
        }

        func say(systemHeld: Bool, of job: Int64) async throws {
            try await plugin.host.sayJobSystemHeld(job: job, held: systemHeld)
        }

        /// The names of what the export left in its folder.
        func left() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        }

        func end() async throws {
            try await time.isEnded()
            try await plugin.host.shutDown(handle: engine)
            try FileManager.default.removeItem(at: folder)
        }
    }

    @Test func anExportNoTaskOfTheSystemHoldsIsCancelledAsTheTimeOfTheEnginesOwnTaskRunsOut() async throws {
        try await overAnEngine { made in
            let export = try await made.export(systemHeld: false)
            try made.runOut()
            await expectCancelled(export.end)
            #expect(try made.left().isEmpty)
        }
    }

    @Test func anExportStartedHeldGoesOnPastTheTimeOfTheEnginesOwnTaskAndEndsWhole() async throws {
        try await overAnEngine { made in
            let export = try await made.export(systemHeld: true)
            try made.runOut()
            #expect(made.time.running == 0, "the engine ends its task as its time runs out")
            try await export.end.value
            #expect(try made.left().count == Self.frameRate * Self.seconds)
        }
    }

    @Test func anExportSaidHeldAsItRunsGoesOnPastTheTimeOfTheEnginesOwnTaskAndEndsWhole() async throws {
        try await overAnEngine { made in
            let export = try await made.export(systemHeld: false)
            try await made.say(systemHeld: true, of: export.job)
            try made.runOut()
            #expect(made.time.running == 0, "the engine ends its task as its time runs out")
            try await export.end.value
            #expect(try made.left().count == Self.frameRate * Self.seconds)
        }
    }

    @Test func anExportSaidHeldNoLongerAsksForTheTimeItNoLongerHasAndIsCancelledWhereThereIsNone() async throws {
        try await overAnEngine { made in
            let export = try await made.export(systemHeld: true)
            try made.runOut()
            made.time.grants = false
            try await made.say(systemHeld: false, of: export.job)
            #expect(made.time.asked == 2)
            await expectCancelled(export.end)
            #expect(try made.left().isEmpty)
        }
    }

    /// Runs `body` over an engine of its own, then ends the engine and gives UIKit back, however it went.
    private func overAnEngine(_ body: (Fixture) async throws -> Void) async throws {
        let time = EngineBackgroundTime()
        defer { time.giveBack() }
        let made = try await Fixture(time)
        do {
            try await body(made)
        } catch {
            try? await made.end()
            throw error
        }
        try await made.end()
    }

    /// Holds `export` to the end a cancel gives a job, as Dart reads it.
    private func expectCancelled(_ export: Task<Void, any Error>) async {
        let failure = await #expect(throws: PigeonError.self) { try await export.value }
        #expect(failure?.code == "cancelled")
    }
}

/// UIKit as the parent's background controller finds it: the time it asks for an export is counted, granted or not, and
/// runs out when a test says so. Anything else of the app that asks UIKit for time is answered by UIKit.
@MainActor
private final class EngineBackgroundTime {
    /// The name the controller asks for time under.
    nonisolated static let name = "CraftBridge export"

    /// How often the engine asked for time.
    private(set) var asked = 0
    /// Whether the next ask is granted.
    var grants = true
    /// The tasks granted and not yet ended, each with what the engine does as its time runs out.
    private var granted: [Int: () -> Void] = [:]
    private var restore: () -> Void = {}

    var running: Int { granted.count }

    init() {
        typealias Begin = @convention(c) (UIApplication, Selector, NSString?, (() -> Void)?) -> Int
        typealias End = @convention(c) (UIApplication, Selector, Int) -> Void
        let begin = #selector(UIApplication.beginBackgroundTask(withName:expirationHandler:))
        let end = #selector(UIApplication.endBackgroundTask(_:))
        // Their numbers are out of the way of UIKit's own, which count up from 1.
        var next = Int.max / 2
        guard let beginning = class_getInstanceMethod(UIApplication.self, begin),
            let ending = class_getInstanceMethod(UIApplication.self, end)
        else { preconditionFailure("UIApplication answers no background task") }
        let (itsBegin, itsEnd) = (method_getImplementation(beginning), method_getImplementation(ending))
        let ours: @convention(block) (UIApplication, NSString?, (() -> Void)?) -> Int = {
            [unowned self] app, name, out in
            guard name as String? == Self.name else {
                return unsafeBitCast(itsBegin, to: Begin.self)(app, begin, name, out)
            }
            asked += 1
            guard grants else { return UIBackgroundTaskIdentifier.invalid.rawValue }
            next += 1
            granted[next] = out ?? {}
            return next
        }
        let ourEnd: @convention(block) (UIApplication, Int) -> Void = { [unowned self] app, task in
            if granted.removeValue(forKey: task) == nil { unsafeBitCast(itsEnd, to: End.self)(app, end, task) }
        }
        method_setImplementation(beginning, imp_implementationWithBlock(ours))
        method_setImplementation(ending, imp_implementationWithBlock(ourEnd))
        restore = {
            method_setImplementation(beginning, itsBegin)
            method_setImplementation(ending, itsEnd)
        }
    }

    /// The time of every task the engine holds runs out, as UIKit says it: once to each.
    func runOut() {
        for task in granted.values { task() }
    }

    /// Waits until the engine has asked for time.
    func isAsked() async throws {
        for _ in 0..<600 where asked == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(asked > 0, "the engine asked for no time")
    }

    /// Waits until the engine has ended every task it was granted.
    func isEnded() async throws {
        for _ in 0..<600 where running > 0 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(running == 0, "the engine left a task of UIKit's running")
    }

    /// Lets UIKit answer for itself again.
    func giveBack() { restore() }
}
