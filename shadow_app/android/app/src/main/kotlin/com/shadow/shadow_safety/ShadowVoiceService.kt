package com.shadow.shadow_safety

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.content.ContextCompat

/// Foreground service that keeps the microphone available for background
/// voice-SOS listening. The Dart isolate performs the MFCC/DTW matching; this
/// service only holds the microphone foreground-service type and a partial
/// wake lock so Android does not silence or suspend the mic when the user
/// leaves the app, locks the screen, or the activity is destroyed.
class ShadowVoiceService : Service() {
    companion object {
        const val NOTIF_ID = 9104
        const val CHANNEL_ID = "shadow_voice"
        const val CHANNEL_NAME = "SHADOW voice SOS"
        const val CHANNEL_DESC = "Listens for your safe word in the background"

        fun start(context: Context) {
            val intent = Intent(context, ShadowVoiceService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ShadowVoiceService::class.java))
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // A microphone foreground service on API 34+ hard-crashes if the
        // runtime RECORD_AUDIO permission is missing, so bail out cleanly.
        val hasMic = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasMic) {
            stopSelf()
            return START_NOT_STICKY
        }
        startForegroundCompat()
        acquireWakeLock()
        // If the OS reclaims the service, ask it to restart so background
        // listening can resume as soon as the process is alive again.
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
                setContentTitle("SHADOW voice SOS")
                setContentText("Listening for your safe word")
                setContentIntent(contentIntent)
                setOngoing(true)
            }.build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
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
                "SHADOW:voice",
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
