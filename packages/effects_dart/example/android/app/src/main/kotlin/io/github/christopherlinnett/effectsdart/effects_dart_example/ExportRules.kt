package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.content.pm.ServiceInfo

/** What the notification's bar shows of an export: the bar's length and fill, or that it is open-ended. */
data class ProgressBar(
    val max: Int,
    val progress: Int,
    val indeterminate: Boolean,
)

/** The bar for [done] of [total] frames: open-ended until the engine says how many there are, and never past its end. */
fun progressBarOf(
    done: Long,
    total: Long,
): ProgressBar {
    if (total <= 0L) return ProgressBar(0, 0, true)
    val max = minOf(total, Int.MAX_VALUE.toLong()).toInt()
    return ProgressBar(max, done.coerceIn(0L, max.toLong()).toInt(), false)
}

/**
 * How often the notification is told of progress: Android drops the updates of a notification that comes more than
 * a few times a second, and a screen that never rests is one no accessibility service can read. An update goes out
 * when at least [minGapMillis] have passed since the last that did, and the first always does.
 */
class NotificationPace(
    private val minGapMillis: Long = MIN_GAP_MILLIS,
) {
    private var lastMillis: Long? = null

    /** Whether an update made at [nowMillis] goes out; if it does, it is the one the next is measured from. */
    fun allows(nowMillis: Long): Boolean {
        val last = lastMillis
        if (last != null && nowMillis - last < minGapMillis) return false
        lastMillis = nowMillis
        return true
    }

    companion object {
        /** One update in three seconds. */
        const val MIN_GAP_MILLIS = 3000L
    }
}

/**
 * The type a foreground service of an export is started under, always given: `mediaProcessing`, the type built for media
 * work, from Android 15 (API 35), and `dataSync` before it, since Android 14 rejects `mediaProcessing` and a start with
 * no type.
 */
fun foregroundServiceTypeFor(sdk: Int): Int =
    if (sdk >= MEDIA_PROCESSING_SINCE) {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
    } else {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
    }

private const val MEDIA_PROCESSING_SINCE = 35

/**
 * Runs [ask], which asks Android for the foreground service, and answers what Android refused it with, or `null` when it
 * did not: a start from the background, one past the time limit of its type (API 35), a type it does not take or a
 * permission the app lacks. Android throws each, as one of these two, from the call that asks for the service or from the
 * one that brings it to the foreground, where nothing but the service itself could catch it.
 */
fun refusalOf(ask: () -> Unit): RuntimeException? =
    try {
        ask()
        null
    } catch (refused: IllegalStateException) {
        refused
    } catch (refused: SecurityException) {
        refused
    }

/**
 * Which export every message to the service speaks of. Dart names each export once, at its start, and carries that
 * token in everything it tells of it after; the service keeps the token of the newest start alone, and takes no
 * message for any other, or for none: the last reports and the end of an export that is over, told after the next
 * one started, stop no service, clear no Cancel relay and move no bar. A start names a fresh token, and the finish
 * of the export that stands frees its place, so that what is told after a finish finds nothing to change either.
 * A token means nothing beyond being no other export's.
 */
class ExportServing {
    private var token: Long? = null

    /** The export named [named] now stands: it is the one messages are read as the start of, until its own finish. */
    fun started(named: Long) {
        token = named
    }

    /** Whether a message naming [named] speaks of the export that stands: one naming anything else speaks of an
     * export that is over, and the service takes nothing from it. */
    fun heeds(named: Long?): Boolean = named != null && named == token

    /** The export named [named] has finished: whether the service takes its ending as its own. The ending of the
     * export that stands frees its place; another's leaves the standing one untouched. */
    fun ended(named: Long?): Boolean {
        if (!heeds(named)) return false
        token = null
        return true
    }

    /** The token of the export that stands, or `null` where none does: what the service stamps on the stop it tells
     * Dart, so a cancel the channel kept for want of a listener still names the export it was told for. */
    fun current(): Long? = token
}

/**
 * The starts of the service that wait for Android, from the call that asks for one to the moment the service is in the
 * foreground, or has been refused it. Only then is a start answered, so Dart starts no export that nothing keeps alive.
 * An end asked for meanwhile waits too: Android ends a process that stops a service it promised to bring to the foreground
 * before it has. The service, the channel and this are used on the main thread alone.
 */
class ExportStarts {
    private val waiting = mutableListOf<(RuntimeException?) -> Unit>()
    private var endAsked = false

    /** A start was asked for, and [answer] is told how it went: with the refusal, or with `null`. */
    fun asked(answer: (RuntimeException?) -> Unit) {
        waiting += answer
        endAsked = false
    }

    /**
     * Android brought the service to the foreground, or refused it with [refused]: tells every start that waits, and
     * answers whether the service is to end now, because it was refused or its end was asked for while it started.
     */
    fun settled(refused: RuntimeException?): Boolean {
        val end = refused != null || endAsked
        val answers = waiting.toList()
        waiting.clear()
        endAsked = false
        answers.forEach { it(refused) }
        return end
    }

    /**
     * The end of the service was asked for: answers whether it may be stopped now. While a start waits it may not, and it
     * ends once that start has settled.
     */
    fun mayStop(): Boolean {
        endAsked = waiting.isNotEmpty()
        return !endAsked
    }
}

/**
 * How a stop reaches the export. The export runs in the engine and is cancelled by Dart's job, so the notification's
 * Cancel, and Android's own timeout of the service, are told to Dart through the channel that started the service. Dart
 * listens from that start to its own end of the service and no longer: a stop told to a Dart that holds no export would
 * wait in Flutter's buffer of the channel and cancel the next one.
 */
object ExportRelay {
    private var toDart: (() -> Unit)? = null

    /** Tells the next stops to [listener], and to no one it was told to before. */
    fun listenWith(listener: () -> Unit) {
        toDart = listener
    }

    /**
     * Stops telling [listener], and answers whether it was the one that was told: an activity that goes away after the
     * next one has come, as Android lets the old one, takes nothing from the next.
     */
    fun stopListening(listener: () -> Unit): Boolean {
        val listened = toDart === listener
        if (listened) toDart = null
        return listened
    }

    /** Tells Dart to stop the export, and answers whether there was a Dart to tell. */
    fun stopRequested(): Boolean {
        val listener = toDart ?: return false
        listener()
        return true
    }
}

/**
 * What the service does when it is asked to stop, by the user or by Android. [tellDart] tells Dart, whose cancelled export
 * ends the service, and answers whether there was a Dart to tell; [later] runs a block after a time.
 */
class ExportStops(
    private val tellDart: () -> Boolean,
    private val later: (delayMillis: Long, block: () -> Unit) -> Unit,
) {
    /** The user's Cancel. With no Dart to tell, [end] ends the service. */
    fun cancelled(end: () -> Unit) {
        if (!tellDart()) end()
    }

    /**
     * Android's timeout. The service has seconds to stop before Android ends the process, and an export winds down only at
     * its next frame, so [end] ends the service once the grace has passed, whether or not the export has ended by then.
     */
    fun timedOut(end: () -> Unit) {
        if (tellDart()) later(TIMEOUT_GRACE_MILLIS, end) else end()
    }

    companion object {
        /** Three seconds, of the few Android gives. */
        const val TIMEOUT_GRACE_MILLIS = 3000L
    }
}

/**
 * What a report of the export's progress does: the wake lock's backstop starts again, so an export that goes on is never
 * left with no lock, however long it is, and [show] shows the report. Both at the pace of the notification.
 */
class ExportReports(
    private val lock: ExportWakeLock,
    private val pace: NotificationPace,
    private val show: (done: Long, total: Long) -> Unit,
) {
    /** The export has written [done] of [total] frames, at [nowMillis]. */
    fun reported(
        done: Long,
        total: Long,
        nowMillis: Long,
    ) {
        if (!pace.allows(nowMillis)) return
        lock.hold()
        show(done, total)
    }
}
