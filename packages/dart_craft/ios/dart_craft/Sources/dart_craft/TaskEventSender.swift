import CraftBridge
import Flutter
import Foundation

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
/// What waits for the main thread is bounded for each engine by the bound Dart gives (`bound(words:bytes:)`), in
/// words, a waiting `missed` among them, and in bytes of records: past either, the engine's backlog is dropped and told
/// as one `missed`, which a Dart answers by reading again what the records would have said. One engine that lands
/// tasks faster than the main thread sends them holds no more than that. A listener that comes before Dart gave the
/// bound is refused.
final class TaskEventSender: TaskEventsStreamHandler, @unchecked Sendable {
    /// What a listener that comes before Dart gave the bound is refused with.
    static let unbounded = "the task words were listened to before Dart gave their bound"

    /// The most words, a waiting `missed` among them, and the most bytes of records one engine holds.
    private struct Bound {
        let words: Int64
        let bytes: Int64
    }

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

        /// Adds `record`, unless it would pass `bound`, which collapses the backlog.
        mutating func add(_ record: Data, within bound: Bound) {
            let words = Int64(records.count + (missed ? 1 : 0) + 1)
            guard words <= bound.words, Int64(bytes + record.count) <= bound.bytes else {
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
    /// The bound Dart gave, or nil before it gave one. Guarded by `lock`, as all below is.
    private var bound: Bound?
    /// Set by Flutter on the main thread, and read there by every send.
    private var sink: PigeonEventSink<TaskEventMessage>?
    /// What each engine the host follows has still to send.
    private var engines: [Int64: Backlog] = [:]
    /// Whether a send is on its way to the main thread: it takes every word that waits when it runs.
    private var sending = false

    /// A sender that sends on `main`, the app's main queue unless a test names another.
    init(main: @escaping MainThread = mainQueue) {
        self.main = main
    }

    /// Takes `words`, a waiting `missed` among them, and `bytes` of records as what one engine may hold from now on:
    /// Dart's own bound, which it gives before it listens. A bound of no word or no byte is refused as invalid.
    func bound(words: Int64, bytes: Int64) throws {
        guard words >= 1, bytes >= 1 else {
            let refusal = "the task words were bounded by \(words) words and \(bytes) bytes: each must be at least 1"
            throw PigeonError(code: "invalidParams", message: refusal, details: ["detail": refusal])
        }
        lock.withLock { bound = Bound(words: words, bytes: bytes) }
    }

    override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<TaskEventMessage>) {
        lock.withLock {
            guard bound != nil else {
                sink.error(code: "internal", message: Self.unbounded, details: ["detail": Self.unbounded])
                return
            }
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
            // Nobody listens: dropped, and the next listener begins with a `missed`. A listener is taken only once a
            // bound is given.
            guard engines[handle] != nil, sink != nil, let bound else { return }
            // No `default`: a word the parent adds does not compile until it is told.
            switch event {
            case .landed(let record): engines[handle]?.add(Data(record.utf8), within: bound)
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
