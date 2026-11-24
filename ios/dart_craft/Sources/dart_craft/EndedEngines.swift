/// What a host remembers of the engines it has ended: which handles they were, what each one's `recovery` answered
/// at its start, and the end itself, so that a second shut down and a `recovery` after the first answer as the
/// parent's own engine does, which answers a second shut down once the engine has stopped, and `recovery` at any
/// time. Nothing else of an ended engine is kept: every other call of its handle is refused as not started, the same
/// refusal a handle that never started gets.
///
/// The memory is bounded: when more than `limit` engines have ended, the handle that ended longest ago is forgotten,
/// and is then refused as any handle that never started is. A host's detach clears it, with everything else of the
/// Flutter engine that went.
///
/// The host holds this in the state its lock guards, beside its table, so that a handle is always in the one or the
/// other.
struct EndedEngines: Sendable {
    /// How many ended engines a host remembers: an app that ends engines in two places does so close together.
    static let defaultLimit = 64

    private struct Ended: Sendable {
        let recovery: Result<EngineRecovery, any Error>
        let end: Task<Void, any Error>
    }

    private let limit: Int
    private var order: [Int64] = []
    private var remembered: [Int64: Ended] = [:]

    init(limit: Int = EndedEngines.defaultLimit) {
        self.limit = limit
    }

    /// The end of the engine under `handle`, or nil when the host does not remember it.
    func end(of handle: Int64) -> Task<Void, any Error>? { remembered[handle]?.end }

    /// What `recovery` answered for `handle`, or nil when the host does not remember it.
    func recovery(of handle: Int64) -> Result<EngineRecovery, any Error>? { remembered[handle]?.recovery }

    /// Remembers that `handle` is ending, with the answer its `recovery` gave, or the failure that was its answer,
    /// and `end`, which finishes when the engine has stopped, however it stopped.
    mutating func remember(_ handle: Int64, recovery: Result<EngineRecovery, any Error>, end: Task<Void, any Error>) {
        if remembered.updateValue(Ended(recovery: recovery, end: end), forKey: handle) == nil { order.append(handle) }
        while order.count > limit { remembered.removeValue(forKey: order.removeFirst()) }
    }

    /// Forgets every ended engine.
    mutating func clear() {
        order.removeAll()
        remembered.removeAll()
    }
}
