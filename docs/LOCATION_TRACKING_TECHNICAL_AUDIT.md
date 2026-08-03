# Location Tracking System — Technical Audit

Date: 2026-03-20

## 1. Tracking Flow Trace (exact execution order)

This trace follows the code paths that run when a user clocks in/out, and then how background scheduling, capture, DB inserts, and sync are triggered.

### 1.1 Clock-in (Flutter UI) → which functions run

**File:** `lib/view/Screen/face_recognition_ClockIn.dart`

1. `FaceRecognitionClockInState._handleConfirm()`
   - `final clockInTime = DateTime.now().toIso8601String();`
   - calls `submitOrStoreAttendance(widget.user, clockInTime)`

2. `FaceRecognitionClockInState.submitOrStoreAttendance(EmployeeModel user, String clockInTime)`
   - computes:
     - `fallbackId = user.id ?? 'unknown'`
     - `date = clockInTime.substring(0, 10)`
   - online path:
     - calls `ApiService().getLoginStatus()`
     - on clock-in success:
       - `prefs.setString('attendance_id', attendanceId)` (only in this online-success path)
       - `await AppSettingsService().fetchTrackingIntervalFromApi()`
       - `await TrackingService().startTracking(userId: fallbackId);`
   - offline fallback:
     - `await db.insertOrUpdateAttendance(... isClockIn: true)`
     - calls `await TrackingService().startTracking(userId: fallbackId);`
     - note: offline path does **not** set `prefs.setString('attendance_id', ...)` before starting tracking.

### 1.2 Tracking start (Flutter service) → Flutter background + Android native bridge

**File:** `lib/service/Tracking Service.dart`

3. `TrackingService.startTracking({String? userId, BuildContext? context})`
   - guards daily cutoff via `_enforceDailyAutoStopIfNeeded()`
   - calls `initializeService(context: context, requestPermissions: !alreadyTracking)`
     - `service.configure(...)` sets `androidConfiguration.autoStartOnBoot: true`
     - configures `onStart: _onStart`
   - writes scheduling flags in `SharedPreferences`:
     - `_trackingEnabledKey = true`
     - `_trackingExpectedKey = true`
     - `_trackingUserIdKey = storedUserId`
   - computes:
     - `alreadyTracking = _isTracking || prefs.getBool(_trackingEnabledKey) ?? false`
     - `shouldDoImmediateCaptureAndSync = !alreadyTracking`
   - **Android branch:**
     - `final nativeRunning = await _isNativeTrackingRunning()`
     - if native is **not running**:
       - calls `_startNativeTracking(prefs)` (MethodChannel → native)
       - if `shouldDoImmediateCaptureAndSync`:
         1. `final position = await _getCurrentLocation()` (Flutter Geolocator)
         2. `_queueLocationPoint(position, force: true)` → **writes to Flutter DB**
         3. `_persistCaptureSchedule(capturedAtMillis: position.timestamp.millisecondsSinceEpoch, ...)`
         4. `_flushQueuedLocations(force: true)` → **syncs from Flutter DB**
     - if native **is already running**:
       - may call `_flushQueuedLocations(force: false)` (refreshes sync but does not force new capture)
   - then calls `await reconcileTrackingState(context: context);`

### 1.3 Native bridge startNativeTracking (Flutter → Android)

**File:** `android/app/src/main/kotlin/com/example/employee_tracking_and_attendance_app/MainActivity.kt`

4. MethodChannel handler in `configureFlutterEngine(...)`:
   - method `"startNativeTracking"`:
     - saves native config into native `SharedPreferences`:
       - `KEY_IS_TRACKING = true`
       - `KEY_API_URL`, `KEY_AUTH_TOKEN`
       - `KEY_USER_ID`
       - `KEY_ATTENDANCE_ID` = `attendanceId` provided by Flutter (can be `null` on offline clock-in)
       - scheduling interval + GPS filtering params
     - starts `LocationTrackingForegroundService` with action `ACTION_START`

### 1.4 Native scheduling + capture + timestamp generation + DB inserts

**File:** `android/app/src/main/kotlin/com/example/employee_tracking_and_attendance_app/LocationTrackingForegroundService.kt`

5. `onStartCommand(...)`
   - `ACTION_START` → `startTrackingService()`

6. `startTrackingService()`
   - calls:
     - `scheduleNextCapture(immediate = lastAcceptedLocationTimeMillis == 0L)`
     - `scheduleNextSync(immediate = true)`
     - `scheduleDailyAutoStop()`
     - `handler.post(watchdogRunnable)`

7. `scheduleNextCapture(immediate)`
   - persists `KEY_NEXT_CAPTURE_AT_MILLIS`
   - posts `captureRunnable` to `handler` after delay

8. `captureRunnable.run()`
   - calls `requestSingleFix(reason = "scheduled_capture", forceSave = true)`
   - calls `scheduleNextCapture()` again

9. `requestSingleFix(...)` → `onLocationResult(...)`
   - updates callback timestamps using `System.currentTimeMillis()`:
     - `lastLocationCallbackTimeMillis`
   - if point passes `shouldSaveLocation(location, force = forceSave)`:
     - updates acceptance timestamps using `System.currentTimeMillis()`:
       - `lastAcceptedLocationTimeMillis`
     - calls `executor.execute { insertLocation(location) }`
     - if `isSyncDue()`:
       - calls `syncPendingLocations(force = true)`

10. `insertLocation(location)`
   - **generates `captured_at` using `System.currentTimeMillis()`**
   - inserts a new row into native SQLite via `LocationDbHelper`:
     - `attendance_id = prefs.getString(KEY_ATTENDANCE_ID, null)` (can be `null`)
     - `captured_at` and `created_at` both set from wall time
     - `synced = 0`, `sync_attempts = 0`
   - updates native scheduling keys:
     - `KEY_LAST_ACCEPTED_AT_MILLIS`, `KEY_LAST_CAPTURE_AT_MILLIS`
     - `KEY_NEXT_CAPTURE_AT_MILLIS = capturedAtMillis + intervalSeconds*1000`
   - optionally triggers sync:
     - if `hasInternetConnection() && isSyncDue()`: `syncPendingLocations(force = true)`

11. Native sync flow: `syncPendingLocations(force)`
   - guarded by `syncInProgress`
   - reads native pending rows:
     - `WHERE synced = 0 ORDER BY id ASC LIMIT SYNC_BATCH_SIZE`
   - sends batch first (`locations:[...]` with `timestamp = captured_at`)
   - if batch request fails:
     - falls back to per-row sync for each payload
   - marks synced rows with `UPDATE ... SET synced = 1`
   - increments failures and stores `last_error` for failed IDs

### 1.5 Flutter background scheduler (Android due to autoStartOnBoot)

**File:** `lib/service/Tracking Service.dart`

12. `TrackingService._onStart(ServiceInstance service)`
   - called by `flutter_background_service`
   - initializes Flutter DB: `await DbService().init()`
   - sets up timers and flags:
     - `Timer? captureTimer;`
     - `Timer? syncTimer;`
     - `Timer? healthTimer = Timer.periodic(Duration(minutes: 1), ...)`
     - `var isCaptureInProgress = false;`
     - `var isSyncInProgress = false;`
   - schedules:
     - `scheduleNextCapture(immediate: true)`
     - `scheduleNextSync(immediate: true)`
     - `healthTimer` every minute can also trigger capture/sync when due

13. `captureLocation(reason)`
   - calls `Geolocator.getCurrentPosition(...)`
   - calls `_queueLocationPoint(position, force: shouldForceCapture)`
   - where `shouldForceCapture = reason == 'clock_in'`

14. `_queueLocationPoint(Position position, {bool force})`
   - **generates `captured_at` from `position.timestamp.toUtc()`**
   - writes a new row into Flutter SQLite (`employee.db`) using:
     - `DbService.insertLocationLog(...)`
   - uses additional dedupe/noise heuristics based on distance/time unless `force=true`

15. `flushQueuedLocations({bool force})` → `_flushQueuedLocations(...)`
   - reads Flutter pending rows:
     - `WHERE synced = 0 ORDER BY captured_at ASC, id ASC LIMIT 100`
   - batch send:
     - sends payload with `timestamp = location['captured_at']`
     - marks all rows synced on success
   - fallback to per-row send if batch fails
   - **scheduling and due checks** rely on SharedPreferences:
     - `_nextSyncAtMillisKey`

## 2. Scheduling Analysis (timing control points)

### 2.1 `tracking_interval_seconds` usage and timing keys

**Flutter scheduling keys**
- `_nextCaptureAtMillisKey = 'tracking_next_capture_at_millis'`
- `_nextSyncAtMillisKey = 'tracking_next_sync_at_millis'`
- Due math functions:
  - `_resolveNextDueAt(intervalSeconds, lastCompletedAtMillis, persistedNextDueAtMillis)`
  - `_isDue(intervalSeconds, lastCompletedAtMillis, persistedNextDueAtMillis)`
- Capture schedule persists via:
  - `_persistCaptureSchedule(capturedAtMillis, intervalSeconds)`
    - stores `_lastCaptureAtMillisKey` and `_nextCaptureAtMillisKey = capturedAtMillis + intervalSeconds*1000`
- Sync schedule persists via:
  - `_persistSyncSchedule(syncedAtMillis, intervalSeconds)`
    - stores `_lastSuccessfulSyncAtMillisKey` and `_nextSyncAtMillisKey = syncedAtMillis + intervalSeconds*1000`

**Native scheduling keys**
- `KEY_NEXT_CAPTURE_AT_MILLIS`
- `KEY_NEXT_SYNC_AT_MILLIS`
- `KEY_LAST_SUCCESSFUL_SYNC_AT_MILLIS`
- Due logic functions:
  - `resolveNextDueAt(...)`
  - `isSyncDue()`
- Native watchdog:
  - `WATCHDOG_INTERVAL_MS = 60_000L`
  - `WATCHDOG_STALE_THRESHOLD_MS = 90_000L`

### 2.2 Single source of truth vs multiple

There is **not a single source of truth**:
- Native engine owns capture+DB+sync for `native_location.db`
- Flutter background engine owns capture+DB+sync for `employee.db`
- Both engines run scheduling loops concurrently on Android because:
  - `initializeService()` sets `androidConfiguration.autoStartOnBoot: true`
  - native `BootReceiver` also restarts the native service when needed

### 2.3 Race conditions / simultaneous triggers

Multiple triggers can fire around the same time:
- **On clock-in first start**
  - Flutter start may force an immediate capture/sync from Flutter DB
  - native `startTrackingService()` also schedules `scheduleNextCapture(immediate = lastAcceptedLocationTimeMillis == 0L)`
  - this creates duplicates close in time
- **On boot/recovery**
  - native boot restart runs via `BootReceiver`
  - Flutter background service can also auto-start on boot (per plugin config)
- **Flutter sync overlap**
  - Flutter `_flushQueuedLocations(...)` is called by:
    - `healthTimer` loop
    - connectivity listener (`_ensureConnectivitySyncListener()`)
    - `stopTracking()` flush
  - each caller has its own `isSyncInProgress` scope only inside `_onStart`; there is no global lock across the whole app.

## 3. Duplicate Data Root Cause (exact reasons)

### 3.1 Two independent capture/storage engines on Android
- Native captures and stores in `native_location.db` via `LocationTrackingForegroundService.insertLocation()`
- Flutter captures and stores in `employee.db` via `TrackingService._queueLocationPoint()`
- Both are independently synced to the same backend endpoint.

### 3.2 No deterministic local de-duplication (no unique constraints)
- Both DB schemas insert new rows without unique constraints for a capture identity.
- Flutter DB insert uses:
  - `DbService.insertLocationLog(... capturedAt ...)` → always `db.insert(...)`
- Native DB insert uses:
  - `db.insert(...)` → always creates a new row

### 3.3 Retry/batch fallback can resend items
- Both engines do:
  - batch send first
  - fallback to per-row sends on batch failure
- If the server partially accepted the batch but the client treats the request as failed (timeouts are common), the fallback can create server-side duplicates.

### 3.4 Force-save paths increase capture volume
- Native watchdog forces capture with `forceSave = true`
- Flutter forces capture to bypass noise filters when `reason == 'clock_in'` and in certain start paths (`force: true`)
- This increases the probability of extra points in tight time windows (which become duplicates when both engines run).

### 3.5 Offline clock-in missing `attendance_id` linkage
- Offline clock-in calls `TrackingService.startTracking(userId: fallbackId)` without setting `prefs.setString('attendance_id', ...)`.
- Flutter queue uses `attendanceId: prefs.getString('attendance_id')` (likely `null`)
- Native startNativeTracking persists `KEY_ATTENDANCE_ID` from Flutter MethodChannel args (can be `null`)
- Result: backend association/idempotency may diverge from later clock-out updates.

## 4. Timestamp Consistency Check

### 4.1 Who sets `captured_at`?
- Flutter:
  - `_queueLocationPoint(...)`
  - uses `position.timestamp.toUtc()` and stores it into `captured_at`
- Native:
  - `insertLocation(location)`
  - uses `System.currentTimeMillis()` and formats into UTC ISO8601 stored into `captured_at`

### 4.2 Device time vs callback time
- Flutter `captured_at` is based on Geolocator callback time basis (`position.timestamp`)
- Native `captured_at` is based on wall clock at insert time
- These will diverge when:
  - GNSS fix is delivered late
  - OS batches location callbacks
  - the watchdog triggers a fix after stale detection

### 4.3 Alignment/rounding to schedule
- Neither engine rounds timestamps to interval boundaries.
- Both schedule due-times independently, and capture timestamps are not “snapped” to the intended schedule grid.

## 5. Offline → Online Sync Flow

### 5.1 Flutter sync flow

**File:** `lib/service/Tracking Service.dart`

1. `_flushQueuedLocations({force})`
   - due-check unless `force=true`
   - loads `pendingLocations = dbService.getPendingLocationLogs(limit: 100)`:
     - `WHERE synced = 0`
2. `_sendQueuedLocationBatchToApi(pendingLocations, apiUrl)`
   - payload uses `timestamp: location['captured_at']`
   - `deviceRecordId = 'flutter-$recordId'`
3. On batch success:
   - marks each row synced: `dbService.markLocationLogSynced(id)`
4. On batch failure:
   - per-row send
   - success marks each row synced
   - failures update `sync_attempts` and `last_error`

### 5.2 Native sync flow

**File:** `android/.../LocationTrackingForegroundService.kt`

- Similar steps:
  - read `native_location.db` pending rows
  - send batch first
  - fallback to per-row on batch failure
  - mark synced rows
  - update `sync_attempts` and `last_error` on failures

### 5.3 Can the same row be sent multiple times?
- Yes.
- Flutter has multiple independent call sites for flushing with insufficient global locking.
- Both engines can resend due to batch failure fallback and lack of idempotency keys at the client/local layer.

### 5.4 Is idempotency implemented?
- No explicit idempotency is implemented locally.
- Payload `deviceRecordId` uses different namespaces:
  - Flutter: `flutter-$recordId`
  - Native: `native-$id`
- No deterministic, shared capture identity exists across engines.

## 6. Native vs Flutter Conflict (dual tracking)

### 6.1 Are both inserting location logs?
Yes, on Android:
- Native inserts into `native_location.db` (`LocationTrackingForegroundService.insertLocation`)
- Flutter inserts into `employee.db` (`TrackingService._queueLocationPoint` → `DbService.insertLocationLog`)

### 6.2 Are both syncing?
Yes:
- Native sync uses `syncPendingLocations()` against the backend
- Flutter sync uses `_flushQueuedLocations()` against the backend

### 6.3 Are both scheduling?
Yes:
- Native: `scheduleNextCapture`, `watchdogRunnable`, `syncRunnable`, `networkCallback.onAvailable`
- Flutter: `scheduleNextCapture`, `scheduleNextSync`, `healthTimer`, connectivity listener

### Clear answer
👉 **Dual tracking can happen** (especially around boot/recovery and first clock-in start).

## 7. Distance Calculation Issue (noise filtering / accuracy / movement threshold)

### 7.1 Native filtering behavior
- Native uses `shouldSaveLocation(location, force)`
- Several filters are bypassed when `force=true`
- Native watchdog triggers `forceSave=true`, which increases noisy points.
- Distance used is `last.distanceTo(location)` for movement gating.

### 7.2 Flutter filtering behavior
- Flutter `_queueLocationPoint` filters out poor accuracy unless `force=false`
- It also performs dedupe based on:
  - distance between last stored lat/lon
  - secondsSinceLast computed from `capturedAt` (based on `position.timestamp`)
- When `force=true` (clock_in and some retries), dedupe/noise suppression can be bypassed.

### 7.3 Net effect
- Filters differ between engines (hard-coded dedupe vs native configurable heuristics).
- This explains:
  - incorrect distance totals
  - jittery trajectories
  - inconsistent capture density

## 8. Final Verdict

❌ **Current architecture is fundamentally fragile and can be fundamentally broken** for Android because it violates single-source-of-truth for capture scheduling and local queueing.

This is not a “small bug” situation:
- dual capture + dual storage + dual sync + non-deterministic timestamps + missing idempotency

However, it is **fixable with a refactor** that centralizes scheduling/capture and enforces deterministic idempotency.

## 9. Recommended Architecture (system-level redesign)

### 9.1 System-level goals
1. Single scheduler per device/session
2. Single source of truth for queued location samples
3. Deterministic capture identity for idempotent sync
4. Deterministic timestamp model tied to interval slots
5. One in-flight sync lock for the queue

### 9.2 Choose single capture authority on Android (recommended)

Pick **one**:
- **Native-only capture on Android** (recommended since you already use FusedLocationProvider + a watchdog)
  - Disable Flutter background capture on Android:
    - prevent `_onStart` scheduling capture when `Platform.isAndroid`
    - or disable/avoid `autoStartOnBoot` for Flutter background service
  - Native owns:
    - scheduling (capture + watchdog)
    - DB inserts
    - sync retries
- Flutter-only capture would require removing native inserts and adapting watchdog logic, which is higher risk here.

### 9.3 Unify the local queue

Currently you have:
- Native queue: `native_location.db/location_logs`
- Flutter queue: `employee.db/location_logs`

Keep only one queue (prefer native queue on Android if going native-only).

If Flutter still needs to trigger sync from UI/background, it should call native to:
- “sync pending samples from native DB” via MethodChannel
- or expose a sync endpoint to Flutter that uses the same queue DB.

### 9.4 Idempotent sync via deterministic `sampleId`

Introduce a deterministic capture key:
- `sampleId = hash(userId + attendanceId + scheduledSlot + roundedLat + roundedLon)`

Enforce locally:
- Add a unique constraint in SQLite:
  - `UNIQUE(sampleId)`
- Use UPSERT to avoid duplicate rows locally.

Payload:
- `deviceRecordId = sampleId` for **both** capture and resend attempts.

Sync:
- Only send records where `synced=false`.
- After success mark them synced once.

### 9.5 Deterministic interval scheduling + alignment

Maintain:
- `nextCaptureAt` persisted as epoch millis aligned to interval slots

Rules:
- On restart, do not force an immediate capture unless you are behind the slot threshold.
- Capture should produce:
  - `scheduledFor` (slot-aligned)
  - `observedAt` (actual GPS timestamp)

### 9.6 One in-flight sync lock

Flutter:
- wrap all sync flush calls behind a single mutex (e.g., `syncInProgress` stored at class scope, not per-timer)

Native:
- already has `syncInProgress`, but ensure any additional triggers do not call sync concurrently across threads without checking the same flag.

