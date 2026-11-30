package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.app.Activity

/**
 * An opaque activity with nothing on it. Started over the main activity it makes the platform stop that one, which
 * takes the surface of every preview in it, and finishing it brings the main activity back and hands the surfaces
 * back: the same trip an app makes when another app covers it, with no other app to ask.
 */
class CoverActivity : Activity() {
    override fun onCreate(saved: android.os.Bundle?) {
        super.onCreate(saved)
        current = this
    }

    override fun onDestroy() {
        if (current === this) current = null
        super.onDestroy()
    }

    companion object {
        /** The cover that is showing, or null; read and written on the main thread. */
        var current: CoverActivity? = null
    }
}
