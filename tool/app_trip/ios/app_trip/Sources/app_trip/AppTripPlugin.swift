// The Flutter framework predates Swift's concurrency checking; the plugin's own code holds Swift 6 mode, and
// only the framework's own not-implemented sentinel sits outside it.
@preconcurrency import Flutter
import UIKit

/// The plugin that answers the trip's asks on iOS: the app cannot be sent away from inside it, so `leave` and
/// `return` post what the system posts as the app enters the background and is about to come back, to the app's
/// own notification center, and `memoryWarning` posts what the system posts on a memory warning, which Flutter's
/// own observers answer.
///
/// Beside the trip, what the examples' measuring programs read of the app and ask of its screen: `memory` answers the
/// app's physical footprint in kilobytes (`footprintKb`, -1 when the system does not answer it), what the system holds
/// against the app's memory limit, and `keepScreenOn` keeps the screen on while the app runs, since a phone that
/// locks suspends the app.
public final class AppTripPlugin: NSObject, FlutterPlugin {
    /// The plugin's one channel: the trip's asks, and nothing else is answered on it.
    private static let channelName = "app_trip/trip"

    /// Flutter's entry to the plugin, once for each Flutter engine that runs the app's Dart.
    public static func register(with registrar: any FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(AppTripPlugin(), channel: channel)
    }

    /// A method-channel call is answered on the main thread, which is where the system posts its own notifications
    /// from; each ask posts one of those, as a real trip posts it, and answers once it has. Only the posting stands
    /// under the main actor, so nothing travels across an isolation boundary to answer.
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "leave":
            MainActor.assumeIsolated {
                NotificationCenter.default.post(
                    name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
            }
            result(true)
        case "return":
            MainActor.assumeIsolated {
                NotificationCenter.default.post(
                    name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
            }
            result(true)
        case "memoryWarning":
            MainActor.assumeIsolated {
                NotificationCenter.default.post(
                    name: UIApplication.didReceiveMemoryWarningNotification, object: UIApplication.shared)
            }
            result(true)
        case "memory":
            let bytes = Self.footprintBytes()
            result(["footprintKb": bytes < 0 ? -1 : bytes / 1024])
        case "keepScreenOn":
            MainActor.assumeIsolated { UIApplication.shared.isIdleTimerDisabled = true }
            result(true)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// The app's physical footprint in bytes, or -1 when the system does not answer it.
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
