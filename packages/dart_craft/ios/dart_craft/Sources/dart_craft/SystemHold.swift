/// What an app says of the system's hold on one job: whether the job was started under a task of the system that holds
/// the app for it, and, in the order said, each later word that one holds it or no longer does. An engine that takes
/// such words listens here once its job runs, and what was said before that waits.
///
/// It is on the main actor, where the parent takes each word: so a word is told whole before the next, whichever call
/// carried it.
@MainActor public final class SystemHold {
    /// Whether a task of the system held the app for the job as it was started.
    public nonisolated let fromTheStart: Bool

    /// What was said before anyone listened.
    private var waiting: [Bool]
    private var handler: (@MainActor (_ held: Bool) -> Void)?

    /// The hold of a job started held where `fromTheStart` says so, with the words `waiting` said of it already.
    nonisolated init(fromTheStart: Bool, waiting: [Bool] = []) {
        self.fromTheStart = fromTheStart
        self.waiting = waiting
    }

    /// Hands `handler` each word said of the job after its start, once: that a task of the system holds the app for it
    /// from there on, or that none does any longer. The words that waited are handed over before this returns.
    public func listen(_ handler: @escaping @MainActor (_ held: Bool) -> Void) {
        self.handler = handler
        for held in waiting { handler(held) }
        waiting = []
    }

    /// Says that a task of the system holds the app for the job from here on, or that none does any longer.
    func say(held: Bool) {
        guard let handler else { return waiting.append(held) }
        handler(held)
    }
}
