package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

private const val CHANNEL_ID = "export"

/** The notification the foreground service shows while an export runs: its progress, and a way to cancel it. */
class ExportNotification(
    private val context: Context,
) {
    init {
        val channel = NotificationChannel(CHANNEL_ID, context.getString(R.string.export_channel), NotificationManager.IMPORTANCE_LOW)
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    /** The notification for an export that has written [done] of [total] frames. */
    fun showing(
        done: Long,
        total: Long,
    ): Notification {
        val bar = progressBarOf(done, total)
        val cancel = Intent(context, ExportService::class.java).setAction(ExportService.ACTION_STOP)
        val cancelIntent = PendingIntent.getService(context, 0, cancel, PendingIntent.FLAG_IMMUTABLE)
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
        return Notification
            .Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle(context.getString(R.string.exporting_title))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(bar.max, bar.progress, bar.indeterminate)
            .apply {
                if (open != null) setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
            }.addAction(Notification.Action.Builder(null, context.getString(R.string.cancel_export), cancelIntent).build())
            .build()
    }

    /** Shows an export that has written [done] of [total] frames. */
    fun update(
        done: Long,
        total: Long,
    ) = context.getSystemService(NotificationManager::class.java).notify(ExportService.NOTIFICATION_ID, showing(done, total))
}
