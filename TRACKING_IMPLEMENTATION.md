## Background Location Tracking & Sync – Implementation Summary

This document describes the **current production-grade tracking stack** implemented in this project, from **Clock-In → Clock-Out**, including native services, Flutter glue, storage, sync intervals, and key scenarios.

---

## 1. High-Level Architecture

- **Android**
  - Native **foreground service**: `LocationTrackingForegroundService.kt`
  - Boot & restart: `BootReceiver.kt`
  - Flutter bridge: `MainActivity.kt` (`MethodChannel` + `EventChannel`)
- **iOS**
  - Background permissions & modes: `ios/Runner/Info.plist`
  - Background fetch enabled: `ios/Runner/AppDelegate.swift`
  - iOS is configured for background location/fetch, but the most robust, interval‑driven tracking is currently on Android.
- **Flutter**
  - Tracking facade: `lib/service/Tracking Service.dart` (`TrackingService`)
  - Local DB: `lib/service/db_service.dart` (`DbService`)
  - Main shell / lifecycle: `lib/view/init_screen.dart` (`bottomNavBar`)

---

## 2. Data & Storage

### 2.1 SQLite – Flutter (`DbService`)

Table `location_logs`:
- `id INTEGER PRIMARY KEY AUTOINCREMENT`
- `user_id TEXT NOT NULL`
- `attendance_id TEXT`
- `latitude REAL NOT NULL`
- `longitude REAL NOT NULL`
- `accuracy REAL`
- `speed REAL`
- `heading REAL`
- `altitude REAL`
- `captured_at TEXT NOT NULL` (UTC ISO8601)
- `synced INTEGER DEFAULT 0` (0 = pending, 1 = synced)
- `sync_attempts INTEGER DEFAULT 0`
- `last_error TEXT`
- `created_at TEXT NOT NULL`

Key methods:
- `insertLocationLog(...)`
- `getPendingLocationLogs(limit)`
- `markLocationLogSynced(id)`
- `updateLocationLogSyncFailure(id, error)`

### 2.2 SQLite – Android Native

`LocationDbHelper` has a native `location_logs` table with similar fields and is used by `LocationTrackingForegroundService` when running on Android.

### 2.3 Persistent Flags & Schedules

#### Flutter (`SharedPreferences`, via `TrackingService`)

- **Tracking state**
  - `is_tracking` – native/Flutter tracking currently enabled.
  - `is_tracking_expected` – user is clocked‑in and app expects tracking to be running.
  - `tracking_user_id` – current user for tracking.
  - `api_url` – base URL for location‑log API.
- **Config / intervals (from `/app-settings/all`)**
  - `tracking_interval_seconds` – main logical interval used to rate‑limit captures & syncs.
  - `tracking_request_interval_seconds`, `tracking_min_update_interval_seconds`,
    `tracking_heartbeat_interval_seconds`, `tracking_distance_filter_meters`,
    `tracking_max_accuracy_meters`, `tracking_min_movement_meters`,
    `tracking_min_speed_mps`, `tracking_max_speed_kmh`, `tracking_profile`.
- **Schedulers (rate limiting)**
  - `tracking_last_capture_at_millis`
  - `tracking_next_capture_at_millis`
  - `tracking_last_successful_sync_at_millis`
  - `tracking_next_sync_at_millis`
- **Health snapshot (for UI banners)**
  - `tracking_status_code`, `tracking_status_title`, `tracking_status_message`,
    `tracking_status_action`, `tracking_status_notification_message`,
    `tracking_status_updated_at`, `tracking_status_issues[]`

#### Android Native (`SharedPreferences`, `PREFS_NAME = "native_location_tracking"`)

- **Identity & control**
  - `KEY_IS_TRACKING`, `KEY_API_URL`, `KEY_AUTH_TOKEN`
  - `KEY_USER_ID`, `KEY_ATTENDANCE_ID`
- **Intervals**
  - `KEY_INTERVAL_SECONDS` (from Flutter / app‑settings)
  - `KEY_REQUEST_INTERVAL_SECONDS`, `KEY_MIN_UPDATE_INTERVAL_SECONDS`
  - `KEY_HEARTBEAT_INTERVAL_SECONDS`, `KEY_DISTANCE_FILTER_METERS`
  - `KEY_MAX_ACCURACY_METERS`, `KEY_MIN_MOVEMENT_METERS`, `KEY_MIN_SPEED_MPS`
  - `KEY_MAX_SPEED_KMH`, `KEY_TRACKING_PROFILE`
- **Schedulers**
  - `KEY_LAST_ACCEPTED_AT_MILLIS`
  - `KEY_LAST_CALLBACK_AT_MILLIS`
  - `KEY_LAST_CAPTURE_AT_MILLIS`
  - `KEY_NEXT_CAPTURE_AT_MILLIS`
  - `KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS`
  - `KEY_NEXT_SYNC_AT_MILLIS`
- **Status snapshot**
  - `KEY_STATUS_CODE`, `KEY_STATUS_TITLE`, `KEY_STATUS_MESSAGE`,
    `KEY_STATUS_ACTION`, `KEY_STATUS_NOTIFICATION_MESSAGE`,
    `KEY_STATUS_ISSUES`, `KEY_STATUS_UPDATED_AT`

---

## 3. Configurable Interval from `/app-settings`

File: `App_setting.dart` + `Tracking Service.dart`

The app fetches `/app-settings/all` and reads:
- `location_log_interval`
- `location_tracking_profile` / `location_log_profile`
- `location_tracking_interval_minutes`
- `location_tracking_interval_seconds`
- `location_heartbeat_interval_seconds`
- `location_request_interval_seconds`
- `location_min_update_interval_seconds`
- `location_distance_filter_meters`
- `location_max_accuracy_meters`
- `location_min_movement_meters`
- `location_min_speed_mps`
- `location_max_speed_kmh`

`TrackingService._loadTrackingSettings()`:
- Merges defaults + profile (`office` / `field` / `balanced`) + explicit API overrides.
- Computes a **final** `trackingIntervalSeconds` and related parameters.
- Persists them so:
  - Flutter background worker (`_onStart`) and
  - Android native foreground service
share one consistent configuration.

**Guarantee:** both capture and sync are rate‑limited by `trackingIntervalSeconds` so the backend is not spammed.

---

## 4. Clock-In → Clock-Out Flow (with Scenarios)

### 4.1 Clock-In Sequence (User taps “Clock In”)

1. **UI triggers** (`face_recognition_ClockIn.dart`, `Homepage.dart`):
   - Calls:
     - `await TrackingService().startTracking(userId: userId, context: context);`
2. **Permissions & service initialization**:
   - `TrackingService.startTracking`:
     - Calls `initializeService(context: context)` if not yet configured.
       - Requests:
         - Location (foreground + background).
         - Notification permission (Android 13+).
         - Battery optimization ignore (where supported).
       - Loads `/app-settings` and resolves tracking intervals.
       - Stores:
         - `tracking_interval_seconds`
         - `api_url` for `location-log`.
       - Configures `flutter_background_service` (used primarily on iOS / as fallback).
3. **Persist “tracking expected” state**:
   - Sets in `SharedPreferences`:
     - `is_tracking = true`
     - `is_tracking_expected = true`
     - `tracking_user_id = <userId>`
     - Initializes `tracking_next_capture_at_millis` and
       `tracking_next_sync_at_millis` to **now** so first run is immediate.
4. **Start Android native foreground service** (main engine):
   - `_startNativeTracking(prefs)` invokes `MethodChannel('startNativeTracking')`.
   - `MainActivity.startNativeTracking`:
     - Stores all config to `native_location_tracking` prefs (API URL, token, userId, attendanceId, intervals, profile).
     - Starts `LocationTrackingForegroundService` with `ACTION_START` using `startForegroundService`.
5. **First immediate fix (for accurate clock‑in)**:
   - Dart side:
     - Calls `_getCurrentLocation()` once.
     - Queues it via `_queueLocationPoint` into `location_logs` (Flutter DB).
     - Forces `_flushQueuedLocations(..., force: true)` ONE time to create an initial server record for the session.
6. **Reconcile state**:
   - `reconcileTrackingState(context: context)`:
     - Reads native status via `getNativeTrackingStatus`.
     - Starts native service if it should be running but is not.
     - Stops rogue native service if it is running but `is_tracking_expected = false`.

**Result after Clock-In:**
- `is_tracking = true`, `is_tracking_expected = true`.
- Android foreground service is running with non‑dismissible notification.
- Local & native schedulers are both armed based on the API-defined interval.

---

### 4.2 Background, Killed App, and Reboot Scenarios

#### A. App in Background / Recently Killed

- **Android**:
  - Foreground service continues running:
    - Periodically schedules **single high-accuracy fixes** via `requestSingleFix`.
    - Stores each accepted fix into native `location_logs` (offline-first).
    - Uses persistent timestamps:
      - `KEY_LAST_CAPTURE_AT_MILLIS`, `KEY_NEXT_CAPTURE_AT_MILLIS`,
      - `KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS`, `KEY_NEXT_SYNC_AT_MILLIS`.
  - **Watchdog** (`WATCHDOG_INTERVAL_MS = 60s`):
    - If no callback / capture by the expected time → forces a single fix and (if due) a sync.
  - **Workmanager watchdog** (Dart, via `init_screen.dart` + `callbackDispatcher`):
    - Periodic task `trackingServiceWatchdog` calls:
      - `TrackingService().checkAndRestartTrackingService()`.
    - If `is_tracking_expected = true` but native service is not running:
      - Reinitializes tracking and restarts native foreground service.

#### B. Device Reboot

- `BootReceiver` is registered for:
  - `BOOT_COMPLETED`, `LOCKED_BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `QUICKBOOT_POWERON`, and custom `RESTART`.
- On reboot:
  - Checks `KEY_IS_TRACKING` in native prefs:
    - If `true`, starts `LocationTrackingForegroundService` with `ACTION_START`.
  - Flutter side on next launch:
    - `bottomNavBar.initState`:
      - Calls:
        - `initializeService`
        - `autoRecoverTracking`
        - `reconcileTrackingState`
      - This ensures Flutter UI and native service agree on tracking state and intervals.

#### C. App Force-Stopped by System (Android OEM)

- If the process is killed but not force-stopped (normal kill / memory pressure):
  - Foreground service is restarted thanks to `START_STICKY` and `scheduleServiceRestart` in `onTaskRemoved` / `onDestroy`.
- If explicitly **force-stopped** by the user in system settings:
  - Android prevents automatic restart (system limitation).
  - On next app launch:
    - `autoRecoverTracking` and `reconcileTrackingState` will re‑start tracking if:
      - `is_tracking_expected = true`, and
      - Permissions and services are available.

---

### 4.3 Capture & Storage Behavior

#### Flutter worker (`_onStart`)

- Uses `Geolocator.getCurrentPosition` for **one-shot** captures.
- Each accepted position:
  - Is validated (basic accuracy and plausibility checks).
  - Is stored in `location_logs` via `insertLocationLog`.
  - Updates:
    - `tracking_last_capture_at_millis`
    - `tracking_next_capture_at_millis = last + interval`.
  - Triggers a sync **only** if the sync window is due.

#### Android native foreground service

- Uses `FusedLocationProviderClient` for high‑accuracy GPS.
- `shouldSaveLocation` filters:
  - Very poor accuracy.
  - Implausible speed (teleports).
  - Extremely small movements when user is effectively still.
- Accepted fix:
  - Inserted into native `location_logs` (offline-first).
  - Updates:
    - `KEY_LAST_ACCEPTED_AT_MILLIS`
    - `KEY_LAST_CAPTURE_AT_MILLIS`
    - `KEY_NEXT_CAPTURE_AT_MILLIS = last + interval`.
  - If internet is available **and** sync is due, triggers `syncPendingLocations(force = true)`.

---

### 4.4 Sync Logic & Rate Limiting

#### Flutter-side sync (`_flushQueuedLocations`)

- Will **not** sync unless:
  - `force = true`, OR
  - `_isDue(intervalSeconds: trackingInterval, lastCompletedAtMillis, persistedNextDueAtMillis)` is `true`.
- When due **and** network available:
  1. Fetches up to `_syncBatchSize` pending rows from `location_logs`.
  2. Sends them in one **batch** call:
     - Payload: `{ "locations": [ { deviceRecordId, userId, attendanceId, lat, lon, timestamp, accuracy }, ... ] }`
  3. If batch fails, falls back to single‑row uploads.
  4. Marks rows as synced or increments `sync_attempts` + `last_error`.
  5. Persists:
     - `tracking_last_successful_sync_at_millis`
     - `tracking_next_sync_at_millis = last + interval`.

#### Native Android sync (`syncPendingLocations(force = false)`)

- Same constraints:
  - Returns immediately if `syncInProgress` or, when not `force`, if `isSyncDue()` is false.
  - Skips when there is no validated internet (`hasInternetConnection()`).
- When due:
  1. Loads up to `SYNC_BATCH_SIZE` unsynced rows.
  2. Builds a `locations[]` JSON payload with `deviceRecordId = "native-<id>"`.
  3. Posts the batch with `Bearer` auth.
  4. On success:
     - `synced = 1`, `last_error = NULL` for all rows.
     - Updates `KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS` and `KEY_NEXT_SYNC_AT_MILLIS`.
  5. On batch failure:
     - Falls back to per‑row upload.
     - Marks successful ones as synced, failed ones with incremented `sync_attempts` and error string.
     - If all succeeded, still updates last/next sync timestamps.

**Key guarantee:** both layers follow the **same interval schedule**, so the server receives points at or slower than the configured frequency, even if:
- Device is oscillating online/offline.
- Multiple recovery/watchdog mechanisms fire.

---

### 4.5 Scenario Handling During Tracking

#### Auto-stop at 10:00 PM

- Tracking now has a hard daily cutoff at **10:00 PM device local time**.
- If the user forgets to clock out:
  - **New captures stop** at 10:00 PM.
  - **Further sync attempts stop** at 10:00 PM.
  - Tracking state is cleared so watchdog / reboot recovery does **not** restart tracking again later that night or the next morning.
- Manual clock-out still performs the normal final sync flow. The **10:00 PM auto-stop** is intended only as a safety cutoff.

#### A. Device Offline (No Internet)

- **Capture**:
  - Continues as normal; every accepted fix is stored in local `location_logs` (Flutter and/or native).
- **Sync**:
  - Both Flutter and native sync paths check connectivity first.
  - If offline:
    - No API calls are attempted.
    - Sync windows are effectively skipped until connectivity returns.
- **UI**:
  - Native `buildTrackingStatusSnapshot()` adds `ISSUE_NO_INTERNET`:
    - Status message: “No internet connection. Points are being stored locally and will sync when connectivity returns.”
  - This is broadcast via `EventChannel` and displayed as a banner in `init_screen.dart`.

#### B. Connectivity Returns After Offline Period

- Network callback (Android) and `connectivity_plus` listener (Flutter) both:
  - Trigger a sync attempt when connectivity transitions to online.
  - Respect the stored `next_sync_at_millis` to avoid over‑syncing if the last sync was very recent.

#### C. GPS Disabled / Permission Revoked / Battery Saver / Battery Optimization

- Native `buildTrackingStatusSnapshot()` inspects:
  - Location enabled state.
  - Runtime permissions (foreground + background).
  - Power saver mode.
  - Battery optimization status.
- It builds a **top issue** with:
  - Code (e.g. `location_off`, `permission_revoked`, `battery_saver_on`, `battery_optimization_on`).
  - Human‑readable message and notification text.
  - Action identifier (e.g. `open_location_settings`, `open_app_settings`, etc.).
- `MainActivity` converts broadcasts into event maps for Flutter.
- Flutter `TrackingService` maps them into `TrackingHealthState`, and `init_screen.dart` shows a **MaterialBanner** with:
  - Current problem message.
  - “Open Settings” button → `openTrackingIssueSettings` → native settings page.
  - “Refresh” button → `reconcileTrackingState`.

#### D. Watchdog Recovery

- Android:
  - If no GPS callback for `WATCHDOG_STALE_THRESHOLD_MS` (~90 s) or capture is overdue:
    - Forces `requestSingleFix(reason = "watchdog", forceSave = true)`.
    - Schedules next capture and, if due, a sync.
    - Publishes `ISSUE_WATCHDOG_RECOVERY` with message:
      - “No recent GPS updates were received. The watchdog is restarting location requests automatically.”

#### E. API Failure

- Flutter & native both:
  - Never delete unsynced rows.
  - Store error details in `last_error` and increment `sync_attempts`.
  - Try again on the next scheduled sync window or when forced (Clock-Out, manual recovery, connectivity change).

---

### 4.6 Clock-Out Sequence (User taps “Clock Out”)

1. **UI triggers**:
   - `await TrackingService().stopTracking();`
2. **Persist “tracking stopped” state**:
   - Dart:
     - `is_tracking = false`
     - `is_tracking_expected = false`
     - Clears:
       - `tracking_next_capture_at_millis`
       - `tracking_next_sync_at_millis`
3. **Final sync flush**:
   - Calls `_flushQueuedLocations(..., force: true)` on Flutter side.
4. **Stop native Android service**:
   - Via MethodChannel call `stopNativeTracking`:
     - Native:
       - `KEY_IS_TRACKING = false`
       - Cancels capture & sync callbacks, watchdog, location updates.
       - Publishes a `STATUS_STOPPED` snapshot (“Location tracking stopped after clock-out.”).
       - Stops foreground notification and service.
5. **UI update**:
   - `TrackingHealthState.stopped()` is propagated to `trackingHealth` ValueNotifier.
   - Banner disappears; status indicators can show “Stopped”.

**Result after Clock-Out:**
- No new locations are captured.
- Any remaining pending points are synced if network is available.
- Both Flutter and native components agree that tracking is off.

---

## 5. What Is Implemented vs. Left

### Implemented

- Android:
  - Foreground service with:
    - Non-dismissible notification.
    - Sticky & reboot recovery.
    - Watchdog-based restart of location requests.
  - Offline‑first storage and **interval‑driven** batch sync.
  - Rich scenario detection (no GPS, permission revoked, battery saver/optimization, no internet, stale callbacks).
- Flutter:
  - Clean service facade (`TrackingService`) with:
    - Initialization and permission management.
    - Clock-In / Clock-Out API (`startTracking`, `stopTracking`).
    - Auto-recovery & reconciliation with native state.
    - Interval‑aware capture and sync scheduler with persisted timestamps.
  - SQLite storage for locations with sync status & error tracking.
  - Health state propagation via `TrackingHealthState` and UI banners in `init_screen.dart`.
- iOS:
  - Background fetch & location modes configured in `Info.plist`.
  - Background fetch interval enabled in `AppDelegate`.

### Still To Do (If You Want Full Parity)

- Implement an **iOS-native** significant‑location / background‑location service comparable to Android’s foreground service, using:
  - `CLLocationManager` with `allowsBackgroundLocationUpdates`.
  - Proper handling of terminated/killed states within iOS constraints.
- Optional:
  - Dedicated in-app “Tracking Debug” screen to show:
    - Last/next capture & sync timestamps.
    - Pending row count.
    - Last error message.
    - Current native status snapshot.

---

This document should give you a complete picture of how the tracking and syncing system behaves from **Clock-In to Clock-Out**, including how it handles offline use, app kills, reboots, and configuration from the `/app-settings` API. You can cross-check the described flow against the code paths in the referenced files to verify the implementation. 

