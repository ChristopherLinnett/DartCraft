import Foundation

/// Which composition frame a play shows at a moment: Dart's `PreviewPlayback.timeAt` and the Android pacer hold the
/// same rule, and an app draws its playhead from the first while the pacer draws from this.
///
/// Frame `first + passed`, where `first` is the frame nearest to `from` and `passed` the whole composition frames
/// elapsed at `rate`, counted towards zero; wrapped back to `first` at `until` when `loop`, held at `until`
/// otherwise; never below frame zero.
struct PlayClock: Sendable {
    let from: Double
    let framesPerSecond: Double
    let rate: Double
    let until: Double?
    let loop: Bool

    private var first: Int64 { Int64((from * framesPerSecond).rounded()) }

    /// The frame for a vsync `elapsedMicros` after the one the play started at.
    func frame(atMicros elapsedMicros: Int64) -> Int64 {
        let elapsed = max(0, elapsedMicros)
        // Written as Dart writes it, operation for operation, so the two never disagree about a frame.
        let passed = Int64((Double(elapsed) * rate * framesPerSecond / 1_000_000).rounded(.towardZero))
        var frame = first + passed
        if let until {
            let span = Int64((until * framesPerSecond).rounded()) - first
            if span == 0 {
                frame = first
            } else if passed != 0 && (passed > 0) == (span > 0) {
                // The play moves towards its end: it wraps there, or stays there.
                if loop {
                    frame = first + passed % span
                } else if abs(passed) >= abs(span) {
                    frame = first + span
                }
            }
        }
        return max(0, frame)
    }

    /// The composition time of `frame`, in seconds.
    func seconds(of frame: Int64) -> Double { Double(frame) / framesPerSecond }

    /// Whether the play shows `frame` from now on, whatever the moment: it has reached an end it does not wrap at.
    func stays(at frame: Int64) -> Bool {
        if rate == 0 { return true }
        guard let until, !loop else { return false }
        let last = Int64((until * framesPerSecond).rounded())
        return frame == max(0, last) && (last == first || (rate > 0) == (last > first))
    }

    /// How long one frame of the play stays up, in microseconds: endless for a play that stands still.
    var periodMicros: Double { 1_000_000 / (framesPerSecond * abs(rate)) }
}
