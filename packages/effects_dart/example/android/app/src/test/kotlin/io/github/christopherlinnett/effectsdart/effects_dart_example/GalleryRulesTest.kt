package io.github.christopherlinnett.effectsdart.effects_dart_example

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The gallery's rules that are no Android: what an answer of the gallery's publishing means, how the two
 * failures of a refused adding — the one that refused it and a failure to take the entry back — are told
 * as one, and what an adding that ended well answers when its frame fails to be read.
 */
class GalleryRulesTest {
    @Test fun `publishing that changed the one entry it was asked for is publishing done`() {
        assertNull(GalleryChannel.publishingFault(1, "movie.mp4"))
    }

    @Test fun `publishing that changed no row says the entry the gallery took is gone`() {
        val fault = GalleryChannel.publishingFault(0, "movie.mp4")
        assertEquals(
            "the gallery left the entry it took for movie.mp4 pending, and published nothing",
            fault,
        )
    }

    @Test fun `publishing that changed more than the one entry asked is refused too`() {
        val fault = GalleryChannel.publishingFault(3, "movie.mp4")
        assertEquals("the gallery changed 3 entries when publishing movie.mp4, and only its own one was asked", fault)
    }

    @Test fun `the refused adding ends with the failure that refused it`() {
        val refusal = IllegalStateException("the gallery would not let the movie be written into it")
        assertSame(refusal, GalleryChannel.endingFault(refusal, null))
        assertEquals(emptyArray<Throwable>().toList(), refusal.suppressed.toList())
    }

    @Test fun `a failure to take the entry back is told beside the refusal and never in its place`() {
        val refusal = IllegalStateException("the gallery would not let the movie be written into it")
        val stuck = IllegalStateException("the entry stands and will not be taken back")
        val told = GalleryChannel.endingFault(refusal, stuck)
        assertSame(refusal, told)
        assertEquals(listOf<Throwable>(stuck), told.suppressed.toList())
    }

    @Test fun `a frame step that ends with an Error of its own answers no frame and leaves the adding held`() {
        var held = false
        val frame = GalleryChannel.addedAnswer(
            publish = { held = true },
            readFrame = { throw OutOfMemoryError("the first frame of a huge movie would not fit") },
        )
        assertNull(frame)
        assertTrue("the movie the gallery took stands through a picture that would not be read", held)
    }

    @Test fun `a frame read that answers one is kept beside the adding that ended well`() {
        val png = byteArrayOf(1, 2, 3)
        assertSame(png, GalleryChannel.addedAnswer(publish = { }, readFrame = { png }))
    }

    @Test fun `an adding the gallery refuses is told whole, and no frame is read beside it`() {
        val refusal = IllegalStateException("the gallery took no entry for movie.mp4")
        var frameRead = false
        val told = assertThrows(IllegalStateException::class.java) {
            GalleryChannel.addedAnswer(
                publish = { throw refusal },
                readFrame = { frameRead = true; ByteArray(0) },
            )
        }
        assertSame(refusal, told)
        assertFalse(frameRead)
    }
}
