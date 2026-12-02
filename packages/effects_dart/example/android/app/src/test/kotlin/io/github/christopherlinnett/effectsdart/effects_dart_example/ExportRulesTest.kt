package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.content.pm.ServiceInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The export's rules that are no Android: what the notification's bar shows, which type the service runs under, when its
 * start is answered and its end taken, how a stop is told, how Android's timeout ends it, and when the wake lock is held.
 */
class ExportRulesTest {
    @Test fun `a bar with no total yet is open-ended`() {
        assertEquals(ProgressBar(0, 0, true), progressBarOf(0, 0))
        assertEquals(ProgressBar(0, 0, true), progressBarOf(5, 0))
    }

    @Test fun `a bar shows the frames done of the total, and never past its end`() {
        assertEquals(ProgressBar(300, 12, false), progressBarOf(12, 300))
        assertEquals(ProgressBar(300, 300, false), progressBarOf(301, 300))
        assertEquals(ProgressBar(300, 0, false), progressBarOf(-1, 300))
    }

    @Test fun `a total too long for the notification's bar is cut to what it holds`() {
        assertEquals(ProgressBar(Int.MAX_VALUE, Int.MAX_VALUE, false), progressBarOf(Long.MAX_VALUE, Long.MAX_VALUE))
    }

    @Test fun `the service runs as media processing from Android 15 and as data sync before it`() {
        assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC, foregroundServiceTypeFor(29))
        assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC, foregroundServiceTypeFor(34))
        assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING, foregroundServiceTypeFor(35))
        assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING, foregroundServiceTypeFor(37))
    }

    @Test fun `a stop is told to the Dart that listens, once for each stop, and answers that there was none when there is none`() {
        assertFalse(ExportRelay.stopRequested())
        var told = 0
        val dart: () -> Unit = { told++ }
        ExportRelay.listenWith(dart)
        assertTrue(ExportRelay.stopRequested())
        assertEquals(1, told)
        assertTrue(ExportRelay.stopRequested())
        assertEquals(2, told)
        assertTrue(ExportRelay.stopListening(dart))
        assertFalse(ExportRelay.stopRequested())
        assertEquals(2, told)
    }

    @Test fun `a Dart that goes away after the next one listens takes nothing from it, and one that never listened ends nothing`() {
        var told = ""
        val old: () -> Unit = { told += "old" }
        val next: () -> Unit = { told += "next" }
        assertFalse(ExportRelay.stopListening(old))
        ExportRelay.listenWith(old)
        ExportRelay.listenWith(next)
        assertFalse(ExportRelay.stopListening(old))
        assertTrue(ExportRelay.stopRequested())
        assertEquals("next", told)
        assertTrue(ExportRelay.stopListening(next))
        assertFalse(ExportRelay.stopListening(next))
    }

    @Test fun `a start is answered once, when the service is in the foreground and not before, and the service goes on`() {
        val answers = mutableListOf<RuntimeException?>()
        val starts = ExportStarts()
        starts.asked { answers += it }
        assertEquals(emptyList<RuntimeException?>(), answers)
        assertFalse(starts.settled(null))
        assertEquals(listOf<RuntimeException?>(null), answers)
        assertTrue(starts.mayStop())
        assertFalse(starts.settled(null))
        assertEquals(1, answers.size)
    }

    @Test fun `a start Android refuses is answered with the refusal, and the service ends`() {
        val answers = mutableListOf<RuntimeException?>()
        val starts = ExportStarts()
        val refusal = IllegalStateException("Time limit already exhausted for foreground service type dataSync")
        starts.asked { answers += it }
        assertTrue(starts.settled(refusal))
        assertEquals(listOf<RuntimeException?>(refusal), answers)
        starts.asked { answers += it }
        assertFalse(starts.settled(null))
        assertEquals(listOf(refusal, null), answers)
    }

    @Test fun `an end asked for while the service starts waits for the start, which is answered, and the service ends then`() {
        var answered = 0
        val starts = ExportStarts()
        starts.asked { answered++ }
        assertFalse(starts.mayStop())
        assertEquals(0, answered)
        assertTrue(starts.settled(null))
        assertEquals(1, answered)
        assertTrue(starts.mayStop())
    }

    @Test fun `a start asked for after an end that waits keeps the service, and every start that waits is answered`() {
        var answered = 0
        val starts = ExportStarts()
        starts.asked { answered++ }
        assertFalse(starts.mayStop())
        starts.asked { answered++ }
        assertFalse(starts.settled(null))
        assertEquals(2, answered)
    }

    @Test fun `what Android refuses a foreground service with is answered, and anything else is no refusal`() {
        assertNull(refusalOf {})
        val state = IllegalStateException("startForegroundService() not allowed")
        assertSame(state, refusalOf { throw state })
        val permission = SecurityException("Foreground not allowed as per app op")
        assertSame(permission, refusalOf { throw permission })
        assertThrows(IllegalArgumentException::class.java) { refusalOf { throw IllegalArgumentException("a fault of the app's") } }
    }

    private class Stops(
        dart: Boolean,
    ) {
        val happened = mutableListOf<String>()
        private var afterwards: () -> Unit = {}
        val stops =
            ExportStops(
                {
                    happened += "told"
                    dart
                },
                { delay, block ->
                    happened += "in $delay"
                    afterwards = block
                },
            )

        fun end() {
            happened += "ended"
        }

        fun timePasses() = afterwards()
    }

    @Test fun `Cancel is told to Dart, whose export ends the service, and ends the service itself when there is no Dart`() {
        val told = Stops(dart = true)
        told.stops.cancelled(told::end)
        assertEquals(listOf("told"), told.happened)
        val alone = Stops(dart = false)
        alone.stops.cancelled(alone::end)
        assertEquals(listOf("told", "ended"), alone.happened)
    }

    @Test fun `Android's timeout is told to Dart, and the service ends within seconds whether or not the export has`() {
        val told = Stops(dart = true)
        told.stops.timedOut(told::end)
        assertEquals(listOf("told", "in 3000"), told.happened)
        told.timePasses()
        assertEquals(listOf("told", "in 3000", "ended"), told.happened)
        val alone = Stops(dart = false)
        alone.stops.timedOut(alone::end)
        assertEquals(listOf("told", "ended"), alone.happened)
    }

    private class FakeLock : WakeLockHandle {
        var held = false
        val timeouts = mutableListOf<Long>()
        var releases = 0

        override val isHeld get() = held

        override fun acquire(timeoutMillis: Long) {
            held = true
            timeouts += timeoutMillis
        }

        override fun release() {
            held = false
            releases++
        }
    }

    @Test fun `the wake lock is taken with its backstop, taking it again starts the backstop anew, and one end lets go of it`() {
        val handle = FakeLock()
        val lock = ExportWakeLock(handle)
        lock.hold()
        assertEquals(listOf(ExportWakeLock.BACKSTOP_MILLIS), handle.timeouts)
        lock.hold()
        assertEquals(listOf(ExportWakeLock.BACKSTOP_MILLIS, ExportWakeLock.BACKSTOP_MILLIS), handle.timeouts)
        assertTrue(handle.held)
        lock.letGo()
        lock.letGo()
        assertFalse(handle.held)
        assertEquals(1, handle.releases)
    }

    @Test fun `an export longer than the backstop keeps its lock - each report that shows takes it again`() {
        val handle = FakeLock()
        val shown = mutableListOf<Pair<Long, Long>>()
        val reports =
            ExportReports(ExportWakeLock(handle, backstopMillis = 5_000), NotificationPace(minGapMillis = 1_000)) { done, total ->
                shown += done to total
            }
        reports.reported(1, 30, 10_000)
        reports.reported(2, 30, 10_500)
        reports.reported(3, 30, 11_000)
        assertEquals(listOf(5_000L, 5_000L), handle.timeouts)
        assertEquals(listOf(1L to 30L, 3L to 30L), shown)
        // Android's own end of a lock whose backstop passed, and the report that comes after it.
        handle.held = false
        reports.reported(4, 30, 20_000)
        assertTrue(handle.held)
    }

    @Test fun `the backstop outlasts the gap between two reports that take the lock by far`() {
        assertTrue(ExportWakeLock.BACKSTOP_MILLIS > 100 * NotificationPace.MIN_GAP_MILLIS)
    }

    @Test fun `letting go of a lock never held is no error`() {
        val handle = FakeLock()
        ExportWakeLock(handle).letGo()
        assertEquals(0, handle.releases)
    }

    @Test fun `the backstop is a timeout, so a wedged process frees the CPU by itself`() {
        assertTrue(ExportWakeLock.BACKSTOP_MILLIS > 0)
        val handle = FakeLock()
        ExportWakeLock(handle, backstopMillis = 5L).hold()
        assertEquals(listOf(5L), handle.timeouts)
    }

    @Test fun `the notification is told of progress at most once in its gap, and the first update always goes out`() {
        val pace = NotificationPace(minGapMillis = 1000)
        assertTrue(pace.allows(5_000))
        assertFalse(pace.allows(5_001))
        assertFalse(pace.allows(5_999))
        assertTrue(pace.allows(6_000))
        assertFalse(pace.allows(6_500))
    }

    @Test fun `only the export that stands is the one its messages speak for`() {
        val serving = ExportServing()
        assertNull(serving.current())
        assertFalse(serving.heeds(1L))
        assertFalse(serving.heeds(null))
        serving.started(1L)
        assertEquals(1L, serving.current())
        assertTrue(serving.heeds(1L))
        assertFalse(serving.heeds(2L))
        assertFalse(serving.heeds(null))
    }

    @Test fun `a finish and a progress of an earlier export after a later one started change nothing of the later one, and the standing export's own finish ends it`() {
        val serving = ExportServing()
        serving.started(1L)
        serving.started(2L)
        assertFalse(serving.heeds(1L))
        assertFalse(serving.ended(1L))
        assertTrue(serving.heeds(2L))
        assertTrue(serving.ended(2L))
        assertNull(serving.current())
        assertFalse(serving.ended(2L))
    }
}
