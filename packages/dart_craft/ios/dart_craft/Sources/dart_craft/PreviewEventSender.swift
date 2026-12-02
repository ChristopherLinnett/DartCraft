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
/// A call's own answer is never sent here: it is the reply of the call.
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

    /// Hands `event` over to be sent, from whatever thread the preview reports on.
    func post(_ event: PreviewEventMessage) {
        let send = lock.withLock { () -> Bool in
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
            // A send is already on its way to the main thread: it takes this event with the rest.
            if posted { return false }
            posted = true
            return true
        }
        if send { main(0) { self.send() } }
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
        // Nobody listens between a restart of Dart and its next listen: the events are dropped.
        guard let sink else { return }
        for event in events { sink.success(event) }
    }
}
