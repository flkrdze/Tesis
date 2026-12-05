package com.example.meeting_ai

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat

class ProcessingForegroundService : Service() {
    override fun onCreate() {
        super.onCreate()
        createNotificationChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(
            PROCESSING_NOTIFICATION_ID,
            processingNotification(this, "Подготавливаю конспект")
        )
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        stopForeground(true)
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.example.meeting_ai.START_PROCESSING"
        private const val PROCESSING_CHANNEL_ID = "note_processing"
        private const val COMPLETION_CHANNEL_ID = "note_completion"
        private const val PROCESSING_NOTIFICATION_ID = 701
        private const val COMPLETION_NOTIFICATION_ID = 702
        private const val TAG = "MeetingAIProcessing"

        fun update(context: Context, status: String) {
            createNotificationChannels(context)
            try {
                notificationManager(context).notify(
                    PROCESSING_NOTIFICATION_ID,
                    processingNotification(context, status)
                )
            } catch (error: SecurityException) {
                Log.w(TAG, "Notification permission is not available", error)
            }
        }

        fun finish(context: Context, title: String?) {
            createNotificationChannels(context)
            try {
                notificationManager(context).notify(
                    COMPLETION_NOTIFICATION_ID,
                    NotificationCompat.Builder(context, COMPLETION_CHANNEL_ID)
                        .setSmallIcon(android.R.drawable.ic_menu_info_details)
                        .setContentTitle("Конспект готов")
                        .setContentText(title ?: "Откройте приложение, чтобы посмотреть.")
                        .setContentIntent(openAppIntent(context))
                        .setAutoCancel(true)
                        .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                        .build()
                )
            } catch (_: SecurityException) {
                // Notification permission can be revoked while processing.
            }
            context.stopService(Intent(context, ProcessingForegroundService::class.java))
        }

        fun fail(context: Context) {
            createNotificationChannels(context)
            try {
                notificationManager(context).notify(
                    COMPLETION_NOTIFICATION_ID,
                    NotificationCompat.Builder(context, COMPLETION_CHANNEL_ID)
                        .setSmallIcon(android.R.drawable.ic_dialog_alert)
                        .setContentTitle("Не удалось создать конспект")
                        .setContentText("Откройте Meeting AI, чтобы узнать подробности.")
                        .setContentIntent(openAppIntent(context))
                        .setAutoCancel(true)
                        .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                        .build()
                )
            } catch (_: SecurityException) {
                // Notification permission can be revoked while processing.
            }
            context.stopService(Intent(context, ProcessingForegroundService::class.java))
        }

        private fun processingNotification(context: Context, status: String) =
            NotificationCompat.Builder(context, PROCESSING_CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_popup_sync)
                .setContentTitle("Meeting AI")
                .setContentText(status)
                .setContentIntent(openAppIntent(context))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()

        private fun openAppIntent(context: Context): PendingIntent {
            val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            intent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun notificationManager(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun createNotificationChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = notificationManager(context)
            manager.createNotificationChannel(
                NotificationChannel(
                    PROCESSING_CHANNEL_ID,
                    "Обработка заметок",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    COMPLETION_CHANNEL_ID,
                    "Готовые конспекты",
                    NotificationManager.IMPORTANCE_DEFAULT
                )
            )
        }
    }
}
