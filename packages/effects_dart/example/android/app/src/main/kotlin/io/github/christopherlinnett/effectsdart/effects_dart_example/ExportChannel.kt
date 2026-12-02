package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** The name of the channel the example's Dart asks the service through; `background_export.dart` holds the same. */
const val EXPORT_CHANNEL = "effects_dart_example/export_service"

/**
 * The example's own way from Dart to the export's service and its notification: Dart starts the service from the
 * user's tap, reports the export's progress, and ends the service when the export is over; the notification's Cancel
 * comes back as a `cancel` call to Dart. The library carries none of it.
 */
class ExportChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, EXPORT_CHANNEL)
    private val tellDart: () -> Unit = {
        // The stop names the export the service stood under as it told it: a cancel Dart kept in the
        // channel for want of a listener travels to the next export, which can tell by the token it is not its own.
        channel.invokeMethod("cancel", mapOf("token" to ExportService.serving.current()))
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    /** The Dart that started the service holds its export no more: the service ends, and a stop is told to it no longer. */
    fun endService() {
        if (ExportRelay.stopListening(tellDart)) ExportService.end(activity)
    }

    /** Ends the service with the Flutter engine it was started from, and answers Dart no more. */
    fun detach() {
        endService()
        channel.setMethodCallHandler(null)
    }

    private fun handle(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "start" -> start(call, result)
            "progress" -> {
                val done = call.argument<Number>("done")?.toLong()
                val total = call.argument<Number>("total")?.toLong()
                if (done == null || total == null) {
                    result.error("bad-arguments", "progress takes the numbers done and total", null)
                } else {
                    // A report of an export that is over moves no bar.
                    ExportService.report(call.argument<Number>("token")?.toLong(), done, total)
                    result.success(null)
                }
            }
            "finish" -> {
                // Only the finish of the export that stands ends the service and clears its Cancel; an earlier
                // export's own ending, told late, finds the next export standing and passes it by.
                if (ExportService.serving.ended(call.argument<Number>("token")?.toLong())) endService()
                result.success(null)
            }
            // Where the app keeps files that outlive an update of it: Android empties the code cache then, and Dart's own
            // folder for temporary files is in it.
            "filesDirectory" -> result.success(activity.filesDir.path)
            "endProcess" -> {
                // What the system does to a process that low memory takes: nothing of the app runs after it.
                Process.killProcess(Process.myPid())
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val token = call.argument<Number>("token")?.toLong()
        if (token == null) {
            result.error("bad-arguments", "start names the export the service is asked for", null)
            return
        }
        // From here the service reads every message through this token, the export's own name.
        ExportService.serving.started(token)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            // Without it the service still runs, and its notification, with the Cancel it carries, is not shown.
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
        }
        ExportRelay.listenWith(tellDart)
        ExportService.start(activity) { refused ->
            if (refused == null) {
                result.success(null)
            } else {
                // Android refuses a foreground service started from the background, and says so in its own words.
                ExportRelay.stopListening(tellDart)
                result.error("service-refused", refused.message, null)
            }
        }
    }
}
