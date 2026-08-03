package com.example.attendance_app

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * Native Android foreground tracking engine that survives background execution, task removal,
 * and device reboot until the user explicitly clocks out or Android force-stops the app.
 */
class LocationTrackingForegroundService : Service() {

    private lateinit var fusedLocationClient: FusedLocationProviderClient
    private lateinit var locationCallback: LocationCallback
    private lateinit var dbHelper: LocationDbHelper
    private lateinit var prefs: android.content.SharedPreferences
    private lateinit var notificationManager: NotificationManager
    private lateinit var connectivityManager: ConnectivityManager
    private lateinit var executor: ExecutorService
    private val handler = Handler(Looper.getMainLooper())

    private var lastLocation: Location? = null
    private var trackingIntervalSeconds: Int = DEFAULT_INTERVAL_SECONDS
    private var requestIntervalSeconds: Int = 30
    private var minUpdateIntervalSeconds: Int = 15
    private var heartbeatIntervalSeconds: Int = DEFAULT_INTERVAL_SECONDS
    private var distanceFilterMeters: Float = 20f
    private var maxAccuracyMeters: Float = 150f
    private var minMovementMeters: Float = MIN_MOVEMENT_METERS
    private var minSpeedMps: Float = MIN_SPEED_MPS
    private var maxSpeedKmh: Float = MAX_PLAUSIBLE_SPEED_KMH
    private var trackingProfile: String = "balanced"
    private var lastAcceptedLocationTimeMillis: Long = 0L
    private var lastLocationCallbackTimeMillis: Long = 0L
    private var stopRequested = false
    private var lastStatusSignature: String? = null
    private var networkCallbackRegistered = false
    private var captureInProgress = false
    @Volatile
    private var lastSyncTriggerAtMillis: Long = 0L

    private fun debugLog(message: String) {
        Log.d(TAG, message)
        appendPersistedDebugLog(this, "NATIVE", message)
    }

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            if (!isTrackingEnabled()) {
                return
            }
            executor.execute {
                if (isSyncDue()) {
                    requestSyncIfEligible(source = "network")
                }
            }
            handler.post { checkSystemState(forceBroadcast = true) }
        }

        override fun onLost(network: Network) {
            handler.post { checkSystemState(forceBroadcast = true) }
        }
    }

    private val syncRunnable = object : Runnable {
        override fun run() {
            if (!isTrackingEnabled()) {
                return
            }
            if (handleDailyAutoStopIfNeeded()) {
                return
            }
            executor.execute { requestSyncIfEligible(source = "schedule") }
        }
    }

    private val captureRunnable = object : Runnable {
        override fun run() {
            if (!isTrackingEnabled()) {
                return
            }
            if (handleDailyAutoStopIfNeeded()) {
                return
            }
            val scheduledSlotMillis = resolveScheduledCaptureSlotMillis()
            prefs.edit()
                .putLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, scheduledSlotMillis)
                .apply()
            requestSingleFix(
                reason = "scheduled_capture",
                forceSave = true,
                scheduledSlotMillis = scheduledSlotMillis
            )
            scheduleNextCapture()
        }
    }

    private val autoStopRunnable = object : Runnable {
        override fun run() {
            handleDailyAutoStopIfNeeded()
        }
    }

    private val watchdogRunnable = object : Runnable {
        override fun run() {
            if (!isTrackingEnabled()) {
                return
            }
            if (handleDailyAutoStopIfNeeded()) {
                return
            }
            checkSystemState(forceBroadcast = false)
            restartLocationPipelineIfStale()
            handler.postDelayed(this, WATCHDOG_INTERVAL_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        fusedLocationClient = LocationServices.getFusedLocationProviderClient(this)
        dbHelper = LocationDbHelper(this)
        prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        notificationManager = getSystemService(NotificationManager::class.java)
        connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        executor = Executors.newSingleThreadExecutor()
        loadTrackingConfig()
        createNotificationChannel()
        registerNetworkCallback()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        debugLog("onStartCommand action=${intent?.action ?: ACTION_START}")
        when (intent?.action ?: ACTION_START) {
            ACTION_STOP -> stopTrackingService()
            ACTION_SYNC -> {
                val source = intent?.getStringExtra(EXTRA_SYNC_SOURCE) ?: "manual"
                executor.execute { syncPendingLocations(force = true, source = source) }
            }
            ACTION_START -> {
                if (isTrackingEnabled()) {
                    startTrackingService()
                } else {
                    stopSelf()
                }
            }
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (isTrackingEnabled()) {
            scheduleServiceRestart("task_removed", RESTART_DELAY_MS)
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        handler.removeCallbacks(syncRunnable)
        handler.removeCallbacks(captureRunnable)
        handler.removeCallbacks(watchdogRunnable)
        handler.removeCallbacks(autoStopRunnable)
        stopLocationUpdates()
        unregisterNetworkCallback()
        executor.shutdownNow()
        isServiceRunning = false
        super.onDestroy()

        if (!stopRequested && isTrackingEnabled()) {
            scheduleServiceRestart("service_destroyed", RESTART_DELAY_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startTrackingService() {
        if (handleDailyAutoStopIfNeeded()) {
            return
        }
        debugLog(
            "startTrackingService interval=${trackingIntervalSeconds}s profile=$trackingProfile " +
                "nextAutoStopInMs=${millisUntilDailyAutoStop()}"
        )
        stopRequested = false
        isServiceRunning = true
        loadTrackingConfig()
        handler.removeCallbacks(syncRunnable)
        handler.removeCallbacks(captureRunnable)
        handler.removeCallbacks(watchdogRunnable)
        handler.removeCallbacks(autoStopRunnable)
        stopLocationUpdates()

        val startTimeMillis = getOrCreateTrackingStartTimeMillis()
        val hasCapturedCurrentSession =
            prefs.getLong(KEY_LAST_CAPTURE_AT_MILLIS, 0L) >= startTimeMillis

        val status = buildTrackingStatusSnapshot()
        startForegroundWithNotification(status)
        publishStatus(status, force = true)
        if (prefs.getLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, 0L) > 0L) {
            handler.post(captureRunnable)
        } else {
            scheduleNextCapture(immediate = !hasCapturedCurrentSession)
        }
        scheduleNextSync(reason = "service_start")
        if (!hasCapturedCurrentSession) {
            forceImmediateSync(reason = "clock_in")
        }
        scheduleDailyAutoStop()
        handler.post(watchdogRunnable)
    }

    private fun stopTrackingService(autoStopped: Boolean = false) {
        stopRequested = true
        val stoppedMessage =
            if (autoStopped) {
                "Location tracking stopped automatically at 10:00 PM."
            } else {
                "Location tracking stopped after clock-out."
            }
        debugLog("stopTrackingService autoStopped=$autoStopped message=$stoppedMessage")
        clearTrackingState(this, stoppedMessage)
        isServiceRunning = false
        handler.removeCallbacks(syncRunnable)
        handler.removeCallbacks(captureRunnable)
        handler.removeCallbacks(watchdogRunnable)
        handler.removeCallbacks(autoStopRunnable)
        stopLocationUpdates()
        publishStatus(
            TrackingStatusSnapshot(
                code = STATUS_STOPPED,
                title = "Tracking stopped",
                message = stoppedMessage,
                action = ACTION_NONE,
                issues = emptyList(),
                notificationMessage = stoppedMessage
            ),
            force = true
        )
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun isTrackingEnabled(): Boolean = prefs.getBoolean(KEY_IS_TRACKING, false)

    private fun updateTrackingFlag(isTracking: Boolean) {
        prefs.edit()
            .putBoolean(KEY_IS_TRACKING, isTracking)
            .apply()
    }

    private fun loadTrackingConfig() {
        trackingIntervalSeconds =
            prefs.getInt(KEY_INTERVAL_SECONDS, DEFAULT_INTERVAL_SECONDS).coerceIn(30, 3600)
        requestIntervalSeconds = prefs.getInt(KEY_REQUEST_INTERVAL_SECONDS, 30).coerceIn(10, 600)
        minUpdateIntervalSeconds =
            prefs.getInt(KEY_MIN_UPDATE_INTERVAL_SECONDS, requestIntervalSeconds / 2)
                .coerceIn(5, requestIntervalSeconds)
        heartbeatIntervalSeconds =
            prefs.getInt(KEY_HEARTBEAT_INTERVAL_SECONDS, DEFAULT_INTERVAL_SECONDS)
                .coerceIn(30, 1800)
        distanceFilterMeters =
            prefs.getInt(KEY_DISTANCE_FILTER_METERS, 20).coerceIn(5, 100).toFloat()
        maxAccuracyMeters =
            prefs.getFloat(KEY_MAX_ACCURACY_METERS, 150f).coerceIn(50f, 1000f)
        minMovementMeters =
            prefs.getFloat(KEY_MIN_MOVEMENT_METERS, MIN_MOVEMENT_METERS).coerceIn(3f, 50f)
        minSpeedMps =
            prefs.getFloat(KEY_MIN_SPEED_MPS, MIN_SPEED_MPS).coerceIn(0.1f, 5f)
        maxSpeedKmh =
            prefs.getFloat(KEY_MAX_SPEED_KMH, MAX_PLAUSIBLE_SPEED_KMH).coerceIn(60f, 300f)
        trackingProfile = prefs.getString(KEY_TRACKING_PROFILE, "balanced") ?: "balanced"
        lastAcceptedLocationTimeMillis =
            prefs.getLong(KEY_LAST_ACCEPTED_AT_MILLIS, 0L)
        lastLocationCallbackTimeMillis =
            prefs.getLong(KEY_LAST_CALLBACK_AT_MILLIS, 0L)
    }

    private fun resolveNextDueAt(
        intervalSeconds: Int,
        lastCompletedAtMillis: Long,
        persistedNextDueAtMillis: Long
    ): Long {
        if (persistedNextDueAtMillis > 0L) {
            return persistedNextDueAtMillis
        }
        if (lastCompletedAtMillis > 0L) {
            return lastCompletedAtMillis + (intervalSeconds * 1000L)
        }
        return System.currentTimeMillis() + (intervalSeconds * 1000L)
    }

    private fun getOrCreateTrackingStartTimeMillis(): Long {
        val persistedStartTimeMillis = prefs.getLong(KEY_TRACKING_START_TIME_MILLIS, 0L)
        if (persistedStartTimeMillis > 0L) {
            return persistedStartTimeMillis
        }

        val now = System.currentTimeMillis()
        prefs.edit().putLong(KEY_TRACKING_START_TIME_MILLIS, now).apply()
        return now
    }

    private fun computeNextSlotFromStart(startTimeMillis: Long, intervalSeconds: Int): Long {
        val intervalMs = intervalSeconds * 1000L
        val now = System.currentTimeMillis()

        val elapsed = now - startTimeMillis
        val intervalsPassed = (elapsed / intervalMs) + 1

        return startTimeMillis + (intervalsPassed * intervalMs)
    }

    private fun resolveScheduledCaptureSlotMillis(): Long {
        val activeSlotMillis = prefs.getLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, 0L)
        if (activeSlotMillis > 0L) {
            return activeSlotMillis
        }

        val persistedNextSlotMillis = prefs.getLong(KEY_NEXT_CAPTURE_AT_MILLIS, 0L)
        return if (persistedNextSlotMillis > 0L) {
            persistedNextSlotMillis
        } else {
            val startTimeMillis = getOrCreateTrackingStartTimeMillis()
            val lastCapturedSlotMillis = prefs.getLong(KEY_LAST_CAPTURE_AT_MILLIS, 0L)
            if (lastCapturedSlotMillis < startTimeMillis) {
                startTimeMillis
            } else {
                computeNextSlotFromStart(startTimeMillis, trackingIntervalSeconds)
            }
        }
    }

    private fun handleDailyAutoStopIfNeeded(): Boolean {
        if (!shouldAutoStopNow()) {
            return false
        }
        debugLog("Daily auto-stop cutoff reached; stopping native tracking")
        stopTrackingService(autoStopped = true)
        return true
    }

    private fun scheduleDailyAutoStop() {
        handler.removeCallbacks(autoStopRunnable)
        if (!isTrackingEnabled()) {
            return
        }
        val delayMs = millisUntilDailyAutoStop()
        debugLog("Scheduled daily auto-stop in ${delayMs}ms")
        handler.postDelayed(autoStopRunnable, delayMs)
    }

    private fun scheduleNextCapture(immediate: Boolean = false) {
        handler.removeCallbacks(captureRunnable)
        if (!isTrackingEnabled()) {
            return
        }

        val now = System.currentTimeMillis()
        val startTime = prefs.getLong(KEY_TRACKING_START_TIME_MILLIS, now).takeIf { it > 0L } ?: now
        val activeSlotMillis = prefs.getLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, 0L)
        val persistedNextSlotMillis = prefs.getLong(KEY_NEXT_CAPTURE_AT_MILLIS, 0L)
        val hasCapturedCurrentSession =
            prefs.getLong(KEY_LAST_CAPTURE_AT_MILLIS, 0L) >= startTime
        val nextSlot =
            when {
                activeSlotMillis > 0L -> computeNextSlotFromStart(startTime, trackingIntervalSeconds)
                immediate && !hasCapturedCurrentSession -> startTime
                persistedNextSlotMillis > 0L -> persistedNextSlotMillis
                !hasCapturedCurrentSession -> startTime
                else -> computeNextSlotFromStart(startTime, trackingIntervalSeconds)
            }

        prefs.edit().putLong(KEY_NEXT_CAPTURE_AT_MILLIS, nextSlot).apply()
        handler.postDelayed(captureRunnable, (nextSlot - now).coerceAtLeast(0L))
    }

    private fun scheduleNextSync(
        reason: String = "unknown",
        nextDueAtMillis: Long? = null
    ) {
        handler.removeCallbacks(syncRunnable)
        if (!isTrackingEnabled()) {
            return
        }

        val now = System.currentTimeMillis()
        val resolvedNextDueAt = nextDueAtMillis ?: getConfiguredNextSyncAtMillis()
        val normalizedNextDueAt =
            if (nextDueAtMillis == null && resolvedNextDueAt <= now) {
                now + syncIntervalMillis()
            } else {
                resolvedNextDueAt
            }
        val delayMs = (normalizedNextDueAt - now).coerceAtLeast(MIN_SYNC_HANDLER_DELAY_MS)

        prefs.edit().putLong(KEY_NEXT_SYNC_AT_MILLIS, normalizedNextDueAt).apply()
        debugLog(
            "[SYNC] SCHEDULE - reason=$reason next=${formatIso8601(normalizedNextDueAt)} delayMs=$delayMs"
        )
        handler.postDelayed(syncRunnable, delayMs)
    }

    private fun syncIntervalMillis(): Long = trackingIntervalSeconds * 1000L

    private fun getConfiguredNextSyncAtMillis(): Long =
        resolveNextDueAt(
            intervalSeconds = trackingIntervalSeconds,
            lastCompletedAtMillis = prefs.getLong(KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS, 0L),
            persistedNextDueAtMillis = prefs.getLong(KEY_NEXT_SYNC_AT_MILLIS, 0L)
        )

    private fun isSyncDue(): Boolean = System.currentTimeMillis() >= getConfiguredNextSyncAtMillis()

    @Synchronized
    private fun reserveNextSyncTriggerAt(nowMillis: Long): Long {
        val earliestAllowedAt = lastSyncTriggerAtMillis + MIN_SYNC_TRIGGER_GAP_MS
        if (lastSyncTriggerAtMillis > 0L && nowMillis < earliestAllowedAt) {
            return earliestAllowedAt
        }
        lastSyncTriggerAtMillis = nowMillis
        return 0L
    }

    private fun requestSyncIfEligible(source: String, force: Boolean = false) {
        val now = System.currentTimeMillis()
        val nextDueAt = getConfiguredNextSyncAtMillis()
        val pendingCount = getPendingLocationCount()

        if (pendingCount == 0) {
            debugLog("[SYNC] TRIGGER SKIP - source=$source pending=0 next=${formatIso8601(nextDueAt)}")
            scheduleNextSync(reason = "$source:no_pending")
            return
        }

        if (!force && now < nextDueAt) {
            debugLog(
                "[SYNC] TRIGGER SKIP - source=$source due=false next=${formatIso8601(nextDueAt)} " +
                    "delayMs=${nextDueAt - now}"
            )
            scheduleNextSync(reason = "$source:not_due", nextDueAtMillis = nextDueAt)
            return
        }

        val debouncedUntil = reserveNextSyncTriggerAt(now)
        if (!force && debouncedUntil > 0L) {
            val retryAt = maxOf(nextDueAt, debouncedUntil)
            debugLog(
                "[SYNC] TRIGGER SKIP - source=$source debouncedUntil=${formatIso8601(retryAt)} " +
                    "pending=$pendingCount"
            )
            scheduleNextSync(reason = "$source:debounced", nextDueAtMillis = retryAt)
            return
        }

        debugLog(
            "[SYNC] TRIGGER - source=$source pending=$pendingCount force=$force " +
                "next=${formatIso8601(nextDueAt)}"
        )
        executor.execute { syncPendingLocations(force = force, source = source) }
    }

    private fun forceImmediateSync(reason: String) {
        handler.removeCallbacks(syncRunnable)

        if (!hasInternetConnection()) {
            debugLog("[SYNC] FORCE SKIPPED - no internet reason=$reason")
            scheduleNextSync(
                reason = "force_reset",
                nextDueAtMillis = System.currentTimeMillis() + syncIntervalMillis()
            )
            publishStatus(buildTrackingStatusSnapshot(), force = false)
            return
        }

        debugLog("[SYNC] FORCE START - reason=$reason")
        executor.execute {
            try {
                syncPendingLocations(force = true, source = reason)
            } finally {
                handler.post {
                    scheduleNextSync(
                        reason = "force_reset",
                        nextDueAtMillis = System.currentTimeMillis() + syncIntervalMillis()
                    )
                }
            }
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Tracking Service",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Persistent location tracking status"
            setShowBadge(false)
        }
        notificationManager.createNotificationChannel(channel)
    }

    private fun startForegroundWithNotification(status: TrackingStatusSnapshot) {
        val notification = buildNotification(status)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            )
        } else {
            @Suppress("DEPRECATION")
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(status: TrackingStatusSnapshot): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent =
            if (launchIntent != null) {
                PendingIntent.getActivity(
                    this,
                    0,
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            } else {
                null
            }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Location Tracking Active")
            .setContentText(status.notificationMessage)
            .setStyle(NotificationCompat.BigTextStyle().bigText(status.message))
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentIntent(pendingIntent)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    private fun updateNotification(status: TrackingStatusSnapshot) {
        notificationManager.notify(NOTIFICATION_ID, buildNotification(status))
    }

    private fun startLocationUpdates() {
        requestSingleFix(reason = "pipeline_start", forceSave = false)
    }

    private fun requestSingleFix(
        reason: String = "single_fix",
        forceSave: Boolean = true,
        scheduledSlotMillis: Long? = null
    ) {
        if (captureInProgress) {
            return
        }
        if (handleDailyAutoStopIfNeeded()) {
            return
        }
        if (!hasLocationPermission()) {
            publishStatus(buildTrackingStatusSnapshot(), force = true)
            return
        }

        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
            .setMaxUpdates(1)
            .setWaitForAccurateLocation(true)
            .build()

        try {
            captureInProgress = true
            fusedLocationClient.requestLocationUpdates(
                request,
                object : LocationCallback() {
                    override fun onLocationResult(result: LocationResult) {
                        lastLocationCallbackTimeMillis = System.currentTimeMillis()
                        prefs.edit()
                            .putLong(KEY_LAST_CALLBACK_AT_MILLIS, lastLocationCallbackTimeMillis)
                            .apply()

                        result.lastLocation?.let { location ->
                            if (shouldSaveLocation(location, force = forceSave)) {
                                lastLocation = location
                                val acceptedAtMillis = System.currentTimeMillis()
                                lastAcceptedLocationTimeMillis = acceptedAtMillis
                                prefs.edit()
                                    .putLong(KEY_LAST_ACCEPTED_AT_MILLIS, acceptedAtMillis)
                                    .apply()
                                executor.execute {
                                    insertLocation(
                                        location = location,
                                        scheduledSlotMillis =
                                            scheduledSlotMillis ?: acceptedAtMillis
                                    )
                                }
                            }
                        }
                        fusedLocationClient.removeLocationUpdates(this)
                        captureInProgress = false
                        checkSystemState(forceBroadcast = false)
                        updateNotification(
                            buildTrackingStatusSnapshot().copy(
                                notificationMessage =
                                    "Last fix ${formatShortTime(System.currentTimeMillis())} | every ${describeInterval(trackingIntervalSeconds)}"
                            )
                        )
                    }
                },
                Looper.getMainLooper()
            )
        } catch (securityException: SecurityException) {
            Log.e(TAG, "Unable to request single location fix", securityException)
            captureInProgress = false
        } catch (exception: Exception) {
            Log.e(TAG, "Unable to request scheduled location fix ($reason)", exception)
            captureInProgress = false
        }
    }

    private fun stopLocationUpdates() {
        if (::locationCallback.isInitialized) {
            fusedLocationClient.removeLocationUpdates(locationCallback)
        }
    }

    private fun registerNetworkCallback() {
        if (networkCallbackRegistered) {
            return
        }
        runCatching {
            connectivityManager.registerDefaultNetworkCallback(networkCallback)
            networkCallbackRegistered = true
        }.onFailure {
            Log.w(TAG, "Unable to register network callback", it)
        }
    }

    private fun unregisterNetworkCallback() {
        if (!networkCallbackRegistered) {
            return
        }
        runCatching {
            connectivityManager.unregisterNetworkCallback(networkCallback)
        }
        networkCallbackRegistered = false
    }

    private fun restartLocationPipelineIfStale() {
        val now = System.currentTimeMillis()
        val activeSlotMillis = prefs.getLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, 0L)
        val nextSlotMillis = prefs.getLong(KEY_NEXT_CAPTURE_AT_MILLIS, 0L)
        val missedSlotMillis =
            when {
                activeSlotMillis > 0L -> activeSlotMillis
                nextSlotMillis > 0L && nextSlotMillis <= now -> nextSlotMillis
                else -> 0L
            }

        if (missedSlotMillis == 0L) {
            return
        }

        if (
            activeSlotMillis > 0L &&
            lastLocationCallbackTimeMillis > 0L &&
            now - lastLocationCallbackTimeMillis < WATCHDOG_STALE_THRESHOLD_MS
        ) {
            return
        }

        Log.w(TAG, "Watchdog forcing scheduled single fix for slot=${formatIso8601(missedSlotMillis)}")
        prefs.edit()
            .putLong(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS, missedSlotMillis)
            .apply()
        stopLocationUpdates()
        captureInProgress = false
        requestSingleFix(
            reason = "watchdog",
            forceSave = true,
            scheduledSlotMillis = missedSlotMillis
        )
        scheduleNextCapture()
        publishStatus(buildTrackingStatusSnapshot(), force = true)
    }

    private fun shouldSaveLocation(location: Location, force: Boolean = false): Boolean {
        if (!force && !location.hasAccuracy()) {
            return false
        }

        val last = lastLocation ?: return true
        val distance = last.distanceTo(location)
        val elapsedSeconds = ((location.time - last.time).coerceAtLeast(1000L) / 1000.0)
        val derivedSpeedMps = distance / elapsedSeconds
        val candidateSpeedMps =
            when {
                location.hasSpeed() && location.speed > 0f -> location.speed.toDouble()
                else -> derivedSpeedMps.toDouble()
            }
        val candidateSpeedKmh = candidateSpeedMps * 3.6
        val headingChange = calculateHeadingChange(last, location)
        val moving =
            candidateSpeedMps >= minSpeedMps || distance >= minMovementMeters || headingChange >= 18f
        val lowAccuracy = location.hasAccuracy() && location.accuracy > maxAccuracyMeters

        if (!force && candidateSpeedKmh > maxSpeedKmh) {
            Log.w(TAG, "Discarding implausible teleport: speed=$candidateSpeedKmh km/h")
            return false
        }

        if (!force && lowAccuracy && !moving) {
            return false
        }

        if (!force &&
            distance < minMovementMeters &&
            candidateSpeedMps < minSpeedMps &&
            headingChange < 12f
        ) {
            return false
        }

        if (!force &&
            distance < distanceFilterMeters / 2f &&
            candidateSpeedMps < minSpeedMps &&
            headingChange < 20f
        ) {
            return false
        }

        return true
    }

    private fun calculateHeadingChange(previous: Location, current: Location): Float {
        if (!previous.hasBearing() || !current.hasBearing()) {
            return 0f
        }

        val diff = abs(previous.bearing - current.bearing)
        return if (diff > 180f) 360f - diff else diff
    }

    private fun insertLocation(location: Location, scheduledSlotMillis: Long) {
        val userId = prefs.getString(KEY_USER_ID, null) ?: return
        val scheduledFor = formatIso8601(scheduledSlotMillis)
        val capturedAtMillis = System.currentTimeMillis()
        val capturedAt = formatIso8601(capturedAtMillis)

        val db = dbHelper.writableDatabase
        var insertedId = -1L
        var duplicateSlot = false

        try {
            duplicateSlot = hasExistingLocationForSlot(db, scheduledFor)
            if (!duplicateSlot) {
                insertedId = db.insert(
                    LocationDbHelper.TABLE_LOCATION_LOGS,
                    null,
                    ContentValues().apply {
                        put("user_id", userId)
                        put("attendance_id", prefs.getString(KEY_ATTENDANCE_ID, null))
                        put("latitude", location.latitude)
                        put("longitude", location.longitude)
                        put("accuracy", location.accuracy.toDouble())
                        put("speed", location.speed.toDouble())
                        if (location.hasBearing()) {
                            put("heading", location.bearing.toDouble())
                        } else {
                            putNull("heading")
                        }
                        if (location.hasAltitude()) {
                            put("altitude", location.altitude)
                        } else {
                            putNull("altitude")
                        }
                        put("scheduled_for", scheduledFor)
                        put("captured_at", capturedAt)
                        put("created_at", capturedAt)
                        put("synced", 0)
                        put("sync_status", 0)
                        put("sync_attempts", 0)
                    }
                )
            }
        } finally {
            db.close()
        }

        lastAcceptedLocationTimeMillis = capturedAtMillis
        prefs.edit()
            .putLong(KEY_LAST_ACCEPTED_AT_MILLIS, capturedAtMillis)
            .putLong(KEY_LAST_CAPTURE_AT_MILLIS, scheduledSlotMillis)
            .remove(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS)
            .apply()

        publishStatus(buildTrackingStatusSnapshot(), force = false)
        if (duplicateSlot) {
            debugLog("Skipped duplicate capture for slot=$scheduledFor")
            return
        }
        if (insertedId > 0L && isFirstUnsyncedRecord()) {
            forceImmediateSync(reason = "first_capture")
        }
    }

    private fun hasExistingLocationForSlot(
        db: android.database.sqlite.SQLiteDatabase,
        scheduledFor: String
    ): Boolean {
        val cursor =
            db.rawQuery(
                """
                    SELECT COUNT(*) FROM ${LocationDbHelper.TABLE_LOCATION_LOGS}
                    WHERE scheduled_for = ?
                """.trimIndent(),
                arrayOf(scheduledFor)
            )

        cursor.use {
            return it.moveToFirst() && it.getInt(0) > 0
        }
    }

    private fun syncPendingLocations(force: Boolean = false, source: String = "unknown") {
        if (!syncInProgress.compareAndSet(false, true)) {
            debugLog("[SYNC] SKIP - source=$source already_in_progress=true")
            return
        }

        val unresolvedLockedIds = mutableListOf<Long>()

        try {
            if (handleDailyAutoStopIfNeeded()) {
                return
            }

            val apiUrl = prefs.getString(KEY_API_URL, null) ?: return
            val authToken = prefs.getString(KEY_AUTH_TOKEN, null) ?: return
            if (!force && !isSyncDue()) {
                debugLog(
                    "[SYNC] SKIP - source=$source due=false next=${formatIso8601(getConfiguredNextSyncAtMillis())}"
                )
                scheduleNextSync(
                    reason = "$source:not_due",
                    nextDueAtMillis = getConfiguredNextSyncAtMillis()
                )
                return
            }

            if (!hasInternetConnection()) {
                debugLog("[SYNC] SKIP - source=$source internet=false")
                scheduleNextSync(
                    reason = "$source:offline",
                    nextDueAtMillis = System.currentTimeMillis() + MIN_SYNC_TRIGGER_GAP_MS
                )
                publishStatus(buildTrackingStatusSnapshot(), force = false)
                return
            }

            debugLog("[SYNC] START - source=$source time=${formatIso8601(System.currentTimeMillis())}")

            unresolvedLockedIds += lockPendingLocationIds(limit = SYNC_BATCH_SIZE)
            debugLog("[SYNC] LOCKED ROWS = ${unresolvedLockedIds.size}")
            if (unresolvedLockedIds.isEmpty()) {
                scheduleNextSync(reason = "$source:no_pending")
                return
            }

            val lockedRows = getLockedLocationRows(unresolvedLockedIds)
            if (lockedRows.isEmpty()) {
                releaseLockedLocationsForRetry(
                    ids = unresolvedLockedIds,
                    error = "Locked rows missing at ${formatIso8601(System.currentTimeMillis())}"
                )
                unresolvedLockedIds.clear()
                scheduleNextSync(reason = "$source:missing_locked_rows")
                return
            }

            val batchPayload = JSONObject().apply {
                put("locations", JSONArray().apply { lockedRows.forEach { put(it.payload) } })
            }

            logSyncPayload(lockedRows)
            val batchResult = sendJsonToApi(apiUrl, authToken, batchPayload.toString())
            if (batchResult.isSuccess) {
                if (isDebugSyncLoggingEnabled()) {
                    Log.d(TAG, "[SYNC DEBUG] API RESPONSE: ${batchResult.responseBody ?: ""}")
                }
                markLocationsSynced(unresolvedLockedIds)
                unresolvedLockedIds.clear()
                val syncedAt = System.currentTimeMillis()
                prefs.edit()
                    .putLong(KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS, syncedAt)
                    .putLong(KEY_NEXT_SYNC_AT_MILLIS, syncedAt + syncIntervalMillis())
                    .apply()
                debugLog("[SYNC] SUCCESS count=${lockedRows.size}")
                scheduleNextSync(reason = "$source:success")
                return
            }

            val syncedIds = mutableListOf<Long>()
            for (row in lockedRows) {
                logSyncPayload(listOf(row))
                val singleResult = sendJsonToApi(apiUrl, authToken, row.payload.toString())
                if (singleResult.isSuccess) {
                    if (isDebugSyncLoggingEnabled()) {
                        Log.d(TAG, "[SYNC DEBUG] API RESPONSE: ${singleResult.responseBody ?: ""}")
                    }
                    syncedIds.add(row.id)
                    markLocationsSynced(listOf(row.id))
                } else {
                    markSyncFailure(
                        ids = listOf(row.id),
                        error = singleResult.errorMessage
                            ?: "Upload failed at ${formatIso8601(System.currentTimeMillis())}"
                    )
                }
                unresolvedLockedIds.remove(row.id)
            }

            if (lockedRows.size == syncedIds.size && syncedIds.isNotEmpty()) {
                val syncedAt = System.currentTimeMillis()
                prefs.edit()
                    .putLong(KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS, syncedAt)
                    .putLong(KEY_NEXT_SYNC_AT_MILLIS, syncedAt + syncIntervalMillis())
                    .apply()
            }

            if (syncedIds.isNotEmpty()) {
                debugLog("[SYNC] SUCCESS count=${syncedIds.size}")
            }
            scheduleNextSync(reason = "$source:complete")
        } catch (exception: Exception) {
            if (unresolvedLockedIds.isNotEmpty()) {
                releaseLockedLocationsForRetry(
                    ids = unresolvedLockedIds,
                    error = exception.message ?: "Unexpected sync failure"
                )
                unresolvedLockedIds.clear()
            }
            Log.e(TAG, "Unexpected sync failure", exception)
            scheduleNextSync(
                reason = "$source:exception",
                nextDueAtMillis = System.currentTimeMillis() + MIN_SYNC_TRIGGER_GAP_MS
            )
        } finally {
            syncInProgress.set(false)
        }
    }

    private fun getPendingLocationCount(): Int {
        val db = dbHelper.readableDatabase
        try {
            val cursor =
                db.rawQuery(
                    """
                        SELECT COUNT(*) FROM ${LocationDbHelper.TABLE_LOCATION_LOGS}
                        WHERE sync_status = 0
                    """.trimIndent(),
                    null
                )

            cursor.use {
                return if (it.moveToFirst()) it.getInt(0) else 0
            }
        } finally {
            db.close()
        }
    }

    private fun isFirstUnsyncedRecord(): Boolean {
        val db = dbHelper.readableDatabase
        try {
            val cursor =
                db.rawQuery(
                    """
                        SELECT COUNT(*) FROM ${LocationDbHelper.TABLE_LOCATION_LOGS}
                        WHERE sync_status != 1
                    """.trimIndent(),
                    null
                )

            cursor.use {
                return it.moveToFirst() && it.getInt(0) == 1
            }
        } finally {
            db.close()
        }
    }

    private fun lockPendingLocationIds(limit: Int): List<Long> {
        val db = dbHelper.writableDatabase
        val lockedIds = mutableListOf<Long>()

        try {
            db.beginTransaction()
            val cursor = db.rawQuery(
                """
                    SELECT id FROM ${LocationDbHelper.TABLE_LOCATION_LOGS}
                    WHERE sync_status = 0
                    ORDER BY scheduled_for ASC, id ASC
                    LIMIT $limit
                """.trimIndent(),
                null
            )

            cursor.use {
                while (it.moveToNext()) {
                    lockedIds.add(it.getLong(it.getColumnIndexOrThrow("id")))
                }
            }

            if (lockedIds.isNotEmpty()) {
                val placeholders = buildSqlPlaceholders(lockedIds.size)
                db.execSQL(
                    """
                        UPDATE ${LocationDbHelper.TABLE_LOCATION_LOGS}
                        SET sync_status = 2
                        WHERE id IN ($placeholders)
                    """.trimIndent(),
                    lockedIds.map { it.toString() }.toTypedArray()
                )
            }

            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
            db.close()
        }

        return lockedIds
    }

    private fun getLockedLocationRows(ids: List<Long>): List<LockedLocationRow> {
        if (ids.isEmpty()) {
            return emptyList()
        }

        val db = dbHelper.readableDatabase
        val rows = mutableListOf<LockedLocationRow>()
        val placeholders = buildSqlPlaceholders(ids.size)
        val cursor =
            db.rawQuery(
                """
                    SELECT id, user_id, attendance_id, latitude, longitude, accuracy, speed, heading,
                           altitude, scheduled_for, captured_at
                    FROM ${LocationDbHelper.TABLE_LOCATION_LOGS}
                    WHERE id IN ($placeholders)
                    ORDER BY scheduled_for ASC, id ASC
                """.trimIndent(),
                ids.map { it.toString() }.toTypedArray()
            )

        cursor.use {
            while (it.moveToNext()) {
                rows.add(
                    LockedLocationRow(
                        id = it.getLong(it.getColumnIndexOrThrow("id")),
                        payload =
                            JSONObject().apply {
                                put("latitude", it.getDouble(it.getColumnIndexOrThrow("latitude")))
                                put("longitude", it.getDouble(it.getColumnIndexOrThrow("longitude")))
                                putNullableDouble("accuracy", it, "accuracy")
                                put("userId", it.getString(it.getColumnIndexOrThrow("user_id")))
                                put("loggedAt", resolveLoggedAt(it))
                            }
                    )
                )
            }
        }
        db.close()
        return rows
    }

    private fun JSONObject.putNullableDouble(
        key: String,
        cursor: android.database.Cursor,
        columnName: String
    ) {
        val columnIndex = cursor.getColumnIndexOrThrow(columnName)
        if (cursor.isNull(columnIndex)) {
            put(key, JSONObject.NULL)
        } else {
            put(key, cursor.getDouble(columnIndex))
        }
    }

    private fun resolveLoggedAt(cursor: android.database.Cursor): String {
        val scheduledFor =
            cursor.getString(cursor.getColumnIndexOrThrow("scheduled_for"))
        val capturedAt =
            cursor.getString(cursor.getColumnIndexOrThrow("captured_at"))

        return formatLoggedAt(scheduledFor)
            ?: formatLoggedAt(capturedAt)
            ?: formatDateWithOffset(Date())
    }

    private fun formatLoggedAt(rawValue: String?): String? {
        if (rawValue.isNullOrBlank()) {
            return null
        }

        val parsedDate =
            parseUtcDate(rawValue)
                ?: run {
                    Log.w(TAG, "Unable to parse loggedAt value: $rawValue")
                    return null
                }

        return formatDateWithOffset(parsedDate)
    }

    private fun parseUtcDate(rawValue: String): Date? {
        val patterns =
            listOf(
                "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
                "yyyy-MM-dd'T'HH:mm:ss'Z'",
                "yyyy-MM-dd'T'HH:mm:ss.SSS",
                "yyyy-MM-dd'T'HH:mm:ss"
            )

        for (pattern in patterns) {
            val parsedDate =
                runCatching {
                    SimpleDateFormat(pattern, Locale.US).apply {
                        timeZone = TimeZone.getTimeZone("UTC")
                        isLenient = false
                    }.parse(rawValue)
                }.getOrNull()

            if (parsedDate != null) {
                return parsedDate
            }
        }

        return null
    }

    private fun formatDateWithOffset(date: Date): String {
        val localTimeZone = TimeZone.getDefault()
        val localDateTime =
            SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).apply {
                timeZone = localTimeZone
            }.format(date)
        val totalOffsetMinutes = abs(localTimeZone.getOffset(date.time) / 60000)
        val sign = if (localTimeZone.getOffset(date.time) >= 0) "+" else "-"
        val hours = totalOffsetMinutes / 60
        val minutes = totalOffsetMinutes % 60

        return String.format(
            Locale.US,
            "%s%s%02d:%02d",
            localDateTime,
            sign,
            hours,
            minutes
        )
    }

    private fun markLocationsSynced(ids: List<Long>) {
        if (ids.isEmpty()) {
            return
        }

        val db = dbHelper.writableDatabase
        try {
            db.execSQL(
                """
                    UPDATE ${LocationDbHelper.TABLE_LOCATION_LOGS}
                    SET sync_status = 1, synced = 1, last_error = NULL
                    WHERE id IN (${buildSqlPlaceholders(ids.size)})
                """.trimIndent(),
                ids.map { it.toString() }.toTypedArray()
            )
        } finally {
            db.close()
        }
    }

    private fun markSyncFailure(ids: List<Long>, error: String) {
        if (ids.isEmpty()) {
            return
        }

        val db = dbHelper.writableDatabase
        try {
            val args = mutableListOf<Any>(error)
            args.addAll(ids.map { it.toString() })
            db.execSQL(
                """
                    UPDATE ${LocationDbHelper.TABLE_LOCATION_LOGS}
                    SET sync_status = 0,
                        synced = 0,
                        sync_attempts = sync_attempts + 1,
                        last_error = ?
                    WHERE id IN (${buildSqlPlaceholders(ids.size)})
                """.trimIndent(),
                args.toTypedArray()
            )
        } finally {
            db.close()
        }
    }

    private fun releaseLockedLocationsForRetry(ids: List<Long>, error: String) {
        markSyncFailure(ids = ids, error = error)
    }

    private fun buildSqlPlaceholders(count: Int): String = List(count) { "?" }.joinToString(", ")

    private fun isDebugSyncLoggingEnabled(): Boolean =
        (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    private fun logSyncPayload(rows: List<LockedLocationRow>) {
        if (!isDebugSyncLoggingEnabled() || rows.isEmpty()) {
            return
        }

        Log.d(
            TAG,
            """
            [SYNC DEBUG] Sending payload:
            count=${rows.size}
            payload=${JSONArray(rows.map { it.payload }).toString(2)}
            """.trimIndent()
        )

        for (row in rows) {
            val p = row.payload
            Log.d(
                TAG,
                """
                [SYNC ROW]
                id=${row.id}
                loggedAt=${p.getString("loggedAt")}
                lat=${p.getDouble("latitude")}
                lng=${p.getDouble("longitude")}
                """.trimIndent()
            )
        }
    }

    private fun sendJsonToApi(apiUrl: String, authToken: String, body: String): ApiUploadResult {
        return try {
            val url = URL(apiUrl)
            val conn = url.openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Authorization", "Bearer $authToken")
            conn.setRequestProperty("Content-Type", "application/json")
            conn.doOutput = true
            conn.connectTimeout = 15_000
            conn.readTimeout = 15_000

            OutputStreamWriter(conn.outputStream).use { writer ->
                writer.write(body)
                writer.flush()
            }

            val code = conn.responseCode
            val responseBody =
                runCatching {
                    val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                    stream?.bufferedReader()?.use { it.readText() }.orEmpty()
                }.getOrDefault("")
            conn.disconnect()
            if (code in 200..299) {
                ApiUploadResult(isSuccess = true, responseBody = responseBody)
            } else {
                ApiUploadResult(
                    isSuccess = false,
                    errorMessage = "HTTP $code",
                    responseBody = responseBody
                )
            }
        } catch (exception: Exception) {
            Log.e(TAG, "Sync failed", exception)
            ApiUploadResult(
                isSuccess = false,
                errorMessage = exception.message ?: "Unknown sync error",
                responseBody = null
            )
        }
    }

    private fun checkSystemState(forceBroadcast: Boolean) {
        publishStatus(buildTrackingStatusSnapshot(), force = forceBroadcast)
    }

    private fun buildTrackingStatusSnapshot(): TrackingStatusSnapshot {
        if (!isTrackingEnabled()) {
            return TrackingStatusSnapshot(
                code = STATUS_STOPPED,
                title = "Tracking stopped",
                message = "Location tracking is not active.",
                action = ACTION_NONE,
                issues = emptyList(),
                notificationMessage = "Location tracking stopped"
            )
        }

        val issues = mutableListOf<TrackingIssue>()

        if (!hasLocationPermission()) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_PERMISSION_REVOKED,
                    title = "Permission revoked",
                    message = "Location permission was revoked. Open app settings and allow location all the time.",
                    action = ACTION_OPEN_APP_SETTINGS,
                    notificationMessage = "Permission revoked - enable location access"
                )
            )
        }

        if (!isLocationEnabled()) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_LOCATION_OFF,
                    title = "Location OFF",
                    message = "Device location is off. Enable GPS to keep attendance tracking active.",
                    action = ACTION_OPEN_LOCATION_SETTINGS,
                    notificationMessage = "Location OFF - enable GPS"
                )
            )
        }

        if (isBatterySaverOn()) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_BATTERY_SAVER_ON,
                    title = "Battery saver ON",
                    message = "Battery saver can pause high accuracy GPS. Turn it off for reliable tracking.",
                    action = ACTION_OPEN_BATTERY_SAVER_SETTINGS,
                    notificationMessage = "Battery Saver ON - tracking may stop"
                )
            )
        }

        if (isBatteryOptimizationEnabled()) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_BATTERY_OPTIMIZATION_ON,
                    title = "Battery optimization ON",
                    message = "Battery optimization is enabled. Disable it so OEM power managers do not kill tracking.",
                    action = ACTION_OPEN_BATTERY_OPTIMIZATION_SETTINGS,
                    notificationMessage = "Battery optimization ON - disable for reliability"
                )
            )
        }

        val batteryLevel = getBatteryLevel()
        if (batteryLevel in 0..LOW_BATTERY_THRESHOLD) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_LOW_BATTERY,
                    title = "Low battery",
                    message = "Battery is below $LOW_BATTERY_THRESHOLD%. Charge the device to avoid tracking interruptions.",
                    action = ACTION_NONE,
                    notificationMessage = "Low battery - tracking may be affected"
                )
            )
        }

        if (!hasInternetConnection()) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_NO_INTERNET,
                    title = "No internet",
                    message = "No internet connection. Points are being stored locally and will sync when connectivity returns.",
                    action = ACTION_OPEN_WIRELESS_SETTINGS,
                    notificationMessage = "No internet - storing points offline"
                )
            )
        }

        val now = System.currentTimeMillis()
        if (lastLocationCallbackTimeMillis > 0L &&
            now - lastLocationCallbackTimeMillis >= WATCHDOG_STALE_THRESHOLD_MS
        ) {
            issues.add(
                TrackingIssue(
                    code = ISSUE_WATCHDOG_RECOVERY,
                    title = "Recovering GPS updates",
                    message = "No recent GPS updates were received. The watchdog is restarting location requests automatically.",
                    action = ACTION_NONE,
                    notificationMessage = "Recovering GPS updates automatically"
                )
            )
        }

        val topIssue = issues.firstOrNull()
        return if (topIssue != null) {
            TrackingStatusSnapshot(
                code = topIssue.code,
                title = topIssue.title,
                message = topIssue.message,
                action = topIssue.action,
                issues = issues.map { it.code },
                notificationMessage = topIssue.notificationMessage
            )
        } else {
            TrackingStatusSnapshot(
                code = STATUS_ACTIVE,
                title = "Tracking active",
                message =
                    "High accuracy location tracking is active. Captures and sync batches follow the configured ${describeInterval(trackingIntervalSeconds)} interval.",
                action = ACTION_NONE,
                issues = emptyList(),
                notificationMessage =
                    "Tracking active - every ${describeInterval(trackingIntervalSeconds)}"
            )
        }
    }

    private fun publishStatus(status: TrackingStatusSnapshot, force: Boolean) {
        persistStatus(status)
        updateNotification(status)

        val signature =
            listOf(
                status.code,
                status.message,
                status.action,
                status.issues.joinToString(","),
                status.notificationMessage
            ).joinToString("|")

        if (!force && signature == lastStatusSignature) {
            return
        }

        lastStatusSignature = signature
        val broadcastIntent = Intent(ACTION_STATUS_BROADCAST).apply {
            setPackage(packageName)
            putExtra(EXTRA_STATUS_CODE, status.code)
            putExtra(EXTRA_STATUS_TITLE, status.title)
            putExtra(EXTRA_STATUS_MESSAGE, status.message)
            putExtra(EXTRA_STATUS_ACTION, status.action)
            putExtra(EXTRA_NOTIFICATION_MESSAGE, status.notificationMessage)
            putExtra(EXTRA_IS_TRACKING, isTrackingEnabled())
            putExtra(EXTRA_SERVICE_RUNNING, isServiceRunning)
            putExtra(EXTRA_UPDATED_AT, System.currentTimeMillis())
            putStringArrayListExtra(EXTRA_STATUS_ISSUES, ArrayList(status.issues))
        }
        sendBroadcast(broadcastIntent)
    }

    private fun persistStatus(status: TrackingStatusSnapshot) {
        prefs.edit()
            .putString(KEY_STATUS_CODE, status.code)
            .putString(KEY_STATUS_TITLE, status.title)
            .putString(KEY_STATUS_MESSAGE, status.message)
            .putString(KEY_STATUS_ACTION, status.action)
            .putString(KEY_STATUS_NOTIFICATION_MESSAGE, status.notificationMessage)
            .putString(KEY_STATUS_ISSUES, status.issues.joinToString("|"))
            .putLong(KEY_STATUS_UPDATED_AT, System.currentTimeMillis())
            .apply()
    }

    private fun hasLocationPermission(): Boolean {
        val fineLocationGranted =
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED
        val coarseLocationGranted =
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED

        if (!fineLocationGranted && !coarseLocationGranted) {
            return false
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val backgroundGranted =
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.ACCESS_BACKGROUND_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
            if (!backgroundGranted) {
                return false
            }
        }

        return true
    }

    private fun isLocationEnabled(): Boolean {
        val locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            locationManager.isLocationEnabled
        } else {
            locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }
    }

    private fun isBatterySaverOn(): Boolean {
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        return powerManager.isPowerSaveMode
    }

    private fun isBatteryOptimizationEnabled(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return false
        }
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        return !powerManager.isIgnoringBatteryOptimizations(packageName)
    }

    private fun getBatteryLevel(): Int {
        val batteryManager = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        return batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
    }

    private fun hasInternetConnection(): Boolean {
        val connectivityManager =
            getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val activeNetwork = connectivityManager.activeNetwork ?: return false
        val capabilities =
            connectivityManager.getNetworkCapabilities(activeNetwork) ?: return false

        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    private fun scheduleServiceRestart(reason: String, delayMs: Long) {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val restartIntent = Intent(this, BootReceiver::class.java).apply {
            action = ACTION_RESTART
            setPackage(packageName)
            putExtra(EXTRA_RESTART_REASON, reason)
        }
        val pendingIntent =
            PendingIntent.getBroadcast(
                this,
                RESTART_REQUEST_CODE,
                restartIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

        val triggerAtMillis = System.currentTimeMillis() + delayMs
        alarmManager.setAndAllowWhileIdle(
            AlarmManager.RTC_WAKEUP,
            triggerAtMillis,
            pendingIntent
        )
    }

    private fun formatIso8601(timeMillis: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date(timeMillis))
    }

    private fun formatShortTime(timeMillis: Long): String {
        val sdf = SimpleDateFormat("HH:mm:ss", Locale.US)
        return sdf.format(Date(timeMillis))
    }

    private fun describeInterval(seconds: Int): String =
        if (seconds % 60 == 0) {
            "${seconds / 60} min"
        } else {
            "$seconds sec"
        }

    private data class TrackingIssue(
        val code: String,
        val title: String,
        val message: String,
        val action: String,
        val notificationMessage: String
    )

    private data class LockedLocationRow(
        val id: Long,
        val payload: JSONObject
    )

    private data class ApiUploadResult(
        val isSuccess: Boolean,
        val errorMessage: String? = null,
        val responseBody: String? = null
    )

    data class TrackingStatusSnapshot(
        val code: String,
        val title: String,
        val message: String,
        val action: String,
        val issues: List<String>,
        val notificationMessage: String
    )

    companion object {
        private const val TAG = "NativeLocationTracking"
        private const val CHANNEL_ID = "tracking_channel"

        const val PREFS_NAME = "native_location_tracking"
        const val KEY_IS_TRACKING = "is_tracking"
        const val KEY_API_URL = "api_url"
        const val KEY_AUTH_TOKEN = "auth_token"
        const val KEY_USER_ID = "user_id"
        const val KEY_ATTENDANCE_ID = "attendance_id"
        const val KEY_INTERVAL_SECONDS = "interval_seconds"
        const val KEY_REQUEST_INTERVAL_SECONDS = "request_interval_seconds"
        const val KEY_MIN_UPDATE_INTERVAL_SECONDS = "min_update_interval_seconds"
        const val KEY_HEARTBEAT_INTERVAL_SECONDS = "heartbeat_interval_seconds"
        const val KEY_DISTANCE_FILTER_METERS = "distance_filter_meters"
        const val KEY_MAX_ACCURACY_METERS = "max_accuracy_meters"
        const val KEY_MIN_MOVEMENT_METERS = "min_movement_meters"
        const val KEY_MIN_SPEED_MPS = "min_speed_mps"
        const val KEY_MAX_SPEED_KMH = "max_speed_kmh"
        const val KEY_TRACKING_PROFILE = "tracking_profile"
        const val KEY_LAST_ACCEPTED_AT_MILLIS = "last_accepted_at_millis"
        const val KEY_LAST_CALLBACK_AT_MILLIS = "last_callback_at_millis"
        const val KEY_LAST_CAPTURE_AT_MILLIS = "last_capture_at_millis"
        const val KEY_TRACKING_START_TIME_MILLIS = "tracking_start_time_millis"
        const val KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS = "active_capture_slot_at_millis"
        const val KEY_NEXT_CAPTURE_AT_MILLIS = "next_capture_at_millis"
        const val KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS = "last_successful_sync_at_millis"
        const val KEY_NEXT_SYNC_AT_MILLIS = "next_sync_at_millis"
        const val KEY_STATUS_CODE = "tracking_status_code"
        const val KEY_STATUS_TITLE = "tracking_status_title"
        const val KEY_STATUS_MESSAGE = "tracking_status_message"
        const val KEY_STATUS_ACTION = "tracking_status_action"
        const val KEY_STATUS_NOTIFICATION_MESSAGE = "tracking_status_notification_message"
        const val KEY_STATUS_ISSUES = "tracking_status_issues"
        const val KEY_STATUS_UPDATED_AT = "tracking_status_updated_at"

        const val ACTION_START = "com.example.attendance_app.location.START"
        const val ACTION_STOP = "com.example.attendance_app.location.STOP"
        const val ACTION_SYNC = "com.example.attendance_app.location.SYNC"
        const val ACTION_RESTART = "com.example.attendance_app.location.RESTART"
        const val ACTION_STATUS_BROADCAST = "com.example.attendance_app.location.STATUS"

        const val EXTRA_STATUS_CODE = "status_code"
        const val EXTRA_STATUS_TITLE = "status_title"
        const val EXTRA_STATUS_MESSAGE = "status_message"
        const val EXTRA_STATUS_ACTION = "status_action"
        const val EXTRA_NOTIFICATION_MESSAGE = "notification_message"
        const val EXTRA_STATUS_ISSUES = "status_issues"
        const val EXTRA_IS_TRACKING = "is_tracking"
        const val EXTRA_SERVICE_RUNNING = "service_running"
        const val EXTRA_UPDATED_AT = "updated_at"
        const val EXTRA_RESTART_REASON = "restart_reason"
        const val EXTRA_SYNC_SOURCE = "sync_source"

        const val ACTION_NONE = "none"
        const val ACTION_OPEN_LOCATION_SETTINGS = "open_location_settings"
        const val ACTION_OPEN_APP_SETTINGS = "open_app_settings"
        const val ACTION_OPEN_BATTERY_SAVER_SETTINGS = "open_battery_saver_settings"
        const val ACTION_OPEN_BATTERY_OPTIMIZATION_SETTINGS =
            "open_battery_optimization_settings"
        const val ACTION_OPEN_WIRELESS_SETTINGS = "open_wireless_settings"

        const val STATUS_ACTIVE = "tracking_active"
        const val STATUS_STOPPED = "tracking_stopped"
        const val ISSUE_LOCATION_OFF = "location_off"
        const val ISSUE_PERMISSION_REVOKED = "permission_revoked"
        const val ISSUE_BATTERY_SAVER_ON = "battery_saver_on"
        const val ISSUE_BATTERY_OPTIMIZATION_ON = "battery_optimization_on"
        const val ISSUE_LOW_BATTERY = "low_battery"
        const val ISSUE_NO_INTERNET = "no_internet"
        const val ISSUE_WATCHDOG_RECOVERY = "watchdog_recovery"

        const val DEFAULT_INTERVAL_SECONDS = 300
        private const val DAILY_AUTO_STOP_HOUR = 22
        private const val DAILY_AUTO_STOP_MINUTE = 0
        private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
        private const val FLUTTER_KEY_PREFIX = "flutter."
        private const val KEY_DEBUG_LOGS = "tracking_debug_logs"
        private const val MAX_DEBUG_LOG_ENTRIES = 300
        private const val NOTIFICATION_ID = 889
        private const val RESTART_REQUEST_CODE = 9042
        private const val WATCHDOG_INTERVAL_MS = 60_000L
        private const val WATCHDOG_STALE_THRESHOLD_MS = 90_000L
        private const val RESTART_DELAY_MS = 5_000L
        private const val SYNC_BATCH_SIZE = 100
        private const val MIN_SYNC_HANDLER_DELAY_MS = 1_000L
        private const val MIN_SYNC_TRIGGER_GAP_MS = 10_000L
        private const val LOW_BATTERY_THRESHOLD = 15
        private const val MIN_MOVEMENT_METERS = 5f
        private const val MIN_SPEED_MPS = 0.5f
        private const val MAX_PLAUSIBLE_SPEED_KMH = 180f

        @Volatile
        var isServiceRunning = false
            private set

        private val syncInProgress = AtomicBoolean(false)

        fun shouldAutoStopNow(nowMillis: Long = System.currentTimeMillis()): Boolean {
            val calendar = Calendar.getInstance().apply {
                timeInMillis = nowMillis
            }
            return calendar.get(Calendar.HOUR_OF_DAY) > DAILY_AUTO_STOP_HOUR ||
                (
                    calendar.get(Calendar.HOUR_OF_DAY) == DAILY_AUTO_STOP_HOUR &&
                        calendar.get(Calendar.MINUTE) >= DAILY_AUTO_STOP_MINUTE
                    )
        }

        fun millisUntilDailyAutoStop(nowMillis: Long = System.currentTimeMillis()): Long {
            val now = Calendar.getInstance().apply {
                timeInMillis = nowMillis
            }
            val cutoff = Calendar.getInstance().apply {
                timeInMillis = nowMillis
                set(Calendar.HOUR_OF_DAY, DAILY_AUTO_STOP_HOUR)
                set(Calendar.MINUTE, DAILY_AUTO_STOP_MINUTE)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            if (!now.before(cutoff)) {
                cutoff.add(Calendar.DAY_OF_YEAR, 1)
            }
            return (cutoff.timeInMillis - nowMillis).coerceAtLeast(0L)
        }

        fun clearTrackingState(context: Context, stoppedMessage: String) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_IS_TRACKING, false)
                .remove(KEY_ACTIVE_CAPTURE_SLOT_AT_MILLIS)
                .remove(KEY_NEXT_CAPTURE_AT_MILLIS)
                .remove(KEY_TRACKING_START_TIME_MILLIS)
                .remove(KEY_NEXT_SYNC_AT_MILLIS)
                .putString(KEY_STATUS_CODE, STATUS_STOPPED)
                .putString(KEY_STATUS_TITLE, "Tracking stopped")
                .putString(KEY_STATUS_MESSAGE, stoppedMessage)
                .putString(KEY_STATUS_ACTION, ACTION_NONE)
                .putString(KEY_STATUS_NOTIFICATION_MESSAGE, stoppedMessage)
                .putString(KEY_STATUS_ISSUES, "")
                .putLong(KEY_STATUS_UPDATED_AT, System.currentTimeMillis())
                .apply()

            context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean("${FLUTTER_KEY_PREFIX}is_tracking", false)
                .putBoolean("${FLUTTER_KEY_PREFIX}is_tracking_expected", false)
                .remove("${FLUTTER_KEY_PREFIX}tracking_next_capture_at_millis")
                .remove("${FLUTTER_KEY_PREFIX}tracking_next_sync_at_millis")
                .putString("${FLUTTER_KEY_PREFIX}tracking_status_code", STATUS_STOPPED)
                .putString("${FLUTTER_KEY_PREFIX}tracking_status_title", "Tracking stopped")
                .putString("${FLUTTER_KEY_PREFIX}tracking_status_message", stoppedMessage)
                .putString("${FLUTTER_KEY_PREFIX}tracking_status_action", ACTION_NONE)
                .putString(
                    "${FLUTTER_KEY_PREFIX}tracking_status_notification_message",
                    stoppedMessage
                )
                .remove("${FLUTTER_KEY_PREFIX}tracking_status_issues")
                .putLong("${FLUTTER_KEY_PREFIX}tracking_status_updated_at", System.currentTimeMillis())
                .apply()
        }

        fun appendPersistedDebugLog(context: Context, source: String, message: String) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val existing =
                prefs.getString(KEY_DEBUG_LOGS, "")
                    ?.split('\n')
                    ?.filter { it.isNotBlank() }
                    ?.toMutableList()
                    ?: mutableListOf()
            existing.add("${formatUtcTimestamp(System.currentTimeMillis())} | $source | $message")
            if (existing.size > MAX_DEBUG_LOG_ENTRIES) {
                existing.subList(0, existing.size - MAX_DEBUG_LOG_ENTRIES).clear()
            }
            prefs.edit().putString(KEY_DEBUG_LOGS, existing.joinToString("\n")).apply()
        }

        fun getPersistedDebugLogs(context: Context): ArrayList<String> {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val logs =
                prefs.getString(KEY_DEBUG_LOGS, "")
                    ?.split('\n')
                    ?.filter { it.isNotBlank() }
                    ?: emptyList()
            return ArrayList(logs)
        }

        fun clearPersistedDebugLogs(context: Context) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .remove(KEY_DEBUG_LOGS)
                .apply()
        }

        private fun formatUtcTimestamp(timeMillis: Long): String {
            val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
            sdf.timeZone = TimeZone.getTimeZone("UTC")
            return sdf.format(Date(timeMillis))
        }

        fun getPersistedStatusSnapshot(context: Context): HashMap<String, Any?> {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val issues =
                prefs.getString(KEY_STATUS_ISSUES, "")
                    ?.split("|")
                    ?.filter { it.isNotBlank() }
                    ?: emptyList()

            return hashMapOf(
                "statusCode" to (prefs.getString(KEY_STATUS_CODE, STATUS_STOPPED) ?: STATUS_STOPPED),
                "statusTitle" to (prefs.getString(KEY_STATUS_TITLE, "Tracking stopped")
                    ?: "Tracking stopped"),
                "statusMessage" to (prefs.getString(KEY_STATUS_MESSAGE, "Location tracking is not active.")
                    ?: "Location tracking is not active."),
                "statusAction" to (prefs.getString(KEY_STATUS_ACTION, ACTION_NONE) ?: ACTION_NONE),
                "notificationMessage" to (
                    prefs.getString(KEY_STATUS_NOTIFICATION_MESSAGE, "Location tracking stopped")
                        ?: "Location tracking stopped"
                    ),
                "issues" to ArrayList(issues),
                "trackingEnabled" to prefs.getBoolean(KEY_IS_TRACKING, false),
                "serviceRunning" to isServiceRunning,
                "updatedAt" to prefs.getLong(KEY_STATUS_UPDATED_AT, 0L)
            )
        }
    }
}
