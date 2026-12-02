import BackgroundTasks
import Flutter
import UIKit

/// The identifier of the export's continued processing task: the app's own, with the task's name, which
/// `Info.plist` permits under the same words.
func exportTaskIdentifier(bundle: String) -> String {
    bundle + ".export"
}

/// The iOS 26 continued processing task of one export: the system shows its progress and lets the export run when the
/// app has left the foreground.
@available(iOS 26.0, *)
@MainActor
final class ContinuedExportTask: ExportSystemTask {
    private let task: BGContinuedProcessingTask

    init(_ task: BGContinuedProcessingTask) {
        self.task = task
    }

    /// Registers the handler the system calls once it has started a task the app asked for. It must happen before the
    /// app has finished launching.
    static func register(identifier: String, started: @escaping @MainActor (ContinuedExportTask) -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else {
                    return task.setTaskCompleted(success: false)
                }
                started(ContinuedExportTask(task))
            }
        }
    }

    /// Asks the system for a task, from the user's tap. The request fails when the system cannot start the task at
    /// once, since a tap that cannot start its export now is better told so than queued behind other work.
    static func request(identifier: String) throws {
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier, title: "Exporting", subtitle: "Making your movie")
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
    }

    func report(completed: Int64, total: Int64) {
        task.progress.totalUnitCount = total
        task.progress.completedUnitCount = completed
    }

    func onExpiry(_ handler: @escaping @Sendable () -> Void) {
        task.expirationHandler = handler
    }

    func end(success: Bool) {
        task.setTaskCompleted(success: success)
    }
}

/// The example's own way from Dart to the export's system task: Dart asks for the task from the user's tap, reports
/// the export's progress, and ends the task when the export is over; the system's taking its time back comes to Dart
/// as a `cancel` call. The library carries none of it.
@MainActor
final class ExportChannel {
    /// The name of the channel; `background_export.dart` holds the same.
    nonisolated static let name = "effects_dart_example/export_service"

    /// The app's channel, which the system's launch handler reaches.
    private static weak var current: ExportChannel?

    private let channel: FlutterMethodChannel
    private let session: ExportTaskSession
    private let askForTask: @MainActor () throws -> Void
    private var isolate: NSKeyValueObservation?

    /// Answers the calls of `messenger`'s Dart, and asks the system for a task with `askForTask`, which throws why it
    /// gives none. The channel's handler is what keeps this: Flutter lets go of it with the context of its engine, so
    /// this goes as the Dart that started the export does, and ends the task that Dart can end no more.
    @discardableResult
    init(
        messenger: any FlutterBinaryMessenger,
        later: @escaping Later = ExportChannel.after,
        askForTask: @escaping @MainActor () throws -> Void = ExportChannel.askTheSystem
    ) {
        channel = FlutterMethodChannel(name: Self.name, binaryMessenger: messenger)
        session = ExportTaskSession(later: later)
        self.askForTask = askForTask
        Self.current = self
        channel.setMethodCallHandler { [self] call, result in
            MainActor.assumeIsolated { handle(call, result) }
        }
    }

    deinit {
        // Flutter is in its own teardown here, so the task ends once that has returned.
        Task { @MainActor [session] in session.dartGone() }
    }

    /// Registers the system's launch handler for the task, where the system has such tasks. It must be called before
    /// the app has finished launching.
    static func registerLaunchHandler() {
        guard #available(iOS 26.0, *) else { return }
        ContinuedExportTask.register(identifier: exportTaskIdentifier(bundle: Bundle.main.bundleIdentifier ?? "")) {
            started($0)
        }
    }

    /// The system started `task`. One that arrives with no app to take it is ended at once, as the system asks of a
    /// task nobody uses.
    static func started(_ task: some ExportSystemTask) {
        guard let current else { return task.end(success: false) }
        current.session.arrived(task)
    }

    /// Hears a restart of `engine`'s Dart, as a hot restart is: the engine and its export run on, with nobody to report
    /// the export or to end its task, so the task ends here. Flutter runs the new Dart in an isolate of its own.
    func follow(_ engine: FlutterEngine) {
        isolate = engine.observe(\.isolateId) { [session] _, _ in
            Task { @MainActor in session.dartGone() }
        }
    }

    /// Asks the system for the app's continued processing task.
    private static func askTheSystem() throws {
        guard #available(iOS 26.0, *) else { throw NoSystemTask.beforeIOS26 }
        do {
            try ContinuedExportTask.request(
                identifier: exportTaskIdentifier(bundle: Bundle.main.bundleIdentifier ?? ""))
        } catch {
            throw NoSystemTask.refused(error)
        }
    }

    /// Runs `block` on the main thread once `delay` has passed.
    private static func after(_ delay: Duration, _ block: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            block()
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        switch call.method {
        case "start": start(token(in: arguments), result)
        case "progress":
            guard let done = (arguments?["done"] as? NSNumber)?.int64Value,
                let total = (arguments?["total"] as? NSNumber)?.int64Value
            else {
                return result(
                    FlutterError(
                        code: "bad-arguments", message: "progress takes the numbers done and total", details: nil))
            }
            session.report(token: token(in: arguments), done: done, total: total)
            result(nil)
        case "finish":
            session.finish(
                token: token(in: arguments), success: arguments?["success"] as? Bool ?? false)
            result(nil)
        // Where the app keeps files that outlive an update of it, as the proof of a killed export needs.
        case "filesDirectory": result(URL.applicationSupportDirectory.path)
        case "endProcess":
            // What the system does to a process that low memory takes: nothing of the app runs after it.
            result(nil)
            _exit(0)
        default: result(FlutterMethodNotImplemented)
        }
    }

    /// The token a message names its export by: one naming none names no export, and is no message of the one that
    /// stands.
    private func token(in arguments: [String: Any]?) -> Int64? {
        (arguments?["token"] as? NSNumber)?.int64Value
    }

    /// Answers nil once the system holds a task for the export, and why when it gives none. Flutter's context goes
    /// before this does, and nothing may be sent to it then, an answer neither.
    private func start(_ token: Int64?, _ result: @escaping FlutterResult) {
        guard let token else {
            return result(
                FlutterError(
                    code: "bad-arguments", message: "start names the export the service is asked for", details: nil))
        }
        let wait = session.asked(
            token: token,
            // The stop names the export it was told for: a cancel Dart kept in the channel for want of a listener
            // travels to the next export, which can tell by the token it is not its own.
            stop: { [weak self] in
                self?.channel.invokeMethod("cancel", arguments: ["token": token])
            },
            answer: { [weak self] none in if self != nil { result(none?.reason) } })
        do {
            try askForTask()
        } catch {
            session.gaveUp(wait: wait, error as? NoSystemTask ?? .refused(error))
        }
    }
}
