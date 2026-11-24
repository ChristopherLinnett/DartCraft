import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var second: FlutterEngine?
    /// Answers whether the second Flutter engine is still allocated, which it is not once everything that held it has
    /// let go: a plugin that kept it alive would show here.
    private weak var secondWeak: FlutterEngine?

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
        // How the integration tests get a second Flutter engine in this process, as an app that shows two has, and
        // how they see what became of the stand-in engines each one started.
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ExampleEngines") {
            FlutterMethodChannel(name: "dart_craft_example/engines", binaryMessenger: registrar.messenger())
                .setMethodCallHandler { [weak self] call, result in
                    switch call.method {
                    case "spawn": self?.spawn(result)
                    case "destroy":
                        // The plugin hears its detach when the Flutter engine is deallocated, so this reference is
                        // let go of, and the context destroyed first unless a test asks for the other way: an app
                        // reaches the detach both ways.
                        let arguments = call.arguments as? [String: Any]
                        if arguments?["destroyContext"] as? Bool ?? true { self?.second?.destroyContext() }
                        self?.second = nil
                        result(nil)
                    case "destroyContextKept":
                        // An app that destroys the context and keeps the object: Flutter refuses to run it again.
                        self?.second?.destroyContext()
                        result(self?.runSecond() ?? false)
                    case "secondAlive":
                        result(self?.secondWeak != nil)
                    case "standIns":
                        result(["started": StandInEngine.started.value, "ended": StandInEngine.ended.value])
                    default: result(FlutterMethodNotImplemented)
                    }
                }
        }
    }

    /// Starts a second Flutter engine on `secondEngine` of the example's Dart, and answers `result` with what that
    /// Dart found: the plugin registers with the new Flutter engine as it does with the first, with a host of its own.
    private func spawn(_ result: @escaping FlutterResult) {
        let engine = FlutterEngine(name: "second", project: nil, allowHeadlessExecution: true)
        second = engine
        secondWeak = engine
        // A Flutter engine takes a channel's handler only once it runs. Its Dart is heard on this thread, so nothing it
        // sends arrives before the handler and the plugins are in place.
        runSecond()
        FlutterMethodChannel(name: "dart_craft_example/second", binaryMessenger: engine.binaryMessenger)
            .setMethodCallHandler { call, answered in
                if call.method == "found" {
                    result(call.arguments)
                } else {
                    result(FlutterError(code: "second-engine", message: call.arguments as? String, details: nil))
                }
                answered(nil)
            }
        GeneratedPluginRegistrant.register(with: engine)
    }

    /// Runs the second Flutter engine's Dart, and answers whether it started.
    @discardableResult
    private func runSecond() -> Bool {
        let library = "package:dart_craft_example/second_engine.dart"
        return second?.run(withEntrypoint: "secondEngine", libraryURI: library) ?? false
    }
}
