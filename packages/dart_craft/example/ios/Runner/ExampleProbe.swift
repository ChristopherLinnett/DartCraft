import Flutter
import UIKit
import dart_craft

/// What the example's measuring program asks the platform itself: how much memory the app holds, as the system
/// counts it against the app's limit, how many preview pacer threads are alive, that the screen stays on while a
/// measurement runs, and the script of commands it was launched with, in the environment variable `CORE56_SCRIPT`.
///
/// `leave` and `return` post what the system posts as the app enters the background and is about to come back, to
/// the app's own notification center: a simulator cannot send an app away from inside it. `memoryWarning` posts what
/// the system posts on a memory warning, which Flutter's own observers answer. `linkStart` makes a display link on a
/// thread of its own, as a play's pacer does, `linkTicks` answers how many vsyncs it has been told and `linkTimes`
/// when each came, in microseconds on the clock of Dart's `Timeline.now`, and `linkStop` ends it and its thread.
enum ExampleProbe {
    /// Answers the measuring program on `messenger`.
    static func register(on messenger: any FlutterBinaryMessenger) {
        FlutterMethodChannel(name: "dart_craft_example/probe", binaryMessenger: messenger).setMethodCallHandler {
            call, result in
            switch call.method {
            case "footprint": result(footprintBytes())
            case "pacerThreads": result(pacerThreads())
            // What the program was launched to do, which only the platform's side can read.
            case "script": result(ProcessInfo.processInfo.environment["CORE56_SCRIPT"])
            case "leave":
                NotificationCenter.default.post(
                    name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
                result(true)
            case "return":
                NotificationCenter.default.post(
                    name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
                result(true)
            case "memoryWarning":
                NotificationCenter.default.post(
                    name: UIApplication.didReceiveMemoryWarningNotification, object: UIApplication.shared)
                result(true)
            case "linkStart":
                linkCounter.start()
                result(true)
            case "linkTicks": result(linkCounter.ticks)
            case "linkTimes": result(linkCounter.times)
            case "linkStop":
                linkCounter.stop()
                result(true)
            case "keepScreenOn":
                UIApplication.shared.isIdleTimerDisabled = true
                result(true)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    /// The app's physical footprint in bytes: what the system holds against the app's memory limit.
    private static func footprintBytes() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int64(info.phys_footprint) : -1
    }
}

/// How many threads of this process are a display link pacer's, by the name the pacer gives its thread.
func pacerThreads() -> Int {
    var threads: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return -1 }
    defer {
        vm_deallocate(
            mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
            vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    }
    var found = 0
    for index in 0..<Int(count) {
        defer { mach_port_deallocate(mach_task_self_, threads[index]) }
        guard let thread = pthread_from_mach_thread_np(threads[index]) else { continue }
        var name = [CChar](repeating: 0, count: 64)
        pthread_getname_np(thread, &name, name.count)
        if String(cString: name) == pacerThreadName { found += 1 }
    }
    return found
}

/// The one display link `linkStart` makes, once in the app's life, on a thread of its own with its own run loop.
///
/// A play's pacer is such a link, and it is stopped when the app leaves the screen, so whether a link like it is told
/// of vsyncs while the app is away can only be read from a link that nothing stops then: this one, which runs until
/// `linkStop` ends it and its thread.
private let linkCounter = LinkCounter()

private final class LinkCounter: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var told: [Int64] = []
    private var started = false
    private var thread: Thread?
    /// Read and written on the link's own thread alone.
    private var link: CADisplayLink?
    private var stopped = false

    var ticks: Int { lock.withLock { told.count } }
    var times: [Int64] { lock.withLock { told } }

    func start() {
        let made = lock.withLock { () -> Thread? in
            if started { return nil }
            started = true
            let made = Thread { [self] in
                let link = CADisplayLink(target: self, selector: #selector(tick))
                self.link = link
                link.add(to: .current, forMode: .default)
                while !stopped { RunLoop.current.run(mode: .default, before: .distantFuture) }
            }
            made.name = "dart-craft-example-link"
            thread = made
            return made
        }
        made?.start()
    }

    /// Ends the link on its own thread, which wakes that thread's run loop, and the thread with it.
    func stop() {
        let running = lock.withLock { () -> Thread? in
            defer { thread = nil }
            return thread
        }
        if let running { perform(#selector(end), on: running, with: nil, waitUntilDone: false) }
    }

    @objc private func end() {
        stopped = true
        link?.invalidate()
        link = nil
    }

    /// On `CLOCK_MONOTONIC_RAW`, the clock of `Timeline.now` on iOS, so a vsync's time reads against Dart's moments.
    @objc private func tick() {
        let now = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
        lock.withLock { told.append(now) }
    }
}
