package com.shadow.shadow_safety

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/// Restarts the background monitoring service after a device reboot so the
/// app stays resilient without the user having to reopen it.
class ShadowBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            "android.intent.action.LOCKED_BOOT_COMPLETED",
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> {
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