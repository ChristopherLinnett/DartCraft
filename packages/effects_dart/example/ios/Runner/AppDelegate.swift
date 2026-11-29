import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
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
    }
}
