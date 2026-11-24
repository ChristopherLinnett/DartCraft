package io.github.christopherlinnett.dartcraft

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.view.Surface
import io.flutter.view.TextureRegistry
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import java.nio.ByteBuffer

/**
 * One preview's texture as its feed uses it: Flutter's surface producer on a device, and a stand-in in a test.
 *
 * [setCallback] and [release] are called on the main thread, where Flutter insists on them. [setSize], [post],
 * [window] and [forcedWindow] are called under the feed's lock, and [load] outside it.
 */
interface PreviewSurface {
    /** What Dart hands to Flutter's own `Texture`; the same for the surface's whole life. */
    val textureId: Long

    /** Tells [callback] when the platform takes the surface and when it hands it back, or nobody. */
    fun setCallback(callback: Callback?)

    /** Makes the texture [size] pixels from the next write on. */
    fun setSize(size: PixelSize)

    /**
     * Takes [frame], premultiplied BGRA rows, as the picture the next [post] writes, and answers whether it had to
     * make buffers for a frame size it did not hold. This is the work a write needs that does not need the
     * surface, so it is done where a cleanup never waits for it.
     */
    fun load(frame: FrameBytes): Boolean

    /**
     * Writes the loaded picture into the surface, which is [size] pixels: cleared to transparent, then the
     * picture at its own size in the middle. Throws what the platform throws when the surface is gone.
     */
    fun post(size: PixelSize)

    /**
     * The window a GPU preview attaches this texture to, asked for afresh at every draw, because the producer
     * replaces its surface on a new size and when the platform takes it. The same object while the surface is the
     * same, which is how whoever attached a window tells it is still the one being let go of.
     */
    fun window(): PreviewWindow

    /**
     * A window the producer is forced to make afresh: after a write to [window]'s surface failed, only a window
     * nothing has attached yet tells a replaced surface from a dead one.
     */
    fun forcedWindow(): PreviewWindow

    /** Lets the texture go. */
    fun release()

    /** What the platform does to a surface while its app leaves and returns to the screen. Told on the main thread. */
    interface Callback {
        /** The platform handed the surface back: what was in it is gone. */
        fun onSurfaceAvailable()

        /** The platform is taking the surface: nothing may be written into it from here on. */
        fun onSurfaceCleanup()
    }
}

/** Makes a preview's texture. */
fun interface PreviewSurfaces {
    /** A texture for one preview. Called on the main thread. */
    fun make(): PreviewSurface
}

/**
 * One preview surface's window as the engine's GPU preview attaches it: the device's own surface on a device,
 * and a stand-in's own value in a test. A new size and a platform cleanup both replace the surface, and with it the
 * window.
 */
interface PreviewWindow

/** The device's own surface inside a [PreviewSurface]'s window. */
internal class PlatformWindow(
    val surface: Surface,
) : PreviewWindow

/** Flutter's own surface producers: one for each preview, reset by the platform while the app is off the screen. */
internal class ProducerSurfaces(
    private val textures: TextureRegistry,
) : PreviewSurfaces {
    override fun make(): PreviewSurface =
        ProducerSurface(textures.createSurfaceProducer(TextureRegistry.SurfaceLifecycle.resetInBackground))
}

/**
 * A surface producer filled through a hardware canvas, which keeps the frame's alpha as it is: the producer's
 * surface takes no other writer once a canvas has written it, so one way writes it for its whole life.
 */
private class ProducerSurface(
    private val producer: TextureRegistry.SurfaceProducer,
) : PreviewSurface {
    /** The frame's rows in the order a bitmap holds them, and the bitmap: made once for each frame size. */
    private var rgba: ByteArray? = null
    private var picture: Bitmap? = null

    /** The window of the producer's surface as last asked. Guarded by the feed's lock. */
    private var attachable: PlatformWindow? = null

    /**
     * Writes the picture's pixels as they are: alpha included, where the default would blend them over the clear, and
     * unfiltered, since the picture is drawn at its own size and a filter would only bleed each edge into the next.
     */
    private val asItIs =
        Paint().apply {
            xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC)
            isFilterBitmap = false
        }

    override val textureId: Long get() = producer.id()

    override fun setCallback(callback: PreviewSurface.Callback?) {
        producer.setCallback(
            callback?.let {
                object : TextureRegistry.SurfaceProducer.Callback {
                    override fun onSurfaceAvailable() = it.onSurfaceAvailable()

                    override fun onSurfaceCleanup() = it.onSurfaceCleanup()
                }
            },
        )
    }

    override fun setSize(size: PixelSize) = producer.setSize(size.width, size.height)

    override fun load(frame: FrameBytes): Boolean {
        val width = frame.width.toInt()
        val height = frame.height.toInt()
        val bgra = frame.data
        var rows = rgba
        var bitmap = picture
        val made = rows == null || bitmap == null || bitmap.width != width || bitmap.height != height
        if (rows == null || bitmap == null || made) {
            rows = ByteArray(bgra.size)
            bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            rgba = rows
            picture = bitmap
        }
        // A bitmap holds red first, and takes premultiplied bytes as they are only through a buffer: setPixels
        // would multiply them by their alpha again.
        var at = 0
        while (at < bgra.size) {
            rows[at] = bgra[at + RED]
            rows[at + 1] = bgra[at + 1]
            rows[at + RED] = bgra[at]
            rows[at + ALPHA] = bgra[at + ALPHA]
            at += BYTES_PER_PIXEL
        }
        bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rows))
        return made
    }

    override fun post(size: PixelSize) {
        val bitmap = picture ?: return
        // Asked for afresh every time: the producer makes a new surface after a cleanup and after a new size.
        val surface = producer.surface
        val canvas = surface.lockHardwareCanvas()
        try {
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            canvas.drawBitmap(
                bitmap,
                centred(size.width, bitmap.width).toFloat(),
                centred(size.height, bitmap.height).toFloat(),
                asItIs,
            )
        } finally {
            surface.unlockCanvasAndPost(canvas)
        }
    }

    override fun window(): PreviewWindow {
        val current = producer.surface
        return attachable?.takeIf { it.surface === current } ?: PlatformWindow(current).also { attachable = it }
    }

    override fun forcedWindow(): PreviewWindow = PlatformWindow(producer.getForcedNewSurface()).also { attachable = it }

    override fun release() = producer.release()

    private companion object {
        const val BYTES_PER_PIXEL = 4
        const val RED = 2
        const val ALPHA = 3
    }
}
