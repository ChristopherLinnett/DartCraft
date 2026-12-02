package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock

/**
 * What keeps an export alive when the user leaves the app, as the parent's background recipe for Android says: a
 * foreground service, started while the app is in the foreground and always given its type, which keeps the process
 * alive, and a partial wake lock held for the export's length, which keeps the CPU awake when the screen is off. The
 * engine runs the export and Dart holds its job; this service only keeps them going and shows the notification, whose
 * Cancel is told to Dart through [ExportRelay].
 */
class ExportService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val stops = ExportStops(ExportRelay::stopRequested) { delay, block -> main.postDelayed(block, delay) }
    private lateinit var lock: ExportWakeLock
    private lateinit var notification: ExportNotification
    private lateinit var reports: ExportReports

    override fun onCreate() {
        super.onCreate()
        lock = ExportWakeLock.of(getSystemService(PowerManager::class.java), WAKE_LOCK_TAG)
        notification = ExportNotification(this)
        reports = ExportReports(lock, NotificationPace(), notification::update)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int,
    ): Int {
        if (intent?.action == ACTION_STOP) stops.cancelled { finish(startId) } else begin(startId)
        return START_NOT_STICKY
    }

    private fun begin(startId: Int) {
        val refused =
            refusalOf {
                startForeground(NOTIFICATION_ID, notification.showing(0L, 0L), foregroundServiceTypeFor(Build.VERSION.SDK_INT))
            }
        if (refused == null) {
            lock.hold()
            showing = reports
        }
        if (starts.settled(refused)) finish(startId)
    }

    /**
     * Android 15 gives a type of foreground service a time limit and calls this when it is spent: the export stops, as the
     * user's cancel does, and the service with it, or before it when the export takes longer than Android waits.
     */
    override fun onTimeout(
        startId: Int,
        fgsType: Int,
    ) = stops.timedOut { if (starts.mayStop()) finish(NEWEST_START) }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        if (showing === reports) showing = null
        lock.letGo()
        super.onDestroy()
    }

    /** Ends the service, unless a start newer than [startId] is on its way to it, which Android would end the process for. */
    private fun finish(startId: Int) {
        // A report that comes between here and the service's own end would put the notification back, with nothing to end it.
        showing = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    companion object {
        /** Cancels the export, from the notification. */
        const val ACTION_STOP = "io.github.christopherlinnett.effectsdart.effects_dart_example.STOP"

        /** The notification's id. */
        const val NOTIFICATION_ID = 1

        private const val WAKE_LOCK_TAG = "effects_dart_example:export"

        /** Android's own word for the newest start, whichever it is. */
        private const val NEWEST_START = -1

        private val starts = ExportStarts()

        /** Which export the service reads every message as the start of: the channel names it at each start, stamps its
         * token on the stop it tells, and ends the service only on the finish of the export that stands. */
        val serving = ExportServing()

        /** What shows the export's progress: the reports of the service in the foreground, while there is one. */
        private var showing: ExportReports? = null

        /**
         * Starts the service, from the user's tap while the app is in the foreground, and tells [answer] once it is in the
         * foreground with `null`, or with what Android refused it with.
         */
        fun start(
            context: Context,
            answer: (RuntimeException?) -> Unit,
        ) {
            starts.asked(answer)
            val refused =
                refusalOf {
                    checkNotNull(context.startForegroundService(Intent(context, ExportService::class.java))) {
                        "Android started no service"
                    }
                }
            if (refused != null) starts.settled(refused)
        }

        /** The export named [token] has written [done] of [total] frames: the bar shows it only while that export
         * is the one that stands, and never the next export's. */
        fun report(
            token: Long?,
            done: Long,
            total: Long,
        ) {
            if (!serving.heeds(token)) return
            showing?.reported(done, total, SystemClock.elapsedRealtime())
        }

        /** Ends the service, however the export ended. */
        fun end(context: Context) {
            showing = null
            if (starts.mayStop()) context.stopService(Intent(context, ExportService::class.java))
        }
    }
}
