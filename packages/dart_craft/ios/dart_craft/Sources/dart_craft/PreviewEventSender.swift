import Flutter
import Foundation

/// The one place a preview's reports are sent to Dart: its status, the frame it put into its texture, its statistics
/// and its size in use.
///
/// A preview reports from whatever thread it draws on, as often as it draws. Flutter takes a message for Dart on the
/// main thread alone, so every send is handed to `main`. At most one send is on its way: what a preview reports
/// meanwhile replaces, part by part, what it had still to send, so a busy UI thread hears the newest of each part
/// once and never works through a queue of frames nobody could draw. A status that carries a failure, and a status
/// of `lost`, are the one part a newer one never replaces unsent: the first says why a play ended, the second that
/// the platform took the surface, and a frame drawn a moment later undoes neither, so each is sent as it was and
/// the newer status after it.
///
/// A call's own answer is never sent here: it is the reply of the call. What the call had told before it answered
/// is, and it waits on this sender: `post` hands back the number of the send carrying what it posted — its ticket,
/// which `awaitSent` holds the answer to until that send has gone, so Dart hears the answer of a drawn frame never
/// before the news that frame brought. A call that posted nothing takes no ticket and waits on nothing, whatever
/// any call has on its way.
final class PreviewEventSender: PreviewEventsStreamHandler, @unchecked Sendable {
    private let main: MainThread
    private let lock = NSLock()
    /// Set by Flutter on the main thread, and read there by every send. Guarded by `lock`, as the rest is.
    private var sink: PigeonEventSink<PreviewEventMessage>?
    /// What each preview has still to send, one event or more where a status a newer one may not replace stands
    /// before it, and the order they first reported in.
    private var waiting: [Int64: [PreviewEventMessage]] = [:]
    private var order: [Int64] = []
    /// Whether a send is on its way to the main thread.
    private var posted = false
    /// How many sends the main thread has been asked for, and how many it has finished.
    private var asked = 0
    private var sent = 0
    /// Answers held for a send, with the send count each of them waits for.
    private var awaitingSent: [(Int, CheckedContinuation<Void, Never>)] = []

    /// A sender that sends on `main`, the app's main queue unless a test names another.
    init(main: @escaping MainThread = mainQueue) {
        self.main = main
    }

    override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<PreviewEventMessage>) {
        lock.withLock { self.sink = sink }
    }

    override func onCancel(withArguments arguments: Any?) {
        lock.withLock { sink = nil }
    }

    /// Hands `event` over to be sent, from whatever thread the preview reports on, and hands back its ticket: the
    /// number of the send that will carry it — the one already on its way, or the one this post starts. The answer
    /// of the call that posted it waits on this, through `awaitSent`, and on nothing any other call left behind.
    func post(_ event: PreviewEventMessage) -> Int {
        let (starts, ticket) = lock.withLock { () -> (Bool, Int) in
            if var held = waiting[event.preview], let last = held.last {
                if standsUnsent(last, event) {
                    held.append(event)
                } else {
                    held[held.count - 1] = PreviewEventMessage(
                        preview: event.preview, status: event.status ?? last.status, shown: event.shown ?? last.shown,
                        stats: event.stats ?? last.stats, size: event.size ?? last.size)
                }
                waiting[event.preview] = held
            } else {
                waiting[event.preview] = [event]
                order.append(event.preview)
            }
            // The news now rides the send that takes it: the numbered send already on its way, or the one this
            // post starts.
            if posted { return (false, asked) }
            posted = true
            asked += 1
            return (true, asked)
        }
        if starts { main(0) { self.send() } }
        return ticket
    }

    /// Waits until the send `ticket` has been sent, or dropped for having nobody to tell: the answer of a call
    /// comes through this before it is given, so that whatever that call had told before it answered reaches Dart
    /// before the answer, never after it. The wait is for the send carrying what the call itself posted, and for
    /// nothing any other call has on its way: a call that posted nothing carries no ticket, and a send already
    /// gone waits on nothing; both answer at once.
    func awaitSent(_ ticket: Int?) async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let waits = lock.withLock { () -> Bool in
                guard let ticket, sent < ticket else { return false }
                awaitingSent.append((ticket, waiter))
                return true
            }
            if !waits { waiter.resume() }
        }
    }

    /// Drops what `preview` has still to send: it has ended, and Dart has nobody left to tell.
    func forget(_ preview: Int64) {
        lock.withLock {
            waiting[preview] = nil
            order.removeAll { $0 == preview }
        }
    }

    /// Whether `event` goes beside `last` instead of replacing it: a status that carries a failure says why a play
    /// ended, and a status of `lost` that the platform took the surface, and a status told a moment later undoes
    /// neither. Dart has to hear both the trip and where the preview came back to.
    private func standsUnsent(_ last: PreviewEventMessage, _ event: PreviewEventMessage) -> Bool {
        guard let status = last.status, event.status != nil else { return false }
        return status.failure != nil || status.state == .lost
    }

    private func send() {
        let (events, sink) = lock.withLock { () -> ([PreviewEventMessage], PigeonEventSink<PreviewEventMessage>?) in
            posted = false
            let events = order.flatMap { waiting[$0] ?? [] }
            waiting.removeAll()
            order.removeAll()
            return (events, self.sink)
        }
        defer {
            let due = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                sent += 1
                let ready = awaitingSent.filter { $0.0 <= sent }.map { $0.1 }
                awaitingSent.removeAll { $0.0 <= sent }
                return ready
            }
            for waiter in due { waiter.resume() }
        }
        // Nobody listens between a restart of Dart and its next listen: the events are dropped, sent all the same.
        guard let sink else { return }
        for event in events { sink.success(event) }
    }
}
