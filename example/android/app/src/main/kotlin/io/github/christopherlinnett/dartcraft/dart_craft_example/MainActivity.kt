package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var second: FlutterEngine? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // What a Craft app's own plugin does when it attaches; here the engine is the stand-in.
        StandInEngine.register()
        // What the example's measuring program asks the platform itself.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dart_craft_example/probe").setMethodCallHandler(SurfaceProbe(flutterEngine, this))
        // How the integration tests get a second Flutter engine in this process, as an app that shows two has,
        // and how they see what became of the stand-in engines each one started.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dart_craft_example/engines").setMethodCallHandler { call, result ->
            when (call.method) {
                "spawn" -> spawn(result)
                "destroy" -> {
                    second?.destroy()
                    second = null
                    result.success(null)
                }
                "standIns" -> result.success(mapOf("started" to StandInEngine.count, "ended" to StandInEngine.endedCount))
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Starts a second Flutter engine on `secondEngine` of the example's Dart, and answers [result] with what that
     * Dart found: the plugin attaches to the new Flutter engine as it does to the first, with a host of its own.
     */
    private fun spawn(result: MethodChannel.Result) {
        val engine = FlutterEngine(applicationContext)
        second = engine
        MethodChannel(engine.dartExecutor.binaryMessenger, "dart_craft_example/second").setMethodCallHandler { call, answered ->
            if (call.method == "found") {
                result.success(call.arguments)
            } else {
                result.error("second-engine", call.arguments?.toString(), null)
            }
            answered.success(null)
        }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "package:dart_craft_example/second_engine.dart",
                "secondEngine",
            ),
        )
    }
}
