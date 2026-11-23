package io.github.christopherlinnett.dartcraft

import android.content.Context
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.craftbridge.ffi.core.GpuChoice
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import java.util.concurrent.ConcurrentHashMap

/**
 * What the core needs of any Craft app's engine, and nothing more: the core names no Craft app. A Craft plugin
 * adapts its engine to this (the parent's own `Engine` is adapted by [asBridgeEngine]).
 *
 * Every call fails with a `CraftException` of the parent's core, or with nothing: the bridge hands any other
 * failure to Dart as an internal one.
 */
interface BridgeEngine {
    /** Runs [method] with [params], both the engine's JSON text, and answers its JSON text. */
    suspend fun request(
        method: String,
        params: String,
    ): String

    /** Hands the engine one line of an MCP transport; answers the line it replies with, or null for none. */
    suspend fun mcp(line: String): String?

    /** What the engine's start did about the files a killed export left behind. Blocks its caller. */
    fun recovery(): Recovery

    /** Ends the engine: every later call of it fails. */
    suspend fun shutDown()
}

/** How a Craft app's engine starts: the one thing a Craft plugin tells the core about its engine. */
fun interface EngineStarter {
    /**
     * Starts the engine in [folders] asking for a GPU as [gpu] says. Blocks its caller, as the parent's own start
     * does, and so is called off every thread an app's screen runs on.
     */
    fun start(
        context: Context,
        folders: Folders,
        gpu: GpuChoice,
    ): BridgeEngine
}

/**
 * The starters of the Craft apps' engines, keyed by the app's noun (`effects`), so each plugin registers its own
 * and two plugins never overwrite one another.
 *
 * The registry belongs to the process, not to a Flutter engine: a plugin attaches once for every Flutter engine of
 * the process, so a detach that took a starter away would take it from the others. Nothing ever removes one. The
 * map is concurrent, because plugins register on the platform thread and a call looks one up on a background one.
 */
object EngineRegistry {
    private val starters = ConcurrentHashMap<String, EngineStarter>()

    /**
     * Registers [starter] for [noun]. Registering a noun again changes nothing, so a plugin may register on every
     * attach; a starter holds no state, so the first is as good as any.
     */
    fun register(
        noun: String,
        starter: EngineStarter,
    ) {
        starters.putIfAbsent(noun, starter)
    }

    /** The starter registered for [noun], or a failure that names it. */
    internal fun starterFor(noun: String): EngineStarter =
        starters[noun] ?: throw FlutterError("unknown-noun", "no Craft plugin registered an engine under \"$noun\"", null)
}
