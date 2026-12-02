import Foundation

/// The system's own task for an export, as far as the export needs it: somewhere to report progress to, a way to
/// hear that the system wants the time back, and a way to say the work has ended. The rules below hold of any
/// such task, so a test runs them over one of its own.
@MainActor
protocol ExportSystemTask: AnyObject {
    /// Tells the system how far the export has come.
    func report(completed: Int64, total: Int64)
    /// Runs `handler` when the system is about to take the export's time away, on any thread.
    func onExpiry(_ handler: @escaping @Sendable () -> Void)
    /// Tells the system the work has ended.
    func end(success: Bool)
}

/// What the system's bar shows of an export that has written `done` of `total` frames: open-ended until the engine
/// says how many there are, and never past its end.
func progressUnits(done: Int64, total: Int64) -> (completed: Int64, total: Int64) {
    guard total > 0 else { return (0, 0) }
    return (min(max(done, 0), total), total)
}

/// Runs a block on the main thread once a time has passed.
typealias Later = @MainActor (Duration, @escaping @MainActor () -> Void) -> Void

/// Why the system holds no task for an export, in words a person can look up.
struct NoSystemTask: Error, Equatable {
    /// iOS has continued processing tasks from iOS 26 on.
    static let beforeIOS26 = NoSystemTask(reason: "iOS has no continued processing task before iOS 26")
    /// The system took the request and started nothing.
    static let notStarted = NoSystemTask(reason: "the system started no task in time")

    /// The words.
    let reason: String

    /// What the system refused the request with, by its own name and number of it.
    static func refused(_ error: any Error) -> NoSystemTask {
        let refusal = error as NSError
        return NoSystemTask(reason: "\(refusal.domain) \(refusal.code)")
    }
}

/// The system's task of the export that runs, from the user's tap to the export's end.
///
/// The system starts a task some time after it was asked for, so a start waits for it and is answered once it arrived
/// or was given up on. An end asked for meanwhile waits too, and is taken when the task arrives. The task is held for
/// as long as the Dart that started the export is there to end it, and no longer: one nobody ends keeps
/// the app running in the background for nothing, and a stop of it would be told to a Dart that holds another export.
/// Everything here runs on the main thread, as the channel and the system's launch handler do.
@MainActor
final class ExportTaskSession {
    /// How long a start waits for the system to start its task before the export goes on without one.
    static let startPatience = Duration.seconds(5)

    private enum Phase {
        case idle
        /// A start waits for the system's task. `end` is how the export ended, once its end was asked for meanwhile.
        case waiting(end: Bool?)
        case held(any ExportSystemTask)
    }

    private var phase = Phase.idle
    /// Which export every message is read as the start of: the token the newest start named. The last reports and
    /// the end of an export that is over can reach the session after the next export started; a message naming any
    /// other export, or none, ends no task, moves no bar and changes nothing of the export that stands. A start
    /// names a fresh token, and the finish of the export that stands frees its place. A token means nothing beyond
    /// being no other export's.
    private var serving: Int64?
    private var answers: [(NoSystemTask?) -> Void] = []
    /// Which wait is the current one, so a wait that gives up never ends the wait of a later start.
    private var waits = 0
    private var stopExport: () -> Void = {}
    private let later: Later

    /// A session that runs what it is to do after a time with `later`.
    init(later: @escaping Later) {
        self.later = later
    }

    /// A start was asked for, of the export `token` names; `stop` stops that export when the system takes its time
    /// back. `answer` is told once the system holds a task, with nil, or once the wait is given up, with why there is
    /// none. The task of an export that went before, which nobody has ended, is ended. Returns the number of this
    /// wait, which `gaveUp` takes.
    @discardableResult
    func asked(token: Int64, stop: @escaping () -> Void, answer: @escaping (NoSystemTask?) -> Void) -> Int {
        if case .held(let before) = phase {
            before.end(success: false)
        }
        phase = .waiting(end: nil)
        serving = token
        stopExport = stop
        answers.append(answer)
        waits += 1
        let wait = waits
        // A task the system never starts must not hold the export back.
        later(Self.startPatience) { [weak self] in self?.gaveUp(wait: wait, .notStarted) }
        return wait
    }

    /// The system started `task`. A task nobody asked for, or that the end was already asked for, is ended at once.
    func arrived(_ task: some ExportSystemTask) {
        guard case .waiting(let end) = phase else { return task.end(success: false) }
        phase = end == nil ? .held(task) : .idle
        answer(nil)
        if let end {
            return task.end(success: end)
        }
        task.onExpiry { [weak self, weak task] in
            Task { @MainActor in
                guard let self, let task, case .held(let held) = self.phase, held === task else { return }
                self.stopExport()
            }
        }
    }

    /// The system refused the task, or the wait for it ran out: the export goes on without one. Does nothing to a
    /// wait that is not the number `wait`, which is a start that came after.
    func gaveUp(wait: Int, _ none: NoSystemTask) {
        guard case .waiting = phase, wait == waits else { return }
        phase = .idle
        answer(none)
    }

    /// The export `token` names has ended, `success` when it is whole: its task ends with it. An end naming any other
    /// export is no end of the one that stands, and while a start waits, the end is taken once that start has settled.
    func finish(token: Int64?, success: Bool) {
        guard let token, token == serving else { return }
        serving = nil
        ending(success: success)
    }

    /// The Dart that started the export is gone, and nobody is left to tell of a stop or to end the task, so the task
    /// ends here. Nothing is answered, since what would be told is gone too.
    func dartGone() {
        answers = []
        serving = nil
        ending(success: false)
    }

    /// The export `token` names has written `done` of `total` frames; one naming any other export moves no bar.
    func report(token: Int64?, done: Int64, total: Int64) {
        guard let token, token == serving, case .held(let task) = phase else { return }
        let units = progressUnits(done: done, total: total)
        task.report(completed: units.completed, total: units.total)
    }

    /// The end the export that stands came to: the task ends with it, or an end waited by a start is taken once
    /// that start has settled.
    private func ending(success: Bool) {
        switch phase {
        case .idle: break
        case .waiting: phase = .waiting(end: success)
        case .held(let task):
            phase = .idle
            task.end(success: success)
        }
    }

    private func answer(_ none: NoSystemTask?) {
        let waiting = answers
        answers = []
        for told in waiting { told(none) }
    }
}
