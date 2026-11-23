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
        // What a Craft app's own plugin does when it registers; here the engine is the stand-in.
        StandInEngine.register()
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        // What the example's measuring program asks the platform itself.
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ExampleProbe") {
            ExampleProbe.register(on: registrar.messenger())
        }
    }
}
