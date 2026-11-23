import Foundation
import QuartzCore

/// A play's pacer: something that tells each vsync until it is stopped.
protocol PreviewPacer: Sendable {
    /// Ends the pacer and its thread.
    func stop()
}

/// Starts a pacer for one play.
protocol PreviewPacers: Sendable {
    /// Tells `onVsync` the time of every vsync, in microseconds on the clock of Dart's `Timeline.now`, on a thread of
    /// the pacer's own, for as long as it answers true and the pacer is not stopped.
    func start(_ onVsync: @escaping @Sendable (Int64) -> Bool) -> any PreviewPacer
}

/// The time now in microseconds on `CLOCK_MONOTONIC_RAW`, the clock of Dart's `Timeline.now` on iOS.
func monotonicMicros() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000) }

/// The name every pacer's thread has: what a profile shows, and what a test that counts them reads.
public let pacerThreadName = "dart-craft-preview-pacer"

/// A display link on a thread of its own with its own run loop, for each play. The main run loop is the one Dart's
/// UI runs on, so a link there would miss every vsync the UI is busy through, and a play would stutter with the app.
struct DisplayLinkPacers: PreviewPacers {
    func start(_ onVsync: @escaping @Sendable (Int64) -> Bool) -> any PreviewPacer {
        DisplayLinkPacer(onVsync)
    }
}

private final class DisplayLinkPacer: NSObject, PreviewPacer, @unchecked Sendable {
    private let onVsync: @Sendable (Int64) -> Bool
    /// Read and written on the pacer's thread alone, once it has started.
    private var link: CADisplayLink?
    private var stopped = false
    private var thread: Thread?

    /// What turns a link's timestamp, which counts on the media clock, into microseconds on Dart's clock: taken
    /// once, when the pacer starts. The two clocks part only while the phone sleeps, and a play does not outlive
    /// that.
    private let mediaToMonotonicMicros = Double(monotonicMicros()) - CACurrentMediaTime() * 1_000_000

    init(_ onVsync: @escaping @Sendable (Int64) -> Bool) {
        self.onVsync = onVsync
        super.init()
        let thread = Thread { [self] in
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            self.link = link
            link.add(to: .current, forMode: .default)
            while !stopped { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = pacerThreadName
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    @objc private func tick(_ link: CADisplayLink) {
        if stopped { return }
        if !onVsync(Int64(link.timestamp * 1_000_000 + mediaToMonotonicMicros)) { link.isPaused = true }
    }

    /// Run on the pacer's thread, which wakes its run loop: the link, which holds this object, lets it go.
    @objc private func end() {
        stopped = true
        link?.invalidate()
        link = nil
    }

    func stop() {
        guard let thread else { return }
        perform(#selector(end), on: thread, with: nil, waitUntilDone: false)
    }
}
