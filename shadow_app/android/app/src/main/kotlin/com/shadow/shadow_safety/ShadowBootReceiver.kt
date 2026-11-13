package com.shadow.shadow_safety

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat

/// Restarts the background monitoring service after a device reboot so the
/// app stays resilient without the user having to reopen it.
class ShadowBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            "android.intent.action.LOCKED_BOOT_COMPLETED",
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> {
                // A location-tagged foreground service needs the runtime
                // location permission already granted (enforced on API 34+).
                // Without it, starting the service hard-crashes the process,
                // so only start when the user has granted the permission.
                val hasFine = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_FINE_LOCATION,
                ) == PackageManager.PERMISSION_GRANTED
                val hasCoarse = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ) == PackageManager.PERMISSION_GRANTED
                if (!(hasFine || hasCoarse)) return
                try {
                    ShadowMonitorService.start(context)
                } catch (_: Exception) {
                    // Some OEMs restrict background starts; the service is
                    // restarted the next time the app is opened anyway.
                }
            }
        }
    }
}