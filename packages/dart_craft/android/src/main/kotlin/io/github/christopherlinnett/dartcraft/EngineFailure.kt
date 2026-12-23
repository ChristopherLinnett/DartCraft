package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.BusyException
import io.github.christopherlinnett.craftbridge.core.CancelledException
import io.github.christopherlinnett.craftbridge.core.CommandFailedException
import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException
import io.github.christopherlinnett.craftbridge.ffi.core.GpuRefusal
import kotlinx.coroutines.CancellationException

/**
 * What crosses to Dart for [this] failure: a report in the three parts of a platform channel's error, which Dart's
 * `CraftException.fromReport` reads. The code is the kind's word, the message the parent's own sentence, and the
 * details the failure's own parts, each as the parent holds it.
 *
 * The `when` has no `else`, so a kind the parent adds is a compile error here until Dart has a type for it too.
 * A failure that is no refusal of the parent's is the internal kind, in its own words, so nothing a body throws
 * reaches Dart as anything else.
 *
 * A cancelled coroutine is what the engine answered, which the parent hands over as the cancellation's cause: the
 * `cancelled` kind in the engine's words when the engine answered the cancel, and the kind of the engine's own
 * failure when it had failed. It is the `cancelled` kind in the bridge's own words when the cancellation carried no
 * words of the engine's — a cancel that came before the engine could say anything, or one that met an answer with
 * nothing to carry.
 *
 * Every failure passes here on its way to Dart, a preview's status among them, so this is where its texts are held
 * to [MAX_FAILURE_TEXT_BYTES].
 */
internal fun Throwable.toFlutterError(): FlutterError =
    when (this) {
        is FlutterError -> this
        is CraftException -> report()
        is CancellationException -> (cause as? CraftException)?.report() ?: cancelledByTheBridge()
        // A surface that could not be written tells what it could not be written with: a GPU feed that lost its
        // device reaches Dart as the engine's own kind and words, which is what a lost status is for.
        is SurfaceLost -> (cause as? CraftException)?.report() ?: nativeWords()
        else -> nativeWords()
    }.heldToFailureLimit()

/** The bridge's own words for a failure that is no refusal of the engine's and no refusal of its own. */
private fun Throwable.nativeWords(): FlutterError {
    val words = "the native side failed: $this"
    return FlutterError("internal", words, mapOf("detail" to words))
}

/** The report of a call that was cancelled with no engine to answer for it. */
internal fun cancelledByTheBridge() = FlutterError("cancelled", "the call was cancelled", emptyMap<String, Any>())

/**
 * The report of a call for [what] on an engine whose plugin gave it none: the `unsupported` kind, in the bridge's
 * own words, which are both its sentence and its detail.
 */
internal fun notOffered(what: String): FlutterError {
    val words = "this engine's plugin offers no $what"
    return FlutterError("unsupported", words, mapOf("detail" to words))
}

private fun CraftException.report(): FlutterError =
    when (this) {
        is InvalidParamsException -> FlutterError("invalidParams", message, mapOf("detail" to detail))
        is CommandFailedException ->
            FlutterError(
                "commandFailed",
                message,
                // A step is absent, not null, when the failed call was no `run`.
                buildMap {
                    put("detail", detail)
                    put("command", command)
                    step?.let { put("step", it.toLong()) }
                },
            )
        is NotFoundException -> FlutterError("notFound", message, mapOf("detail" to detail))
        is UnsupportedException -> FlutterError("unsupported", message, mapOf("detail" to detail))
        is CancelledException -> FlutterError("cancelled", message, emptyMap<String, Any>())
        is IoException -> FlutterError("io", message, mapOf("detail" to detail))
        is GpuException ->
            FlutterError(
                "gpu",
                message,
                // A reason is absent, not null, in an exception made with none, which no engine's call throws.
                buildMap {
                    put("detail", detail)
                    reason?.let { put("reason", it.word) }
                },
            )
        is InternalErrorException -> FlutterError("internal", message, mapOf("detail" to detail))
        is BusyException -> FlutterError("busy", message, mapOf("detail" to detail))
    }

/**
 * The name [this] reason crosses to Dart by, which Dart's `GpuRefusal` holds a constant of: the parent's own name for
 * it, as Swift spells it. The `when` has no `else`, so a reason the parent adds is a compile error here until Dart's
 * docs say what an app does about it.
 */
private val GpuRefusal.word: String
    get() =
        when (this) {
            GpuRefusal.SURFACE_CHANGED -> "surfaceChanged"
            GpuRefusal.SURFACE_LOST -> "surfaceLost"
            GpuRefusal.NO_SURFACE -> "noSurface"
            GpuRefusal.NO_DEVICE -> "noDevice"
            GpuRefusal.SURFACE_REFUSED -> "surfaceRefused"
            GpuRefusal.DEVICE_ERROR -> "deviceError"
        }
