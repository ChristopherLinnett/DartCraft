import Flutter
import UIKit
import dart_craft

/// What the example's measuring program asks the platform itself: how much memory the app holds, as the system
/// counts it against the app's limit, how many preview pacer threads are alive, that the screen stays on while a
/// measurement runs, and the script of commands it was launched with, in the environment variable `CORE56_SCRIPT`.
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
