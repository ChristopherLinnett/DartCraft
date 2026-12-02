import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // The system's launch handler of the export's task, which must be there before the app has finished launching.
        ExportChannel.registerLaunchHandler()
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        // The app's own folders, which only the system can tell it: `AppFolders` in the editor asks.
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppFolders") {
            FlutterMethodChannel(name: "effects_dart_example/folders", binaryMessenger: registrar.messenger())
                .setMethodCallHandler { call, result in
                    guard call.method == "folders" else { return result(FlutterMethodNotImplemented) }
                    result([
                        "container": NSHomeDirectory(),
                        "kept": URL.applicationSupportDirectory.path,
                        "cache": URL.cachesDirectory.path,
                    ])
                }
        }
        // The export's own channel, to its system task where the system has one.
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ExportChannel") {
            let channel = ExportChannel(messenger: registrar.messenger())
            if let engine = engineBridge.pluginRegistry as? FlutterEngine {
                channel.follow(engine)
            }
        }
        // The gallery the editor adds its exported movies to, which the app must keep standing to answer.
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GalleryChannel") {
            gallery = GalleryChannel(messenger: registrar.messenger())
        }
    }

    /// The gallery's channel, which lives as long as the app does.
    private var gallery: GalleryChannel?
}
