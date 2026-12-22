package io.github.christopherlinnett.dartcraft

import android.content.Context
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.craftbridge.core.TaskHandler
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.GpuChoice
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import java.util.concurrent.ConcurrentHashMap

/**
 * What the core needs of any Craft app's engine, and nothing more: the core names no Craft app. A Craft plugin
 * adapts its engine to this (the parent's own `Engine` is adapted by [asBridgeEngine]).
 *
 * Every call fails with a `CraftException` of the parent's core, or with nothing: the bridge hands any other
 * failure to Dart as an internal one.
 *
 * A member this interface gains after its first four has a body of its own, which refuses the call as the
 * `unsupported` kind. So a plugin written before the member existed still builds against a newer core, and Dart is
 * told, by a typed error, what that plugin's engine does not do. [gpuPreview] is an answer and no call, so its own is
 * none, and [listenForTasks] is no call of Dart's but the bridge's own as an engine starts, so its own listens to
 * nothing and refuses nothing.
 */
interface BridgeEngine {
    /**
     * Runs [method] with [params], the engine's JSON text, and answers its JSON reply as UTF-8 the bridge reads out of
     * it, which the bridge closes once it has (see [EngineReply]).
     */
    suspend fun request(
        method: String,
        params: String,
    ): EngineReply

    /** Hands the engine one line of an MCP transport; answers the line it replies with, or null for none. */
    suspend fun mcp(line: String): String?

    /** What the engine's start did about the files a killed export left behind. Blocks its caller. */
    fun recovery(): Recovery

    /**
     * Ends the engine: every later call of it fails. A failure says the engine did not end cleanly, and it has ended
     * all the same: the bridge has let go of it and never calls it again, so it gives up what it holds either way, as
     * the parent's engine does.
     */
    suspend fun shutDown()

    /**
     * Runs [method] with [params] as a call that reports how far it has got, as an export does, and answers the
     * engine's JSON text when it ends. [onProgress] is told on the engine's own thread, so it returns at once.
     *
     * Cancelling the coroutine this runs in stops the work in the engine. The call still waits for the engine to
     * wind the work down, and then ends as a cancelled coroutine does, with a `CancellationException` whose cause
     * is what the engine answered: the parent's `requestWithProgress` is this call. The job ends with whatever the
     * call ends with: an answer it had when the cancel came is thrown away by the call itself, or is the job's.
     */
    suspend fun job(
        method: String,
        params: String,
        onProgress: ProgressHandler,
    ): String = throw notOffered("jobs")

    /**
     * Renders one frame as [format]; [params] is the frame's request as the engine's JSON text. The bridge asks for
     * premultiplied BGRA, for straight RGBA or for a PNG, and refuses an answer that is anything else.
     */
    suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes = throw notOffered("frames")

    /**
     * This engine's own GPU preview, which gives each of its previews the GPU feed in a slot of its own, or null for
     * an engine that draws frames. It is a member of this interface so that a wrapper written with Kotlin's `by`
     * forwards it with every other call: a plugin's wrapper keeps the GPU feed without naming it.
     */
    val gpuPreview: EngineGpuPreview? get() = null

    /**
     * Hands [handler] each word of the engine's background tasks from now on, in place of the handler handed so far,
     * as the parent's `Engine.listenForTasks` does: each task that lands, with its record, and the word that tasks may
     * have landed untold. [handler] is told on the engine's own thread, between two calls, so it returns at once.
     *
     * The bridge calls this once, as the engine starts, and Dart never does, so it refuses nothing by default: an
     * engine whose plugin gave it no background tasks tells of none, and its start goes on.
     */
    suspend fun listenForTasks(handler: TaskHandler?) = Unit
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
