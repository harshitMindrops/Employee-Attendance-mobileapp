package com.example.attendance_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.net.Uri
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.example.attendance_app/native_location"
    private val eventChannelName = "com.example.attendance_app/native_location_events"
    private var trackingEventSink: EventChannel.EventSink? = null
    private var isTrackingReceiverRegistered = false

    private fun persistTrackingDebug(message: String) {
        android.util.Log.d("MainActivity", message)
        LocationTrackingForegroundService.appendPersistedDebugLog(this, "BRIDGE", message)
    }

    private val trackingStatusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != LocationTrackingForegroundService.ACTION_STATUS_BROADCAST) {
                return
            }
            trackingEventSink?.success(intent.toTrackingStatusMap())
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startNativeTracking" -> {
                        @Suppress("UNCHECKED_CAST")
                        val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                        val apiUrl = args["apiUrl"] as? String
                        val authToken = args["authToken"] as? String
                        val userId = args["userId"] as? String
                        val attendanceId = args["attendanceId"] as? String
                        val intervalSeconds = (args["intervalSeconds"] as? Number)?.toInt() ?: 300
                        val requestIntervalSeconds =
                            (args["requestIntervalSeconds"] as? Number)?.toInt() ?: 30
                        val minUpdateIntervalSeconds =
                            (args["minUpdateIntervalSeconds"] as? Number)?.toInt() ?: 15
                        val heartbeatIntervalSeconds =
                            (args["heartbeatIntervalSeconds"] as? Number)?.toInt()
                                ?: intervalSeconds
                        val distanceFilterMeters =
                            (args["distanceFilterMeters"] as? Number)?.toInt() ?: 20
                        val maxAccuracyMeters =
                            (args["maxAccuracyMeters"] as? Number)?.toFloat() ?: 150f
                        val minMovementMeters =
                            (args["minMovementMeters"] as? Number)?.toFloat() ?: 5f
                        val minSpeedMps =
                            (args["minSpeedMps"] as? Number)?.toFloat() ?: 0.5f
                        val maxSpeedKmh =
                            (args["maxSpeedKmh"] as? Number)?.toFloat() ?: 180f
                        val trackingProfile = args["trackingProfile"] as? String ?: "balanced"
                        persistTrackingDebug(
                            "startNativeTracking userId=$userId attendanceId=$attendanceId " +
                                "interval=${intervalSeconds}s profile=$trackingProfile"
                        )

                        if (apiUrl.isNullOrBlank() ||
                            authToken.isNullOrBlank() ||
                            userId.isNullOrBlank()
                        ) {
                            result.error(
                                "INVALID_ARGS",
                                "apiUrl, authToken and userId are required",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        val prefs = getSharedPreferences(
                            LocationTrackingForegroundService.PREFS_NAME,
                            MODE_PRIVATE
                        )
                        prefs.edit()
                            .putBoolean(LocationTrackingForegroundService.KEY_IS_TRACKING, true)
                            .putLong(
                                LocationTrackingForegroundService.KEY_TRACKING_START_TIME_MILLIS,
                                System.currentTimeMillis()
                            )
                            .putString(LocationTrackingForegroundService.KEY_API_URL, apiUrl)
                            .putString(LocationTrackingForegroundService.KEY_AUTH_TOKEN, authToken)
                            .putString(LocationTrackingForegroundService.KEY_USER_ID, userId)
                            .putString(
                                LocationTrackingForegroundService.KEY_ATTENDANCE_ID,
                                attendanceId
                            )
                            .putInt(
                                LocationTrackingForegroundService.KEY_INTERVAL_SECONDS,
                                intervalSeconds.coerceIn(30, 3600)
                            )
                            .putInt(
                                LocationTrackingForegroundService.KEY_REQUEST_INTERVAL_SECONDS,
                                requestIntervalSeconds.coerceIn(10, 600)
                            )
                            .putInt(
                                LocationTrackingForegroundService.KEY_MIN_UPDATE_INTERVAL_SECONDS,
                                minUpdateIntervalSeconds.coerceIn(5, 300)
                            )
                            .putInt(
                                LocationTrackingForegroundService.KEY_HEARTBEAT_INTERVAL_SECONDS,
                                heartbeatIntervalSeconds.coerceIn(30, 1800)
                            )
                            .putInt(
                                LocationTrackingForegroundService.KEY_DISTANCE_FILTER_METERS,
                                distanceFilterMeters.coerceIn(5, 100)
                            )
                            .putFloat(
                                LocationTrackingForegroundService.KEY_MAX_ACCURACY_METERS,
                                maxAccuracyMeters.coerceIn(50f, 1000f)
                            )
                            .putFloat(
                                LocationTrackingForegroundService.KEY_MIN_MOVEMENT_METERS,
                                minMovementMeters.coerceIn(3f, 50f)
                            )
                            .putFloat(
                                LocationTrackingForegroundService.KEY_MIN_SPEED_MPS,
                                minSpeedMps.coerceIn(0.1f, 5f)
                            )
                            .putFloat(
                                LocationTrackingForegroundService.KEY_MAX_SPEED_KMH,
                                maxSpeedKmh.coerceIn(60f, 300f)
                            )
                            .putString(
                                LocationTrackingForegroundService.KEY_TRACKING_PROFILE,
                                trackingProfile
                            )
                            .apply()

                        val serviceIntent =
                            Intent(this, LocationTrackingForegroundService::class.java).apply {
                                action = LocationTrackingForegroundService.ACTION_START
                            }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(serviceIntent)
                        } else {
                            startService(serviceIntent)
                        }
                        persistTrackingDebug("Native foreground tracking start requested")
                        result.success(true)
                    }

                    "stopNativeTracking" -> {
                        persistTrackingDebug("stopNativeTracking requested from Flutter")
                        val prefs = getSharedPreferences(
                            LocationTrackingForegroundService.PREFS_NAME,
                            MODE_PRIVATE
                        )
                        prefs.edit()
                            .putBoolean(LocationTrackingForegroundService.KEY_IS_TRACKING, false)
                            .apply()
                        val serviceIntent =
                            Intent(this, LocationTrackingForegroundService::class.java).apply {
                                action = LocationTrackingForegroundService.ACTION_STOP
                            }
                        startService(serviceIntent)
                        persistTrackingDebug("Native foreground tracking stop requested")
                        result.success(true)
                    }

                    "triggerNativeSync" -> {
                        val source = call.argument<String>("source") ?: "manual"
                        persistTrackingDebug(
                            "triggerNativeSync requested from Flutter source=$source " +
                                "running=${LocationTrackingForegroundService.isServiceRunning}"
                        )
                        if (!LocationTrackingForegroundService.isServiceRunning) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        val serviceIntent =
                            Intent(this, LocationTrackingForegroundService::class.java).apply {
                                action = LocationTrackingForegroundService.ACTION_SYNC
                                putExtra(LocationTrackingForegroundService.EXTRA_SYNC_SOURCE, source)
                            }
                        startService(serviceIntent)
                        result.success(true)
                    }

                    "isNativeTrackingRunning" -> {
                        result.success(LocationTrackingForegroundService.isServiceRunning)
                    }

                    "getNativeTrackingStatus" -> {
                        result.success(
                            LocationTrackingForegroundService.getPersistedStatusSnapshot(this)
                        )
                    }

                    "getNativeTrackingDebugLogs" -> {
                        result.success(
                            LocationTrackingForegroundService.getPersistedDebugLogs(this)
                        )
                    }

                    "clearNativeTrackingDebugLogs" -> {
                        LocationTrackingForegroundService.clearPersistedDebugLogs(this)
                        persistTrackingDebug("Native tracking debug logs cleared from Flutter")
                        result.success(true)
                    }

                    "openNativeTrackingSetting" -> {
                        val action = call.argument<String>("action") ?: ""
                        result.success(openNativeTrackingSetting(action))
                    }

                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        trackingEventSink = events
                        trackingEventSink?.success(
                            LocationTrackingForegroundService.getPersistedStatusSnapshot(
                                this@MainActivity
                            )
                        )
                    }

                    override fun onCancel(arguments: Any?) {
                        trackingEventSink = null
                    }
                }
            )
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    "location_tracking_channel",
                    "Location Tracking",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    "tracking_channel",
                    "Tracking Service",
                    NotificationManager.IMPORTANCE_HIGH
                )
            )
        }
        registerTrackingStatusReceiver()
    }

    override fun onDestroy() {
        unregisterTrackingStatusReceiver()
        super.onDestroy()
    }

    private fun registerTrackingStatusReceiver() {
        if (isTrackingReceiverRegistered) {
            return
        }
        ContextCompat.registerReceiver(
            this,
            trackingStatusReceiver,
            IntentFilter(LocationTrackingForegroundService.ACTION_STATUS_BROADCAST),
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        isTrackingReceiverRegistered = true
    }

    private fun unregisterTrackingStatusReceiver() {
        if (!isTrackingReceiverRegistered) {
            return
        }
        unregisterReceiver(trackingStatusReceiver)
        isTrackingReceiverRegistered = false
    }

    private fun Intent.toTrackingStatusMap(): HashMap<String, Any?> {
        persistTrackingDebug(
            "Tracking status broadcast code=${getStringExtra(LocationTrackingForegroundService.EXTRA_STATUS_CODE)} " +
                "tracking=${getBooleanExtra(LocationTrackingForegroundService.EXTRA_IS_TRACKING, false)} " +
                "running=${getBooleanExtra(LocationTrackingForegroundService.EXTRA_SERVICE_RUNNING, false)}"
        )
        return hashMapOf(
            "statusCode" to getStringExtra(LocationTrackingForegroundService.EXTRA_STATUS_CODE),
            "statusTitle" to getStringExtra(LocationTrackingForegroundService.EXTRA_STATUS_TITLE),
            "statusMessage" to getStringExtra(LocationTrackingForegroundService.EXTRA_STATUS_MESSAGE),
            "statusAction" to getStringExtra(LocationTrackingForegroundService.EXTRA_STATUS_ACTION),
            "notificationMessage" to getStringExtra(
                LocationTrackingForegroundService.EXTRA_NOTIFICATION_MESSAGE
            ),
            "issues" to (
                getStringArrayListExtra(LocationTrackingForegroundService.EXTRA_STATUS_ISSUES)
                    ?: arrayListOf()
                ),
            "trackingEnabled" to getBooleanExtra(
                LocationTrackingForegroundService.EXTRA_IS_TRACKING,
                false
            ),
            "serviceRunning" to getBooleanExtra(
                LocationTrackingForegroundService.EXTRA_SERVICE_RUNNING,
                false
            ),
            "updatedAt" to getLongExtra(LocationTrackingForegroundService.EXTRA_UPDATED_AT, 0L)
        )
    }

    private fun openNativeTrackingSetting(action: String): Boolean {
        if (action == "open_permission_settings" || action == LocationTrackingForegroundService.ACTION_OPEN_APP_SETTINGS) {
            val permissionIntent = Intent("android.intent.action.MANAGE_APP_PERMISSIONS").apply {
                putExtra(Intent.EXTRA_PACKAGE_NAME, packageName)
                putExtra("android.intent.extra.PACKAGE_NAME", packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val openedDirectPermissions = runCatching {
                startActivity(permissionIntent)
                true
            }.getOrDefault(false)

            if (openedDirectPermissions) {
                return true
            }
        }

        val intent =
            when (action) {
                LocationTrackingForegroundService.ACTION_OPEN_LOCATION_SETTINGS ->
                    Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)

                LocationTrackingForegroundService.ACTION_OPEN_APP_SETTINGS, "open_permission_settings" ->
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null)
                    )

                LocationTrackingForegroundService.ACTION_OPEN_BATTERY_SAVER_SETTINGS ->
                    Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)

                LocationTrackingForegroundService.ACTION_OPEN_BATTERY_OPTIMIZATION_SETTINGS ->
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    } else {
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null)
                        )
                    }

                LocationTrackingForegroundService.ACTION_OPEN_WIRELESS_SETTINGS ->
                    Intent(Settings.ACTION_WIRELESS_SETTINGS)

                else ->
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null)
                    )
            }.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

        return runCatching {
            startActivity(intent)
            true
        }.getOrDefault(false)
    }
}
