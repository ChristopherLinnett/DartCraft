package io.github.christopherlinnett.apptrip

import android.app.Activity
import android.content.Intent
import android.os.Debug
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The plugin that answers the trip's asks on Android: `cover` puts an opaque activity of the plugin's own over the
 * app's main one, which the platform answers as it answers another app covering it, and `uncover` takes it away
 * again. `trim` (the level) tells the activity what the platform tells it when memory runs short. A trip is what
 * the platform does to an activity, so the plugin takes its own through [ActivityAware]: it is the activity the
 * app's Dart runs in that `cover` covers and `trim` tells. An engine that runs no activity — a headless one of
 * the same process — answers the asks that need one with a typed error instead.
 *
 * Beside the trip, what the examples' measuring programs read of the app and ask of its screen: `memory` answers what
 * the app holds, in kilobytes, as the system counts it (`totalPss`, `graphics`, `javaHeap` and `nativeHeap`), and
 * `keepScreenOn` keeps the screen on for as long as the activity shows, since a phone that locks stops the app.
 */
class AppTripPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel =
            MethodChannel(binding.binaryMessenger, CHANNEL).also {
                it.setMethodCallHandler(this)
            }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "cover" -> {
                val activity = activity
                if (activity == null) {
                    result.error(NO_ACTIVITY, "The engine runs in no activity to cover.", null)
                } else {
                    activity.startActivity(Intent(activity, CoverActivity::class.java))
                    result.success(true)
                }
            }
            "uncover" -> {
                CoverActivity.current?.finish()
                result.success(true)
            }
            "trim" -> {
                val activity = activity
                if (activity == null) {
                    result.error(NO_ACTIVITY, "The engine runs in no activity to tell.", null)
                } else {
                    activity.onTrimMemory(call.argument<Int>("level") ?: 0)
                    result.success(true)
                }
            }
            "memory" -> {
                val info = Debug.MemoryInfo()
                Debug.getMemoryInfo(info)
                result.success(
                    mapOf(
                        "totalPss" to info.totalPss,
                        "graphics" to (info.getMemoryStat("summary.graphics")?.toIntOrNull() ?: -1),
                        "javaHeap" to (info.getMemoryStat("summary.java-heap")?.toIntOrNull() ?: -1),
                        "nativeHeap" to (info.getMemoryStat("summary.native-heap")?.toIntOrNull() ?: -1),
                    ),
                )
            }
            "keepScreenOn" -> {
                val activity = activity
                if (activity == null) {
                    result.error(NO_ACTIVITY, "The engine runs in no activity to keep on the screen.", null)
                } else {
                    activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    private companion object {
        const val CHANNEL = "app_trip/trip"
        const val NO_ACTIVITY = "no-activity"
    }
}
