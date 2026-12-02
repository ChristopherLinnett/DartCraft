package io.github.christopherlinnett.effectsdart.effects_dart_example

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/**
 * The gallery's rules that are no Android: what an answer of the gallery's publishing means, and how the two
 * failures of a refused adding — the one that refused it and a failure to take the entry back — are told as one.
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
}
