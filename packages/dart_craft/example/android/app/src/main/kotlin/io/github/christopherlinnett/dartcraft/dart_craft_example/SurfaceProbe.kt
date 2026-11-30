package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import io.github.christopherlinnett.dartcraft.PACER_THREAD_NAME

/**
 * What the example's measuring program asks the platform itself, with a surface producer of the probe's own and
 * none of `dart_craft`'s: what a hardware-canvas write does on a surface the platform has taken back. The package
 * never makes such a write, since its previews stop writing before a cleanup returns; this is how the failure it
 * guards against is seen at all.
 *
 * `cover` puts an opaque activity of the app's own over the main one, which the platform answers as it answers another
 * app covering it, and `uncover` takes it away again. `trim` (the level) tells the activity what the platform tells it
 * when memory runs short, and `memory` answers what the app holds, in kilobytes, as the system counts it: `totalPss`,
 * `graphics`, `javaHeap` and `nativeHeap`.
 *
 * `pacerThreads` answers how many preview pacer threads are alive. `keepScreenOn` keeps the screen on for as long
 * as the activity shows. `closedReader` makes the producer and writes it once. Each time the platform takes the
 * surface and hands it back, the probe writes the surface it held from before and a surface asked for afresh, and
 * keeps what each write did. `closedReaderResult` answers what it kept and lets the producer go.
 */
class SurfaceProbe(
    private val flutterEngine: FlutterEngine,
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val seen = ArrayList<String>()
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var held: Surface? = null

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "closedReader" -> {
                val made = flutterEngine.renderer.createSurfaceProducer(TextureRegistry.SurfaceLifecycle.resetInBackground)
                made.setSize(SIDE, SIDE)
                producer = made
                held = made.surface
                seen.clear()
                note("at first", "the surface held", held)
                made.setCallback(
                    object : TextureRegistry.SurfaceProducer.Callback {
                        override fun onSurfaceCleanup() {
                            note("inside the cleanup callback", "the surface held", held)
                            main.post {
                                note("after the cleanup callback", "the surface held", held)
                                note("after the cleanup callback", "a surface asked for afresh", made.surface)
                            }
                        }

                        override fun onSurfaceAvailable() {
                            note("when the surface is available again", "the surface held", held)
                            held = made.surface
                            note("when the surface is available again", "a surface asked for afresh", held)
                        }
                    },
                )
                result.success(seen.toList())
            }
            "closedReaderResult" -> {
                producer?.setCallback(null)
                producer?.release()
                producer = null
                held = null
                result.success(seen.toList())
            }
            "cover" -> {
                activity.startActivity(Intent(activity, CoverActivity::class.java))
                result.success(true)
            }
            "uncover" -> {
                CoverActivity.current?.finish()
                result.success(true)
            }
            "trim" -> {
                activity.onTrimMemory(call.argument<Int>("level") ?: 0)
                result.success(true)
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
            "pacerThreads" -> result.success(Thread.getAllStackTraces().keys.count { it.isAlive && it.name == PACER_THREAD_NAME })
            // The screen stays on while a measurement runs: a phone that locks suspends the app.
            "keepScreenOn" -> {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    /** Writes [surface] through a hardware canvas, and keeps what that did and how long it took. */
    private fun note(
        moment: String,
        which: String,
        surface: Surface?,
    ) {
        val began = System.nanoTime()
        val outcome =
            try {
                val canvas = surface!!.lockHardwareCanvas()
                canvas.drawColor(Color.RED)
                surface.unlockCanvasAndPost(canvas)
                "wrote"
            } catch (
                @Suppress("TooGenericExceptionCaught") failure: Throwable,
            ) {
                "threw $failure"
            }
        seen.add("$moment, $which (valid: ${surface?.isValid}): $outcome in ${(System.nanoTime() - began) / NANOS_IN_A_MICRO} microseconds")
    }

    private companion object {
        const val SIDE = 64
        const val NANOS_IN_A_MICRO = 1000L
    }
}
