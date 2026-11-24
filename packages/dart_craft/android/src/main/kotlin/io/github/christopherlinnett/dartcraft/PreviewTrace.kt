package io.github.christopherlinnett.dartcraft

import android.util.Log

/**
 * Where a preview notes the rare things that happen to it, never a frame: a cleanup and how long it waited, a write
 * a cleanup or the end met, the first write after the surface came back, a write that lost its surface, buffers made
 * for a new size. A test reads them, and on a device they are the log an app's developer reads a lifecycle fault
 * from.
 */
fun interface PreviewTrace {
    /** Notes [what] of the preview, or the texture, numbered [of]. */
    fun note(
        of: Long,
        what: String,
    )
}

/** The device's own log, under the package's name. */
internal object LogTrace : PreviewTrace {
    private const val TAG = "dart_craft"

    override fun note(
        of: Long,
        what: String,
    ) {
        Log.i(TAG, "preview $of: $what")
    }
}
