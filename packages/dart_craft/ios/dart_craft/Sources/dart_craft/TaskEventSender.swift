import CraftBridge
import Flutter
import Foundation

/// The most words of one engine that wait for the main thread to send them; past it they are told as one `missed`.
let maxTaskBacklogWords = 64

/// The most bytes of records of one engine that wait for the main thread; past it they are told as one `missed`.
let maxTaskBacklogBytes = 1024 * 1024

/// The one place a word of an engine's background tasks is sent to Dart: each task that lands, with its record, and
/// each word that tasks may have landed untold, of every engine the host follows, each naming its engine.
///
/// An engine tells its listener on its own thread, between two calls. Flutter takes a message for Dart on the main
/// thread alone, so the words wait for `main`, one send at a time, which takes every word that waits, each engine's in
/// the order it told them.
///
/// A listener is told from the moment it is ready and never what came before: a word told while nobody listens is
/// dropped, and a listener's first word for every engine is `missed`, since a task may have landed before it was ready
/// (Dart listens before this side hears that it does). So a Dart that reads its document again on `missed` misses no
/// landing, and no word of one listener reaches the next.
///
/// What waits for the main thread is bounded for each engine: past `maxTaskBacklogWords` words or `maxTaskBacklogBytes`
/// bytes of records, the engine's backlog is dropped and told as one `missed`, which a Dart answers by reading again
/// what the records would have said. One engine that lands tasks faster than the main thread sends them holds no more
/// than that.
final class TaskEventSender: TaskEventsStreamHandler, @unchecked Sendable {
    /// What one engine has still to send: a `missed` first, when one waits, then its records in order. Flutter's typed
    /// data is not `Sendable`, so a record waits as bytes and its message is made on the main thread, as it is sent.
    private struct Backlog {
        var missed = false
        var records: [Data] = []
        var bytes = 0

        /// Drops the records that wait, and tells a `missed` in their place.
        mutating func collapse() {
            missed = true
            records = []
            bytes = 0
        }

        /// Adds `record`, unless it would pass the bound, which collapses the backlog.
        mutating func add(_ record: Data) {
            guard records.count < maxTaskBacklogWords, bytes + record.count <= maxTaskBacklogBytes else {
                collapse()
                return
            }
            records.append(record)
            bytes += record.count
        }

        /// The words that wait, a `missed` as no record, and nothing waits after.
        mutating func take() -> [Data?] {
            let words: [Data?] = (missed ? [nil] : []) + records.map { $0 }
            self = Backlog()
            return words
        }
    }

    private let main: MainThread
    private let lock = NSLock()
    /// Set by Flutter on the main thread, and read there by every send. Guarded by `lock`, as all below is.
    private var sink: PigeonEventSink<TaskEventMessage>?
    /// What each engine the host follows has still to send.
    private var engines: [Int64: Backlog] = [:]
    /// Whether a send is on its way to the main thread: it takes every word that waits when it runs.
    private var sending = false

    /// A sender that sends on `main`, the app's main queue unless a test names another.
    init(main: @escaping MainThread = mainQueue) {
        self.main = main
    }

    override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<TaskEventMessage>) {
        lock.withLock {
            self.sink = sink
            for handle in engines.keys { engines[handle]?.collapse() }
            sendSoon()
        }
    }

    override func onCancel(withArguments arguments: Any?) {
        lock.withLock {
            sink = nil
            for handle in engines.keys { _ = engines[handle]?.take() }
        }
    }

    /// Begins taking the words of the engine under `handle`, which has just started.
    func follow(_ handle: Int64) {
        lock.withLock { engines[handle] = Backlog() }
    }

    /// Drops what the engine under `handle` has still to send, and whatever it tells later: it has ended.
    func forget(_ handle: Int64) {
        lock.withLock { engines[handle] = nil }
    }

    /// Hands `event` of the engine under `handle` over to be sent, from the engine's own thread.
    func post(handle: Int64, event: TaskEvent) {
        lock.withLock {
            // Nobody listens: dropped, and the next listener begins with a `missed`.
            guard engines[handle] != nil, sink != nil else { return }
            // No `default`: a word the parent adds does not compile until it is told.
            switch event {
            case .landed(let record): engines[handle]?.add(Data(record.utf8))
            case .missed: engines[handle]?.collapse()
            }
            sendSoon()
        }
    }

    /// Posts a send to the main thread, unless one is on its way. Called under `lock`.
    private func sendSoon() {
        guard !sending else { return }
        sending = true
        main(0) { self.send() }
    }

    /// Sends every word that waits, on the main thread, where Flutter also tells this of a listener, so no listener
    /// comes or goes between the words taken and their send.
    private func send() {
        let (sink, words) = lock.withLock { () -> (PigeonEventSink<TaskEventMessage>?, [(Int64, [Data?])]) in
            sending = false
            var words: [(Int64, [Data?])] = []
            for handle in engines.keys.sorted() {
                words.append((handle, engines[handle]?.take() ?? []))
            }
            return (self.sink, words)
        }
        guard let sink else { return }
        for (handle, told) in words {
            for landed in told {
                sink.success(
                    TaskEventMessage(handle: handle, landed: landed.map { FlutterStandardTypedData(bytes: $0) }))
            }
        }
    }
}
