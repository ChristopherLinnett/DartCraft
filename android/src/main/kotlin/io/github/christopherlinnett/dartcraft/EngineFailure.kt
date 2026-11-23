package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.CancelledException
import io.github.christopherlinnett.craftbridge.core.CommandFailedException
import io.github.christopherlinnett.craftbridge.core.CraftException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InternalErrorException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.NotFoundException
import io.github.christopherlinnett.craftbridge.core.UnsupportedException

/**
 * What crosses to Dart for [this] failure: a report in the three parts of a platform channel's error, which Dart's
 * `CraftException.fromReport` reads. The code is the kind's word, the message the parent's own sentence, and the
 * details the failure's own parts, each as the parent holds it.
 *
 * The `when` has no `else`, so a kind the parent adds is a compile error here until Dart has a type for it too.
 * A failure that is no refusal of the parent's is the internal kind, in its own words, so nothing a body throws
 * reaches Dart as anything else.
 */
internal fun Throwable.toFlutterError(): FlutterError =
    when (this) {
        is FlutterError -> this
        is CraftException -> report()
        else -> {
            val words = "the native side failed: $this"
            FlutterError("internal", words, mapOf("detail" to words))
        }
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
        is GpuException -> FlutterError("gpu", message, mapOf("detail" to detail))
        is InternalErrorException -> FlutterError("internal", message, mapOf("detail" to detail))
    }
