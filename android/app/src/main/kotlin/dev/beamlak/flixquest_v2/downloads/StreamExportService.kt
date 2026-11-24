package dev.beamlak.flixquest_v2.downloads

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import dev.beamlak.flixquest_v2.MainActivity
import dev.beamlak.flixquest_v2.R

/**
 * Beta93 item 2: keeps an in-progress "Save a copy" / "Open with another
 * player" export alive when the app is backgrounded or the phone is locked.
 * The download service already survives that way; the export ran in the
 * plain process and died with it, leaving a partial file behind. The
 * exporter starts this service when work begins and stops it when the
 * export finishes (success or failure). START_NOT_STICKY: if the process
 * is killed anyway, the export is lost, not restarted — the next attempt
 * re-exports from the intact cache.
 */
class StreamExportService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var title = "video"

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "video"
        startForeground(NOTIFICATION_ID, buildNotification(progress))
        handler.post(progressUpdater)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(progressUpdater)
        progress = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private val progressUpdater = object : Runnable {
        override fun run() {
            val manager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(NOTIFICATION_ID, buildNotification(progress))
            handler.postDelayed(this, 1_000L)
        }
    }

    private fun buildNotification(progress: Float?): Notification {
        val intent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val percent = progress?.let { (it * 100).toInt().coerceIn(0, 100) }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Preparing $title")
            .setContentText(
                percent?.let { "$it%  •  FlixQuest export" }
                    ?: "Preparing video for export",
            )
            .setSubText("FlixQuest export")
            .setContentIntent(pendingIntent)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
            .setProgress(100, percent ?: 0, percent == null)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Video exports",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Progress while a downloaded video is prepared for sharing"
            },
        )
    }

    companion object {
        const val CHANNEL_ID = "stream_exports"
        const val NOTIFICATION_ID = 4_305
        private const val EXTRA_TITLE = "title"

        /** Written by the exporter as the export advances (0..1), null when idle. */
        @Volatile
        var progress: Float? = null

        fun start(context: Context, title: String) {
            val intent = Intent(context, StreamExportService::class.java).apply {
                putExtra(EXTRA_TITLE, title)
            }
            try {
                context.startForegroundService(intent)
            } catch (_: Exception) {
                // Starting a foreground service from the background is
                // refused on newer Android; the export still runs, it just
                // is not protected from the process being reclaimed.
            }
        }

        fun stop(context: Context) {
            progress = null
            context.stopService(Intent(context, StreamExportService::class.java))
        }
    }
}
