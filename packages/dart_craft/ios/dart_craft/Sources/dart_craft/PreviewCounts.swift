import Foundation

/// What one preview's feed managed, counted since the preview was made, and how long its frames of the last second
/// took. Whoever holds it guards it.
struct PreviewCounts {
    private(set) var drawn: Int64 = 0
    private(set) var replaced: Int64 = 0
    private(set) var late: Int64 = 0

    /// When each frame of the last second was put into the texture, in microseconds, and how long it took.
    private var renders: [(at: Int64, millis: Double)] = []

    /// A frame that took `millis` was put into the texture at `atMicros`; `isLate` when it came after its period.
    mutating func drew(atMicros: Int64, millis: Double, isLate: Bool) {
        drawn += 1
        if isLate { late += 1 }
        renders.append((atMicros, millis))
        forget(before: atMicros - 1_000_000)
    }

    /// A request was replaced before it was drawn.
    mutating func replacedOne() { replaced += 1 }

    /// The counts, with the median render time of the second before `nowMicros`, or zero when no frame was drawn in
    /// it.
    mutating func message(nowMicros: Int64) -> PreviewStatsMessage {
        forget(before: nowMicros - 1_000_000)
        let sorted = renders.map(\.millis).sorted()
        return PreviewStatsMessage(
            drawn: drawn, replaced: replaced, late: late, renderMillis: sorted.isEmpty ? 0 : sorted[sorted.count / 2])
    }

    private mutating func forget(before micros: Int64) {
        renders.removeAll { $0.at < micros }
    }
}
