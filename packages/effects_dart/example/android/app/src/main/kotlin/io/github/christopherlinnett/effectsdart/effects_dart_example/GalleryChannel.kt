package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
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
 * to nobody. Publishing means the one update that takes the pending off, and it must change the one entry the
 * gallery just took: an answer that changed no row, or more than one, says the gallery does not hold the movie the
 * name was given for, and the adding is refused and its entry taken back rather than held out as kept.
 *
 * An add answers the movie's first frame as PNG bytes, read off the file it was handed: the frame of the movie as
 * it was saved, so a project edited while the movie rendered cannot be shown as if it were the movie. `standing`
 * answers, in the one word the iOS channel answers its namesake, that this gallery asks no permission at all:
 * nothing stands between the example and a movie of its own, on any Android it runs.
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
                                val frame = addedAnswer(
                                    publish = { add(File(path), name, context.contentResolver) },
                                    readFrame = { firstFramePng(File(path)) },
                                )
                                main.post { result.success(frame) }
                            } catch (refusal: Exception) {
                                main.post { result.error("refused", refusal.message, null) }
                            }
                        }
                        return@setMethodCallHandler
                    }
                }
                "standing" -> result.success("standing")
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

        /** What the gallery answering its publishing with [rows] rows changed says of it. The publishing is the
         * one update that takes the pending off, and it must change the one entry the gallery just took: no row
         * means that entry is no longer there to publish, and more than one means the gallery changed what was
         * not asked for. Either way the movie was not held, in words that say so. */
        fun publishingFault(rows: Int, name: String): String? = when (rows) {
            1 -> null
            0 -> "the gallery left the entry it took for $name pending, and published nothing"
            else -> "the gallery changed $rows entries when publishing $name, and only its own one was asked"
        }

        /** The one fault a refused adding ends with: the failure that refused it, with a failure to take the
         * entry back told beside it and never in its place — the first failure is what the movie was refused
         * by, and hiding it behind the take-back would tell the wrong story. */
        fun endingFault(failure: Exception, takeBack: Exception?): Exception {
            if (takeBack != null) {
                failure.addSuppressed(takeBack)
            }
            return failure
        }

        /** The answer to one asking: what [publish] settled for the movie, and beside it the frame to show —
         * or nothing when [readFrame] failed in any way at all, an [OutOfMemoryError] of a huge first frame
         * included. A frame is worth having and no part of whether the movie was held: the movie the gallery
         * took stands through a picture that would not be read, and the asking says so with no frame rather
         * than unsettle an ending that was earned. A [publish] that fails is no frame's business: it comes
         * out as it came, and [readFrame] is never reached. */
        fun addedAnswer(publish: () -> Unit, readFrame: () -> ByteArray?): ByteArray? {
            publish()
            return try {
                readFrame()
            } catch (failure: Throwable) {
                null
            }
        }

        /** The longest side, in pixels, of a frame read off a movie: the same bound the iOS channel puts on
         * the picture it reads, so neither platform decodes a full-frame bitmap to show a thumbnail. */
        private const val frameMaxSide = 640

        /** Publishes [movie] under [name]: a pending entry, filled, then no longer pending. */
        fun add(movie: File, name: String, resolver: ContentResolver) {
            if (!movie.exists()) {
                throw java.io.FileNotFoundException("there is no ${movie.path} to put in the gallery")
            }
            val entry = resolver.insert(collectionOf(name), pendingValues(name))
                ?: throw IllegalStateException("the gallery took no entry for $name")
            var takeBack: Exception? = null
            try {
                resolver.openOutputStream(entry)?.use { gallery -> movie.inputStream().use { it.copyTo(gallery) } }
                    ?: throw IllegalStateException("the gallery would not let $name be written into it")
                val rows = resolver.update(entry, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                publishingFault(rows, name)?.let { fault -> throw IllegalStateException(fault) }
            } catch (failure: Exception) {
                // What was never published is no gallery's and is no one's to find: take the entry back.
                try {
                    resolver.delete(entry, null, null)
                } catch (back: Exception) {
                    takeBack = back
                }
                throw endingFault(failure, takeBack)
            }
        }

        /** The first frame of [movie] as PNG bytes, or nothing when it will not give one. The frame is read
         * already scaled, at most [frameMaxSide] to a side with the movie's own shape kept: a thumbnail of a
         * big movie is decoded as a thumbnail, not as a full frame. */
        private fun firstFramePng(movie: File): ByteArray? {
            val retriever = MediaMetadataRetriever()
            return try {
                retriever.setDataSource(movie.path)
                val frame = retriever.getScaledFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    frameMaxSide,
                    frameMaxSide,
                ) ?: return null
                try {
                    val png = ByteArrayOutputStream()
                    frame.compress(Bitmap.CompressFormat.PNG, 0, png)
                    png.toByteArray()
                } finally {
                    // The picture is copied into the PNG bytes on every road out, and no bitmap is left
                    // held by the frame's reader when the compress itself failed.
                    frame.recycle()
                }
            } finally {
                try {
                    retriever.release()
                } catch (failure: Exception) {
                    // The frame's reading is done with, one way or the other.
                }
            }
        }
    }
}
