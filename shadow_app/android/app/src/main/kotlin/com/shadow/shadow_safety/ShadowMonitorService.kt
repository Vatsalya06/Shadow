package com.shadow.shadow_safety

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/// Foreground service that keeps the SHADOW process resident so in-Dart
/// monitoring (check-in timers, corridor/anomaly polling, outbox flush)
/// keeps running while the user has other apps in the foreground. Also takes
/// a partial wake lock so timers survive Doze, and restarts after reboot via
/// [ShadowBootReceiver].
class ShadowMonitorService : Service() {
    companion object {
        const val NOTIF_ID = 9102
        const val CHANNEL_ID = "shadow_monitor"
        const val CHANNEL_NAME = "SHADOW monitoring"
        const val CHANNEL_DESC = "Keeps SOS monitoring active in the background"

        fun start(context: Context) {
            val intent = Intent(context, ShadowMonitorService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForegroundCompat()
        acquireWakeLock()
        // Keep alive: if the OS reclaims this service, retry shortly after.
        return START_STICKY
    }

    private fun startForegroundCompat() {
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply { description = CHANNEL_DESC }
        manager.createNotificationChannel(channel)

        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val notification: Notification =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }.apply {
                setSmallIcon(R.mipmap.ic_launcher)
                setContentTitle("SHADOW monitoring")
                setContentText("Check-in, route & guardian alerts active")
                setContentIntent(contentIntent)
                setOngoing(true)
            }.build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "SHADOW:monitor",
            ).apply { acquire() }
        } catch (_: Exception) {
            wakeLock = null
        }
    }

    override fun onDestroy() {
        wakeLock?.let {
            if (it.isHeld) it.release()
        }
        wakeLock = null
        super.onDestroy()
    }
}