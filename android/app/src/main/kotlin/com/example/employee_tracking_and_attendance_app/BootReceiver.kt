package com.example.attendance_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * Restarts native tracking after boot, package replacement, or watchdog restart alarm.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        LocationTrackingForegroundService.appendPersistedDebugLog(
            context,
            "BOOT",
            "Received action=$action"
        )
        Log.d("BootReceiver", "Received action=$action")
        val isSupportedAction =
            action == Intent.ACTION_BOOT_COMPLETED ||
                action == Intent.ACTION_LOCKED_BOOT_COMPLETED ||
                action == Intent.ACTION_MY_PACKAGE_REPLACED ||
                action == "android.intent.action.QUICKBOOT_POWERON" ||
                action == LocationTrackingForegroundService.ACTION_RESTART
        if (!isSupportedAction) {
            return
        }

        val prefs = context.getSharedPreferences(
            LocationTrackingForegroundService.PREFS_NAME,
            Context.MODE_PRIVATE
        )
        if (!prefs.getBoolean(LocationTrackingForegroundService.KEY_IS_TRACKING, false)) {
            LocationTrackingForegroundService.appendPersistedDebugLog(
                context,
                "BOOT",
                "Skipping restart because tracking flag is false"
            )
            Log.d("BootReceiver", "Skipping restart because tracking flag is false")
            return
        }

        if (LocationTrackingForegroundService.shouldAutoStopNow()) {
            LocationTrackingForegroundService.clearTrackingState(
                context,
                "Location tracking stopped automatically at 10:00 PM."
            )
            LocationTrackingForegroundService.appendPersistedDebugLog(
                context,
                "BOOT",
                "Skipped restart because daily auto-stop cutoff has passed"
            )
            Log.d("BootReceiver", "Skipped restart because daily auto-stop cutoff has passed")
            return
        }

        val serviceIntent = Intent(context, LocationTrackingForegroundService::class.java).apply {
            this.action = LocationTrackingForegroundService.ACTION_START
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(serviceIntent)
        } else {
            context.startService(serviceIntent)
        }
        Log.d(
            "BootReceiver",
            "Location tracking service started for action=$action reason=${intent.getStringExtra(LocationTrackingForegroundService.EXTRA_RESTART_REASON)}"
        )
        LocationTrackingForegroundService.appendPersistedDebugLog(
            context,
            "BOOT",
            "Location tracking service started for action=$action"
        )
    }
}
