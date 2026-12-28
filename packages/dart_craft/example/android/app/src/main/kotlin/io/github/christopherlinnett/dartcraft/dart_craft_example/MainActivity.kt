package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.os.Debug
import android.os.SystemClock
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.github.christopherlinnett.dartcraft.CLibraryMemory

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
                "spawn" -> spawn(call.argument<String>("entrypoint") ?: "secondEngine", result)
                "destroy" -> {
                    val gate = call.argument<String>("gate")
                    val answers = call.argument<Int>("answers")
                    val step = call.argument<Int>("step")
                    // The Flutter engine ends whatever the gate made of it: a test whose gate failed must not leave a
                    // second Flutter engine running that nothing can end again.
                    val refused = if (gate == null || answers == null || step == null) null else give(answers, gate, step)
                    second?.destroy()
                    second = null
                    if (refused == null) result.success(null) else result.error("second-engine", refused, null)
                }
                "standIns" ->
                    result.success(
                        mapOf("started" to StandInEngine.count, "ended" to StandInEngine.endedCount, "largeAnswers" to StandInEngine.largeAnswers),
                    )
                // What the C library's allocator holds, as the platform itself counts it, and how many blocks the native
                // side has given back: a test asks before and after Dart isolates end, to see that nothing they were
                // sent and did not take stays held, and that each block of it went back once.
                "nativeHeap" -> result.success(Debug.getNativeHeapAllocatedSize())
                "nativeFrees" -> result.success(CLibraryMemory.frees)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Opens [gate] to [step], at which the second Flutter engine's own engine holds its answers, and waits until
     * [answers] of them have been given: the words a test fails with when ten seconds have gone and they have not,
     * and null once they have. The Dart they are for runs on this thread, as every Flutter engine's does, so it takes
     * none of them until this thread is let go.
     */
    private fun give(
        answers: Int,
        gate: String,
        step: Int,
    ): String? {
        val expected = StandInEngine.largeAnswers + answers
        StandInEngine.latch(gate).open(step)
        val bound = SystemClock.elapsedRealtime() + ANSWERS_BOUND_MS
        while (StandInEngine.largeAnswers < expected) {
            if (SystemClock.elapsedRealtime() >= bound) {
                return "the stand-in engine did not give $answers answers in ten seconds"
            }
            SystemClock.sleep(1)
        }
        return null
    }

    /**
     * Starts a second Flutter engine on [entrypoint] of the example's second engine, and answers [result] with what
     * that Dart found: the plugin attaches to the new Flutter engine as it does to the first, with a host of its own.
     */
    private fun spawn(
        entrypoint: String,
        result: MethodChannel.Result,
    ) {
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
                entrypoint,
            ),
        )
    }

    private companion object {
        const val ANSWERS_BOUND_MS = 10_000L
    }
}
