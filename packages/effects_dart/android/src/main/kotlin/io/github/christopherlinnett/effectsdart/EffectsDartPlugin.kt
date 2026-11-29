package io.github.christopherlinnett.effectsdart

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.github.christopherlinnett.craftbridge.effects.EffectsEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.asPreviewingBridgeEngine

/**
 * The plugin Flutter attaches to every Flutter engine of the app. It tells the core how an EffectCraft engine starts,
 * and nothing else: the core holds every started engine and answers every call Dart makes of one, through its own
 * adapter of the parent's engine, so no method of the engine is named here and a command the engine gains needs no
 * change to this file.
 */
class EffectsDartPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // The parent's own start, which blocks its caller; the core calls a starter off every thread a screen runs on.
        EngineRegistry.register(NOUN) { context, folders, gpu -> EffectsEngine.start(context, folders, gpu).core.asPreviewingBridgeEngine() }
    }

    // The registry is the process's, and a plugin is attached once for every Flutter engine of it: a starter taken
    // away here would be taken from the others. It holds no state, so keeping it costs nothing.
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}

/** The noun EffectCraft's engine is registered under, which Dart's `EffectsEngine.start` names. */
private const val NOUN = "effects"
