import CraftBridge
import Flutter
import Foundation

/// The one place a word of an engine's background tasks is sent to Dart: each task that lands, with its record, and
/// each word that tasks may have landed untold, of every engine the host started, each naming its engine.
///
/// An engine tells its listener on its own thread, between two calls. Flutter takes a message for Dart on the main
/// thread alone, so every send is handed to `main`, and the words go in the order the engine told them, whatever order
/// the main thread runs the sends in: each send takes every word that waits, the oldest first. None is paced or
/// replaced, as a job's progress is: each is one task, told once, and whoever keeps anything of the engine's document
/// reads it again for each.
final class TaskEventSender: TaskEventsStreamHandler, @unchecked Sendable {
    /// One word as it waits to be sent: Flutter's typed data is not `Sendable`, so the message is made on the main
    /// thread, as it is sent.
    private struct Told {
        let handle: Int64
        let landed: Data?
    }

    private let main: MainThread
    private let lock = NSLock()
    /// Set by Flutter on the main thread, and read there by every send. Guarded by `lock`, as `waiting` is.
    private var sink: PigeonEventSink<TaskEventMessage>?
    /// The words posted and not sent yet, the oldest first.
    private var waiting: [Told] = []

    /// A sender that sends on `main`, the app's main queue unless a test names another.
    init(main: @escaping MainThread = mainQueue) {
        self.main = main
    }

    override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<TaskEventMessage>) {
        lock.withLock { self.sink = sink }
    }

    override func onCancel(withArguments arguments: Any?) {
        lock.withLock { sink = nil }
    }

    /// Hands `event` of the engine under `handle` over to be sent, from the engine's own thread.
    func post(handle: Int64, event: TaskEvent) {
        // No `default`: a word the parent adds does not compile until it is told.
        let landed: Data? =
            switch event {
            case .landed(let record): Data(record.utf8)
            case .missed: nil
            }
        lock.withLock { waiting.append(Told(handle: handle, landed: landed)) }
        main(0) { self.send() }
    }

    private func send() {
        let (words, sink) = lock.withLock { () -> ([Told], PigeonEventSink<TaskEventMessage>?) in
            defer { waiting = [] }
            return (waiting, self.sink)
        }
        // Nobody listens between a restart of Dart and its next listen: the words are dropped.
        guard let sink else { return }
        for word in words {
            sink.success(
                TaskEventMessage(
                    handle: word.handle, landed: word.landed.map { FlutterStandardTypedData(bytes: $0) }))
        }
    }
}
