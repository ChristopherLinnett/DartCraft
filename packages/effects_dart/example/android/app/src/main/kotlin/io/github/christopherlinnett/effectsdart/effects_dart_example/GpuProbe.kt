package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.effects.EffectsEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.asPreviewingBridgeEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * The `gpu` part of the example's measuring program (`tool/measure_lifecycle.dart`): the parent's own `suspendGpu` and
 * `resumeGpu` asked of a running engine, the two calls the parent offers an app for leaving the foreground and coming
 * back, which nothing in Dart can ask. Example code, which ships in no package.
 *
 * The core holds a started parent engine only inside its adapter, and the registry keeps the first starter
 * registered under a noun for the whole process. So the launch that runs the `gpu` part ([ROUTE]) of a build made for
 * measuring registers the starter here under the plugin's noun before the plugins attach ([probeTakesStarts]): it
 * starts the engine as the plugin's starter does, keeps the parent's engine, and answers the core's adapter of it. The
 * plugin's starter keeps its noun private, and its registration holds nothing, so the start cannot be the plugin's own:
 * this one is the same two calls. Every other launch, and every launch of an ordinary example build whatever route it
 * names, leaves the noun to the plugin, whose registration the example's tests hold.
 */
/**
 * Whether a launch's engine starts go to the probe: only in a build made for measuring ([measuringBuild], the
 * build's own flag, which the measuring command sets: `flutter build apk -P measuringBuild=true`), and there only for
 * the launch that names the `gpu` part ([route]). A launch's route comes from outside the app, so an ordinary example
 * build keeps the plugin's own starter whatever its launch names.
 */
fun probeTakesStarts(
    measuringBuild: Boolean,
    route: String?,
): Boolean = measuringBuild && route == GpuProbe.ROUTE

object GpuProbe {
    /** The route a launch that runs the `gpu` part is started with (`am start ... --es route /gpu`). */
    const val ROUTE = "/gpu"

    /** The parent engine the last start of this launch made, or null before one. */
    @Volatile private var held: Engine? = null

    private val main = Handler(Looper.getMainLooper())

    /** The parent's calls suspend, and their answer is sent back on the main thread, where a channel answers. */
    private val calls = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Registers the probe's starter, which keeps each engine it starts. Called before the plugins attach. */
    fun registerFirst() {
        EngineRegistry.register(PLUGIN_NOUN) { context, folders, gpu ->
            EffectsEngine.start(context, folders, gpu).core.also { held = it }.asPreviewingBridgeEngine()
        }
    }

    /**
     * Answers the measuring program's channel: `suspend` and `resume` ask the held engine's `suspendGpu` and
     * `resumeGpu`, and answer what the parent answers — nothing, or the reason a resumed engine has no device — or
     * what it failed with, in its own words: the parent refuses with a `CraftException`, and the probe answers
     * anything else the same way rather than end the app. With no engine held, because the plugin's starter was
     * registered first in this process, each is refused by name.
     */
    fun answer(messenger: BinaryMessenger) {
        MethodChannel(messenger, "effects_dart_example/gpu_probe").setMethodCallHandler { call, result ->
            val ask: (suspend (Engine) -> String?)? =
                when (call.method) {
                    "suspend" -> { engine ->
                        engine.suspendGpu()
                        null
                    }
                    "resume" -> { engine -> engine.resumeGpu() }
                    else -> null
                }
            val engine = held
            when {
                ask == null -> result.notImplemented()
                engine == null ->
                    result.error(
                        "no-engine",
                        "no engine was started through the probe: build the program for measuring " +
                            "(-P measuringBuild=true) and launch it with the route $ROUTE in a new process",
                        null,
                    )
                else ->
                    calls.launch {
                        val answer =
                            try {
                                Result.success(ask(engine))
                            } catch (refusal: Exception) {
                                Result.failure(refusal)
                            }
                        main.post {
                            answer.fold(
                                onSuccess = { result.success(it) },
                                onFailure = { result.error("refused", "$it", null) },
                            )
                        }
                    }
            }
        }
    }

    /** The noun the plugin registers EffectCraft's engine under, which Dart's `EffectsEngine.start` names. */
    private const val PLUGIN_NOUN = "effects"
}
