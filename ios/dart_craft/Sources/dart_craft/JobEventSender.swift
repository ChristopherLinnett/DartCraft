import Flutter
import Foundation

/// Where a sender does its sending: the main thread, the only one Flutter takes a message for Dart from. Runs work
/// on it, no sooner than so many milliseconds from now.
typealias MainThread = @Sendable (_ delayMillis: Int64, _ work: @escaping @Sendable () -> Void) -> Void

/// The app's main queue.
let mainQueue: MainThread = { delay, work in
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(delay)), execute: work)
}

/// The one place a job event is sent to Dart.
///
/// An engine reports progress on its own thread, as often as it likes. Flutter takes a message for Dart on the main
/// thread alone, so every send is handed to `main`. A job gets at most one event every `intervalMillis`: a report
/// that comes sooner waits, and a newer one replaces it, so a fast export never floods the UI isolate with reports
/// nobody could draw.
///
/// A job is sent for from `follow` to `forget`, the moments it begins and ends: a report for any other job is
/// dropped, so nothing is sent for a job once it has ended, whatever its engine still reports.
///
/// A job's answer is never sent here: it is the reply of the call that runs the job.
final class JobEventSender: JobEventsStreamHandler, @unchecked Sendable {
    /// One frame of a 60 Hz screen: no screen shows a job's progress more often.
    static let intervalMillis: Int64 = 16

    private struct Beat {
        var newest: JobEventMessage?
        var sentAt: Int64?
        var waiting = false
    }

    private let main: MainThread
    private let now: @Sendable () -> Int64
    private let lock = NSLock()
    /// Set by Flutter on the main thread, and read there by every send. Guarded by `lock`, as `beats` is.
    private var sink: PigeonEventSink<JobEventMessage>?
    /// What each running job has still to send, and when it last sent.
    private var beats: [Int64: Beat] = [:]

    /// A sender that sends on `main`, the app's main queue unless a test names another, and reads the time, in
    /// milliseconds, from `now`.
    init(
        main: @escaping MainThread = mainQueue,
        now: @escaping @Sendable () -> Int64 = { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
    ) {
        self.main = main
        self.now = now
    }

    override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<JobEventMessage>) {
        lock.withLock { self.sink = sink }
    }

    override func onCancel(withArguments arguments: Any?) {
        lock.withLock { sink = nil }
    }

    /// Begins sending for `job`, which is about to run.
    func follow(_ job: Int64) {
        lock.withLock { beats[job] = Beat() }
    }

    /// Hands `event` over to be sent, from whatever thread the engine reports on.
    func post(_ event: JobEventMessage) {
        let wait = lock.withLock { () -> Int64? in
            guard var beat = beats[event.job] else { return nil }
            defer { beats[event.job] = beat }
            beat.newest = event
            // A send is already on its way to the main thread: it takes this event instead of the one it was posted for.
            if beat.waiting { return nil }
            beat.waiting = true
            return beat.sentAt.map { max(0, $0 + Self.intervalMillis - now()) } ?? 0
        }
        guard let wait else { return }
        let job = event.job
        main(wait) { self.send(job) }
    }

    /// Drops what `job` has still to send, and whatever is reported for it later: it has ended, and its answer is
    /// what Dart hears next.
    func forget(_ job: Int64) {
        lock.withLock { beats[job] = nil }
    }

    private func send(_ job: Int64) {
        let (event, sink) = lock.withLock { () -> (JobEventMessage?, PigeonEventSink<JobEventMessage>?) in
            guard var beat = beats[job] else { return (nil, nil) }
            defer { beats[job] = beat }
            beat.waiting = false
            beat.sentAt = now()
            let event = beat.newest
            beat.newest = nil
            return (event, self.sink)
        }
        // Nobody listens between a restart of Dart and its next listen: the event is dropped.
        if let event, let sink { sink.success(event) }
    }
}
