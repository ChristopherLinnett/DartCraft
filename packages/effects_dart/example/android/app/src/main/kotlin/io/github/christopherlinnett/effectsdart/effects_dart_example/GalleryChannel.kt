package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The gallery the example adds its exported movies to, over `effects_dart_example/gallery`: a movie is published
 * into the system's own gallery — MediaStore here — and nothing else is asked of it. On API 29, the example's
 * lowest Android, publishing a movie of the app's own into the gallery asks no permission: since 29 an app needs
 * nothing allowed to put its own movie where the gallery shows it, and the example asks for nothing below that.
 *
 * A movie is entered as the system asks of an app's own file: pending first, then written to, then published — a
 * movie that was never published stays the app's alone and is no gallery's, so a copy that broke halfway is shown
 * to nobody.
 */
class GalleryChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "effects_dart_example/gallery")
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "add" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name == null) {
                        result.error("no movie named", "The gallery was asked to add a movie with no name and place.", null)
                    } else {
                        // The gallery copy reads and writes the file whole, which is no work for the main thread.
                        work.execute {
                            try {
                                add(File(path), name, context.contentResolver)
                                main.post { result.success(null) }
                            } catch (refusal: Exception) {
                                main.post { result.error("refused", refusal.message, null) }
                            }
                        }
                        return@setMethodCallHandler
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    companion object {
        /** The place in the gallery the example's movies are published to, named in the gallery's own words. */
        const val collectionFolder = "Movies/Effects Dart"

        /** The gallery's entry for a movie called [name]: pending, waiting to be written to and published. */
        fun pendingValues(name: String): ContentValues =
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.RELATIVE_PATH, collectionFolder)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeOf(name))
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

        /** The kind of gallery a movie called [name] belongs to: pictures of a moving kind, still, or sound. */
        fun collectionOf(name: String): Uri {
            val mime = mimeOf(name)
            return when {
                mime.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                mime.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                else -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            }
        }

        /** The kind of file a movie called [name] is, by the name its export gave it. */
        fun mimeOf(name: String): String =
            when (name.substringAfterLast('.', "").lowercase()) {
                "mp4" -> "video/mp4"
                "mov" -> "video/quicktime"
                "webm" -> "video/webm"
                "gif" -> "image/gif"
                "png" -> "image/png"
                "jpg", "jpeg" -> "image/jpeg"
                "wav" -> "audio/wav"
                "aif", "aiff" -> "audio/aiff"
                "mp3", "m4a" -> "audio/mp4"
                else -> "application/octet-stream"
            }

        /** Publishes [movie] under [name]: a pending entry, filled, then no longer pending. */
        fun add(movie: File, name: String, resolver: ContentResolver) {
            if (!movie.exists()) {
                throw java.io.FileNotFoundException("there is no ${movie.path} to put in the gallery")
            }
            val entry = resolver.insert(collectionOf(name), pendingValues(name))
                ?: throw IllegalStateException("the gallery took no entry for $name")
            try {
                resolver.openOutputStream(entry)?.use { gallery -> movie.inputStream().use { it.copyTo(gallery) } }
                    ?: throw IllegalStateException("the gallery would not let $name be written into it")
                resolver.update(entry, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            } catch (failure: Exception) {
                // What was never published is no gallery's and is no one's to find: take the entry back.
                resolver.delete(entry, null, null)
                throw failure
            }
        }

    }
}
