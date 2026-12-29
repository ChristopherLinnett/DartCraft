import Flutter
import UIKit
import dart_craft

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
                    case "spawn":
                        let arguments = call.arguments as? [String: Any]
                        self?.spawn(arguments?["entrypoint"] as? String ?? Self.secondEntrypoint, result)
                    case "destroy":
                        // The plugin hears its detach when the Flutter engine is deallocated, so this reference is
                        // let go of, and the context destroyed first unless a test asks for the other way: an app
                        // reaches the detach both ways.
                        let arguments = call.arguments as? [String: Any]
                        let gate = arguments?["gate"] as? String
                        let step = arguments?["step"] as? Int
                        let answers = arguments?["answers"] as? Int
                        // The Flutter engine ends whatever the gate made of it: a test whose gate failed must not
                        // leave a second Flutter engine running that nothing can end again.
                        var refusal: String?
                        if let gate = gate, let step = step, let answers = answers,
                            !Self.given(answers, opening: gate, to: step)
                        {
                            refusal = "the stand-in engine did not give \(answers) answers in ten seconds"
                        }
                        if arguments?["destroyContext"] as? Bool ?? true { self?.second?.destroyContext() }
                        self?.second = nil
                        if let refusal = refusal {
                            result(FlutterError(code: "second-engine", message: refusal, details: nil))
                        } else {
                            result(nil)
                        }
                    case "destroyContextKept":
                        // An app that destroys the context and keeps the object: Flutter refuses to run it again.
                        self?.second?.destroyContext()
                        result(self?.runSecond() ?? false)
                    case "secondAlive":
                        result(self?.secondWeak != nil)
                    case "standIns":
                        result([
                            "started": StandInEngine.started.value, "ended": StandInEngine.ended.value,
                            "largeAnswers": StandInEngine.largeAnswers.value,
                        ])
                    case "nativeHeap":
                        // What the C library's allocator holds, in every zone of it, and how many blocks the native side
                        // has given back: a test asks before and after Dart isolates end, to see that nothing they
                        // were sent and did not take stays held, and that each block of it went back once.
                        var held = malloc_statistics_t()
                        malloc_zone_statistics(nil, &held)
                        result(Int64(held.size_in_use))
                    case "nativeFrees":
                        result(CLibraryMemory.frees)
                    default: result(FlutterMethodNotImplemented)
                    }
                }
        }
    }

    private static let secondEntrypoint = "secondEngine"

    /// Starts a second Flutter engine on `entrypoint` of the example's second engine, and answers `result` with what
    /// that Dart found: the plugin registers with the new Flutter engine as it does with the first, with a host of its
    /// own.
    private func spawn(_ entrypoint: String, _ result: @escaping FlutterResult) {
        let engine = FlutterEngine(name: "second", project: nil, allowHeadlessExecution: true)
        second = engine
        secondWeak = engine
        // A Flutter engine takes a channel's handler only once it runs. Its Dart is heard on this thread, so nothing it
        // sends arrives before the handler and the plugins are in place.
        runSecond(entrypoint)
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

    /// Opens `gate` to `step`, at which the second Flutter engine's own engine holds its answers, and waits until
    /// `answers` of them have been given: false when they have not in ten seconds. The Dart they are for runs on this
    /// thread, as every Flutter engine's does, so it takes none of them until this thread is let go.
    private static func given(_ answers: Int, opening gate: String, to step: Int) -> Bool {
        let expected = StandInEngine.largeAnswers.value + answers
        StandInEngine.latch(gate).open(to: step)
        let bound = Date(timeIntervalSinceNow: 10)
        while StandInEngine.largeAnswers.value < expected {
            if Date() > bound { return false }
            Thread.sleep(forTimeInterval: 0.001)
        }
        return true
    }

    /// Runs the second Flutter engine's Dart, and answers whether it started.
    @discardableResult
    private func runSecond(_ entrypoint: String = secondEntrypoint) -> Bool {
        let library = "package:dart_craft_example/second_engine.dart"
        return second?.run(withEntrypoint: entrypoint, libraryURI: library) ?? false
    }
}
