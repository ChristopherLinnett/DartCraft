package io.github.christopherlinnett.effectsdart.effects_dart_example

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.github.christopherlinnett.dartcraft.FrameCopyClock

class MainActivity : FlutterActivity() {
    private var export: ExportChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // Before the plugins attach, which the call below does: the registry keeps the first starter of the process.
        if (probeTakesStarts(BuildConfig.MEASURING_BUILD, initialRoute)) GpuProbe.registerFirst()
        super.configureFlutterEngine(flutterEngine)
        GpuProbe.answer(flutterEngine.dartExecutor.binaryMessenger)
        // The app's own folders, which only the system can tell it: `AppFolders` in the editor asks.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "effects_dart_example/folders")
            .setMethodCallHandler { call, result ->
                if (call.method == "folders") {
                    result.success(
                        mapOf("container" to dataDir.path, "kept" to filesDir.path, "cache" to cacheDir.path),
                    )
                } else {
                    result.notImplemented()
                }
            }
        // What the example's measuring program asks the platform itself: how many copies the core's native frame host
        // has timed, and how long its last one took. A frame carries no time of its own across the bridge.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "effects_dart_example/copy_clock")
            .setMethodCallHandler { call, result ->
                if (call.method == "last") {
                    result.success(mapOf("copies" to FrameCopyClock.copies, "nanos" to FrameCopyClock.lastNanos))
                } else {
                    result.notImplemented()
                }
            }
        // The gallery the editor adds its exported movies to.
        GalleryChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        val channel = ExportChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        export = channel
        flutterEngine.addEngineLifecycleListener(
            object : FlutterEngine.EngineLifecycleListener {
                // A hot restart takes away the Dart that reported the export and took its Cancel, and leaves the engine and
                // its export running: the service has nobody left to end it.
                override fun onPreEngineRestart() = channel.endService()

                override fun onEngineWillDestroy() = Unit
            },
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The plugin ends its engines with the Flutter engine that started them, and their exports with them, so the
        // service has nothing left to keep alive.
        export?.detach()
        export = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
