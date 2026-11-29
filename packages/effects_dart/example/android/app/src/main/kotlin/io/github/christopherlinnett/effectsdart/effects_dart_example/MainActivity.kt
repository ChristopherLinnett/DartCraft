package io.github.christopherlinnett.effectsdart.effects_dart_example

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
    }
}
