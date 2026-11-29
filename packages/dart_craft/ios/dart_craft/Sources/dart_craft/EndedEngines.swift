/// What an engine's `recovery` answered at its start, as a host keeps it for after the engine's end: the engine's own
/// report, since the message it crosses in is not `Sendable`, weighed as it is made by the one measure a reply is held
/// to.
///
/// A report too large to carry is kept as the refusal it earns (`refusedIfOver`), so its texts are let go, and a
/// failure as the report of it that crosses, each of its texts held to `maxFailureTextBytes`, since what an engine
/// throws can be of any length and hold more than its words. Making it fails no start: whatever `read` throws is the
/// answer.
struct KeptRecovery: Sendable {
    /// The report, or the `PigeonError` that is the answer instead.
    let answer: Result<EngineRecovery, PigeonError>

    /// The bytes of UTF-8 of the report, at most `maxReplyBytes`, and 0 where a failure is kept in its place.
    let bytes: Int

    init(_ read: () throws -> EngineRecovery) {
        do {
            let report = try read()
            bytes = try CraftBridgeHost.message(of: report).refusedIfOver().textBytes
            answer = .success(report)
        } catch {
            bytes = 0
            answer = .failure(crossing(error))
        }
    }
}

/// What a host remembers of the engines it has ended: which handles they were, what each one's `recovery` answered
/// at its start, and the end itself, so that a second shut down and a `recovery` after the first answer as the
/// parent's own engine does, which answers a second shut down once the engine has stopped, and `recovery` at any
/// time. Nothing else of an ended engine is kept: every other call of its handle is refused as not started, the same
/// refusal a handle that never started gets.
///
/// The memory is bounded: when more than `limit` engines have ended, the handle that ended longest ago is forgotten,
/// and is then refused as any handle that never started is. The reports it keeps are bounded too, at `maxReplyBytes`
/// together: one that needs room takes it from the oldest, each let go whole. A `recovery` of an engine whose report
/// was let go is refused as not started, and its handle stays remembered, so a second shut down of it still succeeds.
/// Only a report that takes room is ever let go for it, so what is kept in the place of one too large stays, as a
/// failure does. A host's detach clears the memory, with everything else of the Flutter engine that went.
///
/// The host holds this in the state its lock guards, beside its table, so that a handle is always in the one or the
/// other. The detach takes that lock on the main thread, so no text is read here.
struct EndedEngines: Sendable {
    /// How many ended engines a host remembers: an app that ends engines in two places does so close together.
    static let defaultLimit = 64

    private struct Ended: Sendable {
        /// Nil once the report was let go.
        var recovery: KeptRecovery?
        let end: Task<Void, any Error>

        var bytes: Int { recovery?.bytes ?? 0 }
    }

    private let limit: Int
    private var order: [Int64] = []
    private var remembered: [Int64: Ended] = [:]

    init(limit: Int = EndedEngines.defaultLimit) {
        self.limit = limit
    }

    /// The end of the engine under `handle`, or nil when the host does not remember it.
    func end(of handle: Int64) -> Task<Void, any Error>? { remembered[handle]?.end }

    /// What `recovery` answered for `handle`, or nil when the host does not remember it or has let its report go.
    func recovery(of handle: Int64) -> Result<EngineRecovery, PigeonError>? { remembered[handle]?.recovery?.answer }

    /// Remembers that `handle` is ending, with what its `recovery` answered at its start, and `end`, which finishes
    /// when the engine has stopped, however it stopped. The room is made first, so the memory never holds more than
    /// its bounds.
    mutating func remember(_ handle: Int64, recovery: KeptRecovery, end: Task<Void, any Error>) {
        while order.count >= limit { remembered.removeValue(forKey: order.removeFirst()) }
        var room = maxReplyBytes - remembered.values.reduce(0) { $0 + $1.bytes }
        for oldest in order where room < recovery.bytes {
            guard let ended = remembered[oldest], ended.bytes > 0 else { continue }
            room += ended.bytes
            remembered[oldest]?.recovery = nil
        }
        order.append(handle)
        remembered[handle] = Ended(recovery: recovery, end: end)
    }

    /// Forgets every ended engine.
    mutating func clear() {
        order.removeAll()
        remembered.removeAll()
    }
}
