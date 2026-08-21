import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_settings/app_settings.dart';
import 'package:attendance_app/config/env_config.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:disable_battery_optimization/disable_battery_optimization.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'App_setting.dart';
import 'db_service.dart';

enum TrackingStopReason { manual, autoCutoff }

@pragma('vm:entry-point')
class TrackingService {
  static final TrackingService _instance = TrackingService._internal();
  static const int _defaultTrackingIntervalSeconds = 300;
  static const int _minimumTrackingIntervalSeconds = 30;
  static const int _dailyAutoStopHour = 22;
  static const int _dailyAutoStopMinute = 0;
  static const int _maxDebugLogEntries = 300;
  static const int _syncBatchSize = 100;
  static const double _maxAcceptedAccuracyMeters = 100;
  static const String _trackingIntervalKey = 'tracking_interval_seconds';
  static const String _requestIntervalKey = 'tracking_request_interval_seconds';
  static const String _minUpdateIntervalKey =
      'tracking_min_update_interval_seconds';
  static const String _heartbeatIntervalKey =
      'tracking_heartbeat_interval_seconds';
  static const String _distanceFilterKey = 'tracking_distance_filter_meters';
  static const String _maxAccuracyKey = 'tracking_max_accuracy_meters';
  static const String _minMovementKey = 'tracking_min_movement_meters';
  static const String _minSpeedKey = 'tracking_min_speed_mps';
  static const String _maxSpeedKey = 'tracking_max_speed_kmh';
  static const String _profileKey = 'tracking_profile';
  static const String _trackingEnabledKey = 'is_tracking';
  static const String _trackingExpectedKey = 'is_tracking_expected';
  static const String _trackingUserIdKey = 'tracking_user_id';
  static const String _apiUrlKey = 'api_url';
  static const String _lastLatitudeKey = 'tracking_last_latitude';
  static const String _lastLongitudeKey = 'tracking_last_longitude';
  static const String _lastCapturedAtKey = 'tracking_last_captured_at';
  static const String _trackingStatusCodeKey = 'tracking_status_code';
  static const String _trackingStatusTitleKey = 'tracking_status_title';
  static const String _trackingStatusMessageKey = 'tracking_status_message';
  static const String _trackingStatusActionKey = 'tracking_status_action';
  static const String _trackingNotificationMessageKey =
      'tracking_status_notification_message';
  static const String _trackingStatusUpdatedAtKey = 'tracking_status_updated_at';
  static const String _trackingStatusIssuesKey = 'tracking_status_issues';
  static const String _lastCaptureAtMillisKey = 'tracking_last_capture_at_millis';
  static const String _nextCaptureAtMillisKey = 'tracking_next_capture_at_millis';
  static const String _lastSuccessfulSyncAtMillisKey =
      'tracking_last_successful_sync_at_millis';
  static const String _nextSyncAtMillisKey = 'tracking_next_sync_at_millis';
  static const String _debugLogsKey = 'tracking_debug_logs';

  final AppSettingsService _appSettingsService = AppSettingsService();
  final DbService _dbService = DbService();

  static const MethodChannel _nativeLocationChannel =
      MethodChannel('com.example.attendance_app/native_location');
  static const EventChannel _nativeLocationEventsChannel =
      EventChannel('com.example.attendance_app/native_location_events');

  factory TrackingService() => _instance;

  TrackingService._internal();

  final service = FlutterBackgroundService();

  bool _isTracking = false;
  bool _listenersAttached = false;
  bool _serviceConfigured = false;
  StreamSubscription<dynamic>? _nativeStatusSubscription;
  StreamSubscription<dynamic>? _connectivitySubscription;
  int _trackingIntervalSeconds = _defaultTrackingIntervalSeconds;
  int _nativeRequestIntervalSeconds = 30;
  int _nativeMinUpdateIntervalSeconds = 15;
  int _nativeHeartbeatIntervalSeconds = _defaultTrackingIntervalSeconds;
  int _nativeDistanceFilterMeters = 20;
  double _nativeMaxAccuracyMeters = 150;
  double _nativeMinMovementMeters = 5;
  double _nativeMinSpeedMetersPerSecond = 0.5;
  double _nativeMaxPlausibleSpeedKmh = 180;
  String _trackingProfile = 'balanced';
  String get _apiUrl => EnvConfig.buildApiUrl("location-log");
  Timer? _foregroundTimer;
  bool _isRequestingPermissions = false;
  final ValueNotifier<TrackingHealthState> trackingHealth =
      ValueNotifier(TrackingHealthState.idle());
  static Completer<bool>? _locationSyncLockCompleter;

  static void _debugLog(String message) {
    final entry = '[TrackingDebug] $message';
    print(entry);
    unawaited(_persistDebugLog(entry));
  }

  static String _formatDebugTime(DateTime value) => value.toLocal().toIso8601String();

  static Future<void> _persistDebugLog(String message) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final logs = List<String>.from(prefs.getStringList(_debugLogsKey) ?? const <String>[]);
      logs.add('${DateTime.now().toUtc().toIso8601String()} | FLUTTER | $message');
      if (logs.length > _maxDebugLogEntries) {
        logs.removeRange(0, logs.length - _maxDebugLogEntries);
      }
      await prefs.setStringList(_debugLogsKey, logs);
    } catch (_) {
      // Keep debug persistence best-effort only.
    }
  }

  Future<List<String>> getTrackingDebugLogs() async {
    final prefs = await SharedPreferences.getInstance();
    final flutterLogs = List<String>.from(
      prefs.getStringList(_debugLogsKey) ?? const <String>[],
    );

    if (!Platform.isAndroid) {
      return flutterLogs.reversed.toList();
    }

    try {
      final dynamic result = await _nativeLocationChannel.invokeMethod<dynamic>(
        'getNativeTrackingDebugLogs',
      );
      final nativeLogs =
          result is List ? List<String>.from(result.map((dynamic item) => '$item')) : <String>[];
      final mergedLogs = <String>[...flutterLogs, ...nativeLogs]..sort();
      return mergedLogs.reversed.toList();
    } catch (e) {
      _debugLog('Failed to load native tracking debug logs: $e');
      return flutterLogs.reversed.toList();
    }
  }

  Future<void> clearTrackingDebugLogs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_debugLogsKey);

    if (Platform.isAndroid) {
      try {
        await _nativeLocationChannel.invokeMethod('clearNativeTrackingDebugLogs');
      } catch (e) {
        _debugLog('Failed to clear native tracking debug logs: $e');
      }
    }

    _debugLog('Tracking debug logs cleared');
  }

  Future<void> _loadTrackingSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final androidSdk = await _getAndroidSdkInt();
    final remoteSettings = await _appSettingsService.fetchAllSettingsFromApi();
    final resolvedSettings = _resolveTrackingSettings(
      remoteSettings ?? const <String, String>{},
      androidSdk: androidSdk,
    );

    _trackingProfile = resolvedSettings.profile;
    _trackingIntervalSeconds = resolvedSettings.trackingIntervalSeconds;
    _nativeRequestIntervalSeconds = resolvedSettings.requestIntervalSeconds;
    _nativeMinUpdateIntervalSeconds =
        resolvedSettings.minUpdateIntervalSeconds;
    _nativeHeartbeatIntervalSeconds = resolvedSettings.heartbeatIntervalSeconds;
    _nativeDistanceFilterMeters = resolvedSettings.distanceFilterMeters;
    _nativeMaxAccuracyMeters = resolvedSettings.maxAccuracyMeters;
    _nativeMinMovementMeters = resolvedSettings.minMovementMeters;
    _nativeMinSpeedMetersPerSecond = resolvedSettings.minSpeedMetersPerSecond;
    _nativeMaxPlausibleSpeedKmh = resolvedSettings.maxPlausibleSpeedKmh;

    await prefs.setInt(_trackingIntervalKey, _trackingIntervalSeconds);
    await prefs.setInt(_requestIntervalKey, _nativeRequestIntervalSeconds);
    await prefs.setInt(_minUpdateIntervalKey, _nativeMinUpdateIntervalSeconds);
    await prefs.setInt(_heartbeatIntervalKey, _nativeHeartbeatIntervalSeconds);
    await prefs.setInt(_distanceFilterKey, _nativeDistanceFilterMeters);
    await prefs.setDouble(_maxAccuracyKey, _nativeMaxAccuracyMeters);
    await prefs.setDouble(_minMovementKey, _nativeMinMovementMeters);
    await prefs.setDouble(_minSpeedKey, _nativeMinSpeedMetersPerSecond);
    await prefs.setDouble(_maxSpeedKey, _nativeMaxPlausibleSpeedKmh);
    await prefs.setString(_profileKey, _trackingProfile);
  }

  Future<int?> _getAndroidSdkInt() async {
    if (!Platform.isAndroid) {
      return null;
    }

    try {
      final androidInfo = await DeviceInfoPlugin().androidInfo;
      return androidInfo.version.sdkInt;
    } catch (e) {
      print('Failed to detect Android SDK version: $e');
      return null;
    }
  }

  _ResolvedTrackingSettings _resolveTrackingSettings(
    Map<String, String> remoteSettings, {
    required int? androidSdk,
  }) {
    final profile =
        remoteSettings['location_tracking_profile']?.trim().toLowerCase() ??
        remoteSettings['location_log_profile']?.trim().toLowerCase() ??
        'balanced';

    final isNewAndroid = (androidSdk ?? 0) >= 34;

    var requestIntervalSeconds = isNewAndroid ? 30 : 20;
    var minUpdateIntervalSeconds = isNewAndroid ? 15 : 10;
    var trackingIntervalSeconds = _defaultTrackingIntervalSeconds;
    var heartbeatIntervalSeconds = _defaultTrackingIntervalSeconds;
    var distanceFilterMeters = isNewAndroid ? 15 : 12;
    var maxAccuracyMeters = isNewAndroid ? 175.0 : 200.0;
    var minMovementMeters = 5.0;
    var minSpeedMetersPerSecond = 0.5;
    var maxPlausibleSpeedKmh = 180.0;

    switch (profile) {
      case 'office':
        requestIntervalSeconds = isNewAndroid ? 60 : 45;
        minUpdateIntervalSeconds = isNewAndroid ? 30 : 20;
        trackingIntervalSeconds = 600;
        heartbeatIntervalSeconds = 300;
        distanceFilterMeters = isNewAndroid ? 35 : 25;
        maxAccuracyMeters = 120;
        minMovementMeters = 8;
        minSpeedMetersPerSecond = 0.3;
        break;
      case 'field':
        requestIntervalSeconds = isNewAndroid ? 25 : 15;
        minUpdateIntervalSeconds = isNewAndroid ? 12 : 8;
        trackingIntervalSeconds = 300;
        heartbeatIntervalSeconds = 180;
        distanceFilterMeters = isNewAndroid ? 12 : 10;
        maxAccuracyMeters = isNewAndroid ? 180 : 220;
        minMovementMeters = 4;
        minSpeedMetersPerSecond = 0.4;
        break;
      default:
        trackingIntervalSeconds = 300;
        heartbeatIntervalSeconds = 240;
        break;
    }

    final configuredMinutes =
        _readInt(remoteSettings, 'location_log_interval') ??
        _readInt(remoteSettings, 'location_tracking_interval_minutes');
    if (configuredMinutes != null) {
      trackingIntervalSeconds = (configuredMinutes * 60).clamp(
        _minimumTrackingIntervalSeconds,
        3600,
      );
      heartbeatIntervalSeconds = trackingIntervalSeconds;
    }

    trackingIntervalSeconds =
        _readInt(remoteSettings, 'location_tracking_interval_seconds') ??
        _readInt(remoteSettings, 'location_heartbeat_interval_seconds') ??
        trackingIntervalSeconds;
    trackingIntervalSeconds = trackingIntervalSeconds.clamp(
      _minimumTrackingIntervalSeconds,
      3600,
    );

    heartbeatIntervalSeconds =
        _readInt(remoteSettings, 'location_heartbeat_interval_seconds') ??
        trackingIntervalSeconds;
    heartbeatIntervalSeconds = heartbeatIntervalSeconds.clamp(
      _minimumTrackingIntervalSeconds,
      1800,
    );

    requestIntervalSeconds =
        _readInt(remoteSettings, 'location_request_interval_seconds') ??
        requestIntervalSeconds;
    requestIntervalSeconds = requestIntervalSeconds.clamp(10, trackingIntervalSeconds);

    minUpdateIntervalSeconds =
        _readInt(remoteSettings, 'location_min_update_interval_seconds') ??
        minUpdateIntervalSeconds;
    minUpdateIntervalSeconds = minUpdateIntervalSeconds.clamp(5, requestIntervalSeconds);

    distanceFilterMeters =
        _readInt(remoteSettings, 'location_distance_filter_meters') ??
        distanceFilterMeters;
    distanceFilterMeters = distanceFilterMeters.clamp(5, 100);

    maxAccuracyMeters =
        _readDouble(remoteSettings, 'location_max_accuracy_meters') ??
        maxAccuracyMeters;
    maxAccuracyMeters = maxAccuracyMeters.clamp(50, 1000);

    minMovementMeters =
        _readDouble(remoteSettings, 'location_min_movement_meters') ??
        minMovementMeters;
    minMovementMeters = minMovementMeters.clamp(3, 50);

    minSpeedMetersPerSecond =
        _readDouble(remoteSettings, 'location_min_speed_mps') ??
        minSpeedMetersPerSecond;
    minSpeedMetersPerSecond = minSpeedMetersPerSecond.clamp(0.1, 5);

    maxPlausibleSpeedKmh =
        _readDouble(remoteSettings, 'location_max_speed_kmh') ??
        maxPlausibleSpeedKmh;
    maxPlausibleSpeedKmh = maxPlausibleSpeedKmh.clamp(60, 300);

    return _ResolvedTrackingSettings(
      profile: profile,
      trackingIntervalSeconds: trackingIntervalSeconds,
      requestIntervalSeconds: requestIntervalSeconds,
      minUpdateIntervalSeconds: minUpdateIntervalSeconds,
      heartbeatIntervalSeconds: heartbeatIntervalSeconds,
      distanceFilterMeters: distanceFilterMeters,
      maxAccuracyMeters: maxAccuracyMeters,
      minMovementMeters: minMovementMeters,
      minSpeedMetersPerSecond: minSpeedMetersPerSecond,
      maxPlausibleSpeedKmh: maxPlausibleSpeedKmh,
    );
  }

  int? _readInt(Map<String, String> settings, String key) {
    return int.tryParse(settings[key] ?? '');
  }

  double? _readDouble(Map<String, String> settings, String key) {
    return double.tryParse(settings[key] ?? '');
  }

  Future<void> _ensureNativeStatusListener() async {
    if (!Platform.isAndroid || _nativeStatusSubscription != null) {
      return;
    }

    _nativeStatusSubscription = _nativeLocationEventsChannel
        .receiveBroadcastStream()
        .listen((event) async {
          if (event is Map) {
            await _applyTrackingStatusEvent(Map<String, dynamic>.from(event));
          }
        }, onError: (Object error) {
          print('Failed to receive native tracking events: $error');
        });
  }

  Future<void> _ensureConnectivitySyncListener() async {
    if (_connectivitySubscription != null) {
      return;
    }

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      dynamic result,
    ) async {
      if (!_hasAnyConnection(result)) {
        return;
      }

      if (Platform.isAndroid) {
        _debugLog('[SYNC] SKIPPED - using native sync');
        await reconcileTrackingState();
        return;
      }

      await _flushQueuedLocations(
        dbService: _dbService,
        apiUrl: _apiUrl,
        source: 'connectivity',
      );
      if (Platform.isAndroid) {
        await reconcileTrackingState();
      }
    });
  }

  static bool _hasAnyConnection(dynamic result) {
    if (result is List<ConnectivityResult>) {
      return result.any((item) => item != ConnectivityResult.none);
    }
    if (result is List) {
      return result.any((item) => item != ConnectivityResult.none);
    }
    if (result is ConnectivityResult) {
      return result != ConnectivityResult.none;
    }
    return false;
  }

  static Future<bool> _hasInternetAccess() async {
    try {
      final dynamic result = await Connectivity().checkConnectivity();
      return _hasAnyConnection(result);
    } catch (_) {
      return false;
    }
  }

  static int _resolveNextDueAt({
    required int intervalSeconds,
    required int? lastCompletedAtMillis,
    required int? persistedNextDueAtMillis,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (persistedNextDueAtMillis != null && persistedNextDueAtMillis > 0) {
      return persistedNextDueAtMillis;
    }
    if (lastCompletedAtMillis != null && lastCompletedAtMillis > 0) {
      return lastCompletedAtMillis + (intervalSeconds * 1000);
    }
    return now;
  }

  static bool _isDue({
    required int intervalSeconds,
    required int? lastCompletedAtMillis,
    required int? persistedNextDueAtMillis,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return now >=
        _resolveNextDueAt(
          intervalSeconds: intervalSeconds,
          lastCompletedAtMillis: lastCompletedAtMillis,
          persistedNextDueAtMillis: persistedNextDueAtMillis,
        );
  }

  static Future<void> _persistCaptureSchedule({
    required SharedPreferences prefs,
    required int capturedAtMillis,
    required int intervalSeconds,
  }) async {
    await prefs.setInt(_lastCaptureAtMillisKey, capturedAtMillis);
    await prefs.setInt(
      _nextCaptureAtMillisKey,
      capturedAtMillis + (intervalSeconds * 1000),
    );
  }

  static Future<void> _persistSyncSchedule({
    required SharedPreferences prefs,
    required int syncedAtMillis,
    required int intervalSeconds,
  }) async {
    await prefs.setInt(_lastSuccessfulSyncAtMillisKey, syncedAtMillis);
    await prefs.setInt(
      _nextSyncAtMillisKey,
      syncedAtMillis + (intervalSeconds * 1000),
    );
  }

  static Future<bool> _runWithLocationSyncLock({
    required String source,
    required Future<bool> Function() action,
  }) async {
    final existingLock = _locationSyncLockCompleter;
    if (existingLock != null) {
      _debugLog('[SYNC] SKIP - source=$source already_in_progress=true');
      return existingLock.future;
    }

    final completer = Completer<bool>();
    _locationSyncLockCompleter = completer;

    try {
      final result = await action();
      if (!completer.isCompleted) {
        completer.complete(result);
      }
      return result;
    } catch (e, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(e, stackTrace);
      }
      rethrow;
    } finally {
      if (identical(_locationSyncLockCompleter, completer)) {
        _locationSyncLockCompleter = null;
      }
    }
  }

  Future<void> triggerNativeSync({String source = 'flutter_manual'}) async {
    if (!Platform.isAndroid) {
      return;
    }

    try {
      _debugLog('[SYNC] TRIGGER NATIVE - source=$source');
      await _nativeLocationChannel.invokeMethod<dynamic>(
        'triggerNativeSync',
        <String, dynamic>{'source': source},
      );
    } catch (e) {
      _debugLog('Failed to trigger native sync: $e');
    }
  }

  static bool _isPastDailyAutoStopCutoff([DateTime? now]) {
    final effectiveNow = now ?? DateTime.now();
    final cutoff = DateTime(
      effectiveNow.year,
      effectiveNow.month,
      effectiveNow.day,
      _dailyAutoStopHour,
      _dailyAutoStopMinute,
    );
    return !effectiveNow.isBefore(cutoff);
  }

  static DateTime _nextDailyAutoStopTime([DateTime? now]) {
    final effectiveNow = now ?? DateTime.now();
    final todayCutoff = DateTime(
      effectiveNow.year,
      effectiveNow.month,
      effectiveNow.day,
      _dailyAutoStopHour,
      _dailyAutoStopMinute,
    );
    if (effectiveNow.isBefore(todayCutoff)) {
      return todayCutoff;
    }
    return todayCutoff.add(const Duration(days: 1));
  }

  Future<bool> _enforceDailyAutoStopIfNeeded() async {
    if (!_isPastDailyAutoStopCutoff()) {
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    final shouldStop =
        _isTracking ||
        (prefs.getBool(_trackingEnabledKey) ?? false) ||
        (prefs.getBool(_trackingExpectedKey) ?? false);

    _debugLog(
      'Daily cutoff reached at ${_formatDebugTime(DateTime.now())}; '
      'shouldStop=$shouldStop, trackingEnabled=${prefs.getBool(_trackingEnabledKey) ?? false}, '
      'trackingExpected=${prefs.getBool(_trackingExpectedKey) ?? false}',
    );

    if (shouldStop) {
      await stopTracking(
        reason: TrackingStopReason.autoCutoff,
        flushQueuedLocations: false,
      );
    } else {
      trackingHealth.value = TrackingHealthState.stopped(
        reason: TrackingStopReason.autoCutoff,
      );
    }

    return true;
  }

  Future<void> _applyTrackingStatusEvent(Map<String, dynamic> rawStatus) async {
    final prefs = await SharedPreferences.getInstance();
    final status = TrackingHealthState.fromMap(rawStatus);

    await prefs.setString(_trackingStatusCodeKey, status.code);
    await prefs.setString(_trackingStatusTitleKey, status.title);
    await prefs.setString(_trackingStatusMessageKey, status.message);
    await prefs.setString(_trackingStatusActionKey, status.action);
    await prefs.setString(
      _trackingNotificationMessageKey,
      status.notificationMessage,
    );
    await prefs.setInt(_trackingStatusUpdatedAtKey, status.updatedAtMillis);
    await prefs.setStringList(_trackingStatusIssuesKey, status.issues);

    if (status.trackingEnabled) {
      await prefs.setBool(_trackingEnabledKey, true);
    }

    trackingHealth.value = status;
  }

  Future<void> _loadPersistedTrackingHealth() async {
    final prefs = await SharedPreferences.getInstance();
    trackingHealth.value = TrackingHealthState(
      code: prefs.getString(_trackingStatusCodeKey) ?? TrackingHealthState.codeIdle,
      title: prefs.getString(_trackingStatusTitleKey) ?? 'Tracking idle',
      message:
          prefs.getString(_trackingStatusMessageKey) ??
          'Location tracking has not started yet.',
      action: prefs.getString(_trackingStatusActionKey) ?? 'none',
      notificationMessage:
          prefs.getString(_trackingNotificationMessageKey) ?? 'Tracking idle',
      issues: prefs.getStringList(_trackingStatusIssuesKey) ?? const <String>[],
      trackingEnabled: prefs.getBool(_trackingEnabledKey) ?? false,
      serviceRunning: false,
      updatedAtMillis: prefs.getInt(_trackingStatusUpdatedAtKey) ?? 0,
    );
  }

  Future<Map<String, dynamic>?> _getNativeTrackingStatus() async {
    if (!Platform.isAndroid) {
      return null;
    }

    try {
      final result = await _nativeLocationChannel.invokeMethod<dynamic>(
        'getNativeTrackingStatus',
      );
      if (result is Map) {
        return Map<String, dynamic>.from(result);
      }
    } catch (e) {
      print('Failed to read native tracking status: $e');
    }

    return null;
  }

  Future<void> openTrackingIssueSettings(String action) async {
    if (!Platform.isAndroid || action.isEmpty || action == 'none') {
      return;
    }

    try {
      await _nativeLocationChannel.invokeMethod('openNativeTrackingSetting', {
        'action': action,
      });
    } catch (e) {
      print('Failed to open native tracking setting: $e');
    }
  }

  Future<bool> initializeService({
    BuildContext? context,
    bool requestPermissions = true,
  }) async {
    print('Initializing TrackingService...');
    await _loadPersistedTrackingHealth();
    await _ensureNativeStatusListener();
    await _ensureConnectivitySyncListener();

    final canTrack =
        requestPermissions
            ? await requestLocationPermissions(context: context)
            : await _hasBackgroundTrackingAccess();

    if (!canTrack) {
      print('TrackingService initialization skipped due to missing access');
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    await _loadTrackingSettings();
    await prefs.setInt(_trackingIntervalKey, _trackingIntervalSeconds);
    await prefs.setString(_apiUrlKey, _apiUrl);
      await prefs.setInt(
        _nextCaptureAtMillisKey,
        _resolveNextDueAt(
          intervalSeconds: _trackingIntervalSeconds,
          lastCompletedAtMillis: prefs.getInt(_lastCaptureAtMillisKey),
          persistedNextDueAtMillis: prefs.getInt(_nextCaptureAtMillisKey),
        ),
      );
      await prefs.setInt(
        _nextSyncAtMillisKey,
        _resolveNextDueAt(
          intervalSeconds: _trackingIntervalSeconds,
          lastCompletedAtMillis: prefs.getInt(_lastSuccessfulSyncAtMillisKey),
          persistedNextDueAtMillis: prefs.getInt(_nextSyncAtMillisKey),
        ),
      );

    if (Platform.isAndroid) {
      _serviceConfigured = false;
      print(
        'TrackingService initialized for native Android tracking only; '
        'Flutter background execution is disabled.',
      );
      return true;
    }

    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: _onStart,
        autoStart: false,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: 'location_tracking_channel',
        initialNotificationContent: 'Tracking movement in background',
        initialNotificationTitle: 'Attendance Tracking',
        foregroundServiceNotificationId: 888,
        foregroundServiceTypes: [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: _onStart,
        onBackground: _onIosBackground,
      ),
    );

    _serviceConfigured = true;
    print(
      'TrackingService configured successfully with interval $_trackingIntervalSeconds seconds',
    );
    return true;
  }

  /// Ensures location is enabled, background location permission is granted,
  /// and optionally prompts to disable battery optimization.
  Future<void> ensureTrackingPermissions() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      await Geolocator.openLocationSettings();
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      await Geolocator.openAppSettings();
      return;
    }

    if (Platform.isAndroid && permission != LocationPermission.always) {
      await Permission.locationAlways.request();
    }

    if (Platform.isAndroid) {
      final isDisabled =
          await DisableBatteryOptimization.isBatteryOptimizationDisabled;
      if (isDisabled != true) {
        await DisableBatteryOptimization.showDisableBatteryOptimizationSettings();
      }
    }
  }

  Future<bool> requestLocationPermissions({BuildContext? context}) async {
    if (_isRequestingPermissions) {
      print('Permission request already in progress, skipping duplicate.');
      return false;
    }
    _isRequestingPermissions = true;
    print('Requesting location permissions...');
    try {
      final deviceInfo = DeviceInfoPlugin();
      var androidVersion = 0;

      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        androidVersion = androidInfo.version.sdkInt;
        print('Android SDK version: $androidVersion');
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        print('Location services are disabled');
        await AppSettings.openAppSettings(type: AppSettingsType.location);
        return false;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          print('Location permissions are denied.');
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        await AppSettings.openAppSettings();
        return false;
      }

      if (Platform.isAndroid && permission != LocationPermission.always) {
        final alwaysStatus = await Permission.locationAlways.request();
        if (!alwaysStatus.isGranted && permission == LocationPermission.denied) {
          print('Background location permission not granted');
          return false;
        }
      }

      if (Platform.isAndroid && androidVersion >= 33) {
        var notificationStatus = await Permission.notification.status;
        if (!notificationStatus.isGranted) {
          notificationStatus = await Permission.notification.request();
        }
        if (!notificationStatus.isGranted) {
          print(
            'Notification permission is required for background tracking on Android 13+.',
          );
          return false;
        }
      }

      if (Platform.isAndroid) {
        final batteryOptimized =
            await Permission.ignoreBatteryOptimizations.status;
        if (!batteryOptimized.isGranted) {
          await Permission.ignoreBatteryOptimizations.request();
        }
      }

      print('All required permissions granted successfully');
      return true;
    } catch (e) {
      print('Error requesting permissions: $e');
      return false;
    } finally {
      _isRequestingPermissions = false;
    }
  }

  @pragma('vm:entry-point')
  static Future<bool> _onIosBackground(ServiceInstance service) async {
    WidgetsFlutterBinding.ensureInitialized();
    print('iOS background execution started');
    return true;
  }

  @pragma('vm:entry-point')
  static void _onStart(ServiceInstance service) async {
    WidgetsFlutterBinding.ensureInitialized();

    final dbService = DbService();
    await dbService.init();

    final prefs = await SharedPreferences.getInstance();
    var trackingInterval =
        prefs.getInt(_trackingIntervalKey) ?? _defaultTrackingIntervalSeconds;
    var apiUrl =
        prefs.getString(_apiUrlKey) ?? EnvConfig.buildApiUrl("location-log");

    if (Platform.isAndroid) {
      _debugLog('[CAPTURE] SKIPPED - using native tracking');
      return;
    }

    Timer? captureTimer;
    Timer? syncTimer;
    Timer? healthTimer;
    Timer? autoStopTimer;
    var isCaptureInProgress = false;

    Future<void> stopForDailyCutoff() async {
      if (!_isPastDailyAutoStopCutoff()) {
        return;
      }
      _debugLog(
        'Background worker auto-stop triggered at ${_formatDebugTime(DateTime.now())}',
      );
      await TrackingService().stopTracking(
        reason: TrackingStopReason.autoCutoff,
        flushQueuedLocations: false,
      );
    }

    Future<void> scheduleDailyAutoStop() async {
      autoStopTimer?.cancel();
      final nextStopAt = _nextDailyAutoStopTime();
      _debugLog(
        'Background worker scheduled daily auto-stop for ${_formatDebugTime(nextStopAt)}',
      );
      autoStopTimer = Timer(nextStopAt.difference(DateTime.now()), () async {
        await stopForDailyCutoff();
      });
    }

    Future<void> flushQueuedLocations({
      bool force = false,
      required String source,
    }) async {
      try {
        if (Platform.isAndroid) {
          _debugLog('[SYNC] SKIPPED - using native sync');
          return;
        }

        if (!await _hasInternetAccess()) {
          return;
        }

        await _flushQueuedLocations(
          dbService: dbService,
          apiUrl: apiUrl,
          force: force,
          source: source,
        );
      } catch (e) {
        print('Error flushing queued locations: $e');
      }
    }

    Future<void> scheduleNextSync({bool immediate = false}) async {
      syncTimer?.cancel();
      if (Platform.isAndroid) {
        _debugLog('[SYNC] SKIPPED - using native sync');
        return;
      }
      if (!(prefs.getBool(_trackingEnabledKey) ?? false)) {
        return;
      }

      final nextDueAt =
          immediate
              ? DateTime.now().millisecondsSinceEpoch
              : _resolveNextDueAt(
                intervalSeconds: trackingInterval,
                lastCompletedAtMillis: prefs.getInt(
                  _lastSuccessfulSyncAtMillisKey,
                ),
                persistedNextDueAtMillis: prefs.getInt(_nextSyncAtMillisKey),
              );

      await prefs.setInt(_nextSyncAtMillisKey, nextDueAt);
      final delay = Duration(
        milliseconds: ((nextDueAt - DateTime.now().millisecondsSinceEpoch).clamp(
          0,
          1 << 31,
        ) as num)
            .toInt(),
      );
      syncTimer = Timer(delay, () async {
        await flushQueuedLocations(source: 'schedule');
        await scheduleNextSync();
      });
    }

    Future<void> captureLocation({required String reason}) async {
      if (Platform.isAndroid) {
        _debugLog('[CAPTURE] SKIPPED - using native tracking');
        return;
      }
      if (isCaptureInProgress) {
        return;
      }
      if (_isPastDailyAutoStopCutoff()) {
        _debugLog('Capture skipped after daily cutoff; reason=$reason');
        await stopForDailyCutoff();
        return;
      }
      if (!(prefs.getBool(_trackingEnabledKey) ?? false)) {
        return;
      }

      try {
        isCaptureInProgress = true;
        final position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.bestForNavigation,
          timeLimit: const Duration(seconds: 20),
        );
        // Only force the very first capture (clock-in) to ensure we record a point.
        // For scheduled/watchdog captures we allow the dedupe logic to skip noise.
        final shouldForceCapture = reason == 'clock_in';
        final saved =
            await _queueLocationPoint(position, force: shouldForceCapture);
        if (!saved) {
          return;
        }

        final capturedAtMillis = position.timestamp.millisecondsSinceEpoch;
        await _persistCaptureSchedule(
          prefs: prefs,
          capturedAtMillis: capturedAtMillis,
          intervalSeconds: trackingInterval,
        );

        service.invoke('locationUpdate', {
          'timestamp': DateTime.now().toIso8601String(),
          'latitude': position.latitude,
          'longitude': position.longitude,
          'success': true,
          'accuracy': position.accuracy,
          'reason': reason,
        });
        service.invoke('updateNotification', {
          'title': 'Attendance Tracking Active',
          'content':
              'Last fix ${DateTime.now().toString().substring(11, 19)} | every ${trackingInterval ~/ 60} min',
        });

      } catch (e) {
        print('Scheduled location capture failed: $e');
        service.invoke('locationError', {
          'error': e.toString(),
          'timestamp': DateTime.now().toIso8601String(),
          'reason': reason,
        });
      } finally {
        isCaptureInProgress = false;
      }
    }

    Future<void> scheduleNextCapture({bool immediate = false}) async {
      captureTimer?.cancel();
      if (Platform.isAndroid) {
        _debugLog('[CAPTURE] SKIPPED - using native tracking');
        return;
      }
      if (!(prefs.getBool(_trackingEnabledKey) ?? false)) {
        return;
      }

      final nextDueAt =
          immediate
              ? DateTime.now().millisecondsSinceEpoch
              : _resolveNextDueAt(
                intervalSeconds: trackingInterval,
                lastCompletedAtMillis: prefs.getInt(_lastCaptureAtMillisKey),
                persistedNextDueAtMillis: prefs.getInt(_nextCaptureAtMillisKey),
              );

      await prefs.setInt(_nextCaptureAtMillisKey, nextDueAt);
      final delay = Duration(
        milliseconds: ((nextDueAt - DateTime.now().millisecondsSinceEpoch).clamp(
          0,
          1 << 31,
        ) as num)
            .toInt(),
      );
      captureTimer = Timer(delay, () async {
        await captureLocation(reason: immediate ? 'clock_in' : 'scheduled');
        await scheduleNextCapture();
      });
    }

    Future<void> startTracking() async {
      if (_isPastDailyAutoStopCutoff()) {
        _debugLog('Background worker start blocked because cutoff already passed');
        await stopForDailyCutoff();
        return;
      }
      await scheduleDailyAutoStop();
      await scheduleNextCapture(immediate: true);
      if (!Platform.isAndroid) {
        await scheduleNextSync(immediate: true);
      }
    }

    Future<void> stopService() async {
      captureTimer?.cancel();
      syncTimer?.cancel();
      healthTimer?.cancel();
      autoStopTimer?.cancel();
      service.stopSelf();
    }

    healthTimer = Timer.periodic(const Duration(minutes: 1), (timer) async {
      final isTracking = prefs.getBool(_trackingEnabledKey) ?? false;
      if (!isTracking) {
        timer.cancel();
        await stopService();
        return;
      }

      if (_isPastDailyAutoStopCutoff()) {
        _debugLog('Health check detected daily cutoff; stopping tracking');
        await stopForDailyCutoff();
        return;
      }

      if (Platform.isAndroid) {
        _debugLog('[CAPTURE] SKIPPED - using native tracking');
        return;
      }

      if (_isDue(
        intervalSeconds: trackingInterval,
        lastCompletedAtMillis: prefs.getInt(_lastCaptureAtMillisKey),
        persistedNextDueAtMillis: prefs.getInt(_nextCaptureAtMillisKey),
      )) {
        await captureLocation(reason: 'watchdog');
        await scheduleNextCapture();
      }
    });

    await startTracking();

    service.invoke('serviceStarted', {
      'message': 'Location tracking started',
      'interval': trackingInterval,
      'timestamp': DateTime.now().toIso8601String(),
    });

    service.on('updateInterval').listen((event) async {
      if (event != null && event['interval'] is int) {
        trackingInterval = event['interval'] as int;
        await prefs.setInt(_trackingIntervalKey, trackingInterval);
        await scheduleNextCapture(immediate: true);
        if (!Platform.isAndroid) {
          await scheduleNextSync(immediate: true);
        }
      }
    });

    service.on('refreshTracking').listen((event) async {
      if (event != null && event['apiUrl'] is String) {
        apiUrl = event['apiUrl'] as String;
        await prefs.setString(_apiUrlKey, apiUrl);
      }
      if (Platform.isAndroid) {
        _debugLog('[SYNC] SKIPPED - using native sync');
      } else {
        await flushQueuedLocations(source: 'manual');
      }
    });

    service.on('stopService').listen((event) async {
      await stopService();
    });
  }

  static Future<bool> _queueLocationPoint(
    Position position, {
    bool force = false,
  }) async {
    if (Platform.isAndroid) {
      _debugLog('[CAPTURE] SKIPPED - using native tracking');
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final dbService = DbService();
    await dbService.init();

    if (!_isValidPosition(position)) {
      return false;
    }

    final capturedAt = position.timestamp.toUtc();
    final lastLatitude = prefs.getDouble(_lastLatitudeKey);
    final lastLongitude = prefs.getDouble(_lastLongitudeKey);
    final lastCapturedAtRaw = prefs.getString(_lastCapturedAtKey);
    final lastCapturedAt = DateTime.tryParse(lastCapturedAtRaw ?? '');

    if (!force &&
        position.accuracy.isFinite &&
        position.accuracy > _maxAcceptedAccuracyMeters) {
      print('Skipping location due to poor accuracy: ${position.accuracy}');
      return false;
    }

    if (lastLatitude != null && lastLongitude != null && lastCapturedAt != null) {
      final distance = Geolocator.distanceBetween(
        lastLatitude,
        lastLongitude,
        position.latitude,
        position.longitude,
      );
      final secondsSinceLast =
          capturedAt.difference(lastCapturedAt).inSeconds.abs();

      if (!force && distance < 5 && secondsSinceLast < 15) {
        print('Skipping duplicate location point');
        return false;
      }

      if (!force && distance < 10 && secondsSinceLast < 30) {
        print('Skipping stationary noise point');
        return false;
      }

      if (!force && secondsSinceLast > 0 && distance / secondsSinceLast > 70) {
        print('Skipping implausible GPS jump');
        return false;
      }
    }

    final userId =
        prefs.getString(_trackingUserIdKey) ?? prefs.getString('user_id') ?? '';
    if (userId.isEmpty) {
      print('Skipping location queue because user ID is missing');
      return false;
    }

    await dbService.insertLocationLog(
      userId: userId,
      attendanceId: prefs.getString('attendance_id'),
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      speed: position.speed,
      heading: position.heading,
      altitude: position.altitude,
      capturedAt: capturedAt.toIso8601String(),
    );

    await prefs.setDouble(_lastLatitudeKey, position.latitude);
    await prefs.setDouble(_lastLongitudeKey, position.longitude);
    await prefs.setString(_lastCapturedAtKey, capturedAt.toIso8601String());

    return true;
  }

  static bool _isValidPosition(Position position) {
    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return false;
    }

    if (position.latitude == 0 && position.longitude == 0) {
      return false;
    }

    return true;
  }

  static Future<bool> _flushQueuedLocations({
    required DbService dbService,
    required String apiUrl,
    bool force = false,
    String source = 'unknown',
  }) async {
    if (Platform.isAndroid) {
      _debugLog('[SYNC] SKIPPED - handled by native');
      return true;
    }

    return _runWithLocationSyncLock(
      source: source,
      action: () async {
        final unresolvedLockedIds = <int>[];
        try {
          final prefs = await SharedPreferences.getInstance();
          final trackingInterval =
              prefs.getInt(_trackingIntervalKey) ?? _defaultTrackingIntervalSeconds;
          final lastSuccessfulSyncAt =
              prefs.getInt(_lastSuccessfulSyncAtMillisKey);
          final nextSyncAt = prefs.getInt(_nextSyncAtMillisKey);

          if (!force &&
              !_isDue(
                intervalSeconds: trackingInterval,
                lastCompletedAtMillis: lastSuccessfulSyncAt,
                persistedNextDueAtMillis: nextSyncAt,
              )) {
            return true;
          }

          if (!await _hasInternetAccess()) {
            return true;
          }

          _debugLog(
            '[SYNC] START - source=$source time=${DateTime.now().toUtc().toIso8601String()}',
          );

          final pendingLocations = await dbService.lockPendingLocationLogs(
            limit: _syncBatchSize,
          );
          _debugLog('[SYNC] LOCKED ROWS = ${pendingLocations.length}');
          if (pendingLocations.isEmpty) {
            return true;
          }

          unresolvedLockedIds.addAll(
            pendingLocations
                .map((location) => (location['id'] as num).toInt())
                .toList(growable: false),
          );

          final batchSuccess = await _sendQueuedLocationBatchToApi(
            pendingLocations,
            apiUrl: apiUrl,
          );
          if (batchSuccess) {
            await dbService.markLocationLogsSynced(unresolvedLockedIds);
            unresolvedLockedIds.clear();
            await _persistSyncSchedule(
              prefs: prefs,
              syncedAtMillis: DateTime.now().millisecondsSinceEpoch,
              intervalSeconds: trackingInterval,
            );
            _debugLog('[SYNC] SUCCESS count=${pendingLocations.length}');
            return true;
          }

          var successCount = 0;
          for (final location in pendingLocations) {
            final success = await _sendQueuedLocationToApi(location, apiUrl: apiUrl);
            final locationId = (location['id'] as num).toInt();
            if (success) {
              successCount += 1;
              await dbService.markLocationLogsSynced(<int>[locationId]);
            } else {
              await dbService.releaseLocationLogsForRetry(
                <int>[locationId],
                'Upload failed at ${DateTime.now().toUtc().toIso8601String()}',
              );
            }
            unresolvedLockedIds.remove(locationId);
          }

          if (successCount == pendingLocations.length && successCount > 0) {
            await _persistSyncSchedule(
              prefs: prefs,
              syncedAtMillis: DateTime.now().millisecondsSinceEpoch,
              intervalSeconds: trackingInterval,
            );
          }

          if (successCount > 0) {
            _debugLog('[SYNC] SUCCESS count=$successCount');
          }

          return successCount == pendingLocations.length;
        } catch (e) {
          if (unresolvedLockedIds.isNotEmpty) {
            await dbService.releaseLocationLogsForRetry(
              unresolvedLockedIds,
              'Unexpected sync failure: $e',
            );
            unresolvedLockedIds.clear();
          }
          print('Error flushing queued locations: $e');
          return false;
        }
      },
    );
  }

  static Future<bool> _sendQueuedLocationBatchToApi(
    List<Map<String, dynamic>> locations, {
    required String apiUrl,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token') ?? '';
      if (authToken.isEmpty || locations.isEmpty) {
        return false;
      }

      final payload = {
        'locations': locations.map((location) {
          final userId = location['user_id']?.toString() ?? '';
          return _buildLocationSyncPayload(location, userId: userId);
        }).toList(),
      };

      final response = await http
          .post(
            Uri.parse(apiUrl),
            headers: {
              'Authorization': 'Bearer $authToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      print('Error syncing queued location batch: $e');
      return false;
    }
  }

  static Future<bool> _sendQueuedLocationToApi(
    Map<String, dynamic> location, {
    required String apiUrl,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token') ?? '';
      final userId = location['user_id']?.toString() ?? '';

      if (authToken.isEmpty || userId.isEmpty) {
        print('Auth details missing while syncing queued location');
        return false;
      }

      final payload = {
        ..._buildLocationSyncPayload(location, userId: userId),
      };

      final response = await http
          .post(
            Uri.parse(apiUrl),
            headers: {
              'Authorization': 'Bearer $authToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      final success = response.statusCode == 200 || response.statusCode == 201;
      if (!success) {
        print(
          'Failed to sync queued location: ${response.statusCode} - ${response.body}',
        );
      }
      return success;
    } catch (e) {
      print('Error syncing queued location: $e');
      return false;
    }
  }

  static Map<String, dynamic> _buildLocationSyncPayload(
    Map<String, dynamic> location, {
    required String userId,
  }) {
    return {
      'latitude': location['latitude'],
      'longitude': location['longitude'],
      'accuracy': location['accuracy'],
      'userId': userId,
      'loggedAt': _buildLoggedAt(location),
    };
  }

  static String _buildLoggedAt(Map<String, dynamic> location) {
    final rawLoggedAt =
        (location['scheduled_for'] ?? location['captured_at'])?.toString();

    if (rawLoggedAt != null && rawLoggedAt.isNotEmpty) {
      try {
        return _formatLoggedAtWithOffset(DateTime.parse(rawLoggedAt));
      } catch (e) {
        print('Failed to parse loggedAt "$rawLoggedAt": $e');
      }
    }

    return _formatLoggedAtWithOffset(DateTime.now());
  }

  static String _formatLoggedAtWithOffset(DateTime value) {
    final local = value.isUtc ? value.toLocal() : value;
    final offset = local.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final totalMinutes = offset.inMinutes.abs();
    final offsetHours = (totalMinutes ~/ 60).toString().padLeft(2, '0');
    final offsetMinutes = (totalMinutes % 60).toString().padLeft(2, '0');

    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');

    return '$year-$month-$day'
        'T$hour:$minute:$second'
        '$sign$offsetHours:$offsetMinutes';
  }

  Future<Position?> _getCurrentLocation() async {
    try {
      return await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 20),
      );
    } catch (e) {
      print('Error getting current location: $e');
      return null;
    }
  }

  Future<void> startTracking({String? userId, BuildContext? context}) async {
    print('Attempting to start tracking...');
    final prefs = await SharedPreferences.getInstance();
    _debugLog(
      'startTracking requested at ${_formatDebugTime(DateTime.now())} '
      'for userId=${userId ?? prefs.getString("user_id") ?? ""}',
    );
    if (await _enforceDailyAutoStopIfNeeded()) {
      _debugLog('Skipping tracking start because daily auto-stop cutoff has passed');
      return;
    }
    final storedUserId = userId ?? prefs.getString('user_id') ?? '';
    if (storedUserId.isEmpty) {
      print('Cannot start tracking without user ID');
      return;
    }

    final alreadyTracking =
        _isTracking || (prefs.getBool(_trackingEnabledKey) ?? false);
    // Prevent repeated startTracking calls from resetting the schedule to "now"
    // and forcing an immediate capture/sync again (this causes duplicates + wrong cadence).
    final shouldDoImmediateCaptureAndSync = !alreadyTracking;
    final initialized = await initializeService(
      context: context,
      requestPermissions: !alreadyTracking,
    );
    if (!initialized) {
      print('Failed to start tracking: service initialization failed');
      return;
    }

    _isTracking = true;
    await prefs.setBool(_trackingEnabledKey, true);
    await prefs.setBool(_trackingExpectedKey, true);
    await prefs.setString(_trackingUserIdKey, storedUserId);
    if (shouldDoImmediateCaptureAndSync) {
      await prefs.setInt(
        _nextCaptureAtMillisKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      await prefs.setInt(
        _nextSyncAtMillisKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    }

    if (Platform.isAndroid) {
      final nativeRunning = await _isNativeTrackingRunning();
      if (!nativeRunning) {
        _debugLog('Native tracking not running; starting Android foreground service');
        await _startNativeTracking(prefs);
      } else {
        _debugLog('Native tracking already running; native remains the only sync owner');
      }
      await reconcileTrackingState(context: context);
      print('Native Android tracking started successfully');
      return;
    }

    _setupServiceListeners();

    final position = await _getCurrentLocation();
    if (shouldDoImmediateCaptureAndSync && position != null) {
      await _queueLocationPoint(position, force: true);
      await _persistCaptureSchedule(
        prefs: prefs,
        capturedAtMillis: position.timestamp.millisecondsSinceEpoch,
        intervalSeconds: _trackingIntervalSeconds,
      );
      await _flushQueuedLocations(
        dbService: _dbService,
        apiUrl: _apiUrl,
        force: true,
        source: 'start',
      );
    }

    final isRunning = await service.isRunning();
    if (!isRunning) {
      await service.startService();
    } else {
      service.invoke('refreshTracking', {'apiUrl': _apiUrl});
    }

    service.invoke('updateInterval', {'interval': _trackingIntervalSeconds});
    _startServiceHealthMonitor();
    print('Tracking started successfully');
  }

  Future<void> _startNativeTracking(SharedPreferences prefs) async {
    try {
      final authToken = prefs.getString('auth_token') ?? '';
      if (authToken.isEmpty) {
        print('Cannot start native tracking: auth_token missing');
        return;
      }
      _debugLog(
        'Invoking native tracking start with interval=$_trackingIntervalSeconds s, '
        'profile=$_trackingProfile, attendanceId=${prefs.getString('attendance_id')}',
      );
      await _nativeLocationChannel.invokeMethod('startNativeTracking', <String, dynamic>{
        'apiUrl': _apiUrl,
        'authToken': authToken,
        'userId': prefs.getString(_trackingUserIdKey) ?? prefs.getString('user_id') ?? '',
        'attendanceId': prefs.getString('attendance_id'),
        'intervalSeconds': _trackingIntervalSeconds,
        'requestIntervalSeconds': _nativeRequestIntervalSeconds,
        'minUpdateIntervalSeconds': _nativeMinUpdateIntervalSeconds,
        'heartbeatIntervalSeconds': _nativeHeartbeatIntervalSeconds,
        'distanceFilterMeters': _nativeDistanceFilterMeters,
        'maxAccuracyMeters': _nativeMaxAccuracyMeters,
        'minMovementMeters': _nativeMinMovementMeters,
        'minSpeedMps': _nativeMinSpeedMetersPerSecond,
        'maxSpeedKmh': _nativeMaxPlausibleSpeedKmh,
        'trackingProfile': _trackingProfile,
      });
    } catch (e) {
      print('Failed to start native tracking: $e');
    }
  }

  Future<bool> _isNativeTrackingRunning() async {
    if (!Platform.isAndroid) {
      return false;
    }

    try {
      final result = await _nativeLocationChannel.invokeMethod<bool>(
        'isNativeTrackingRunning',
      );
      return result ?? false;
    } catch (e) {
      print('Failed to check native tracking status: $e');
      return false;
    }
  }

  void _setupServiceListeners() {
    if (_listenersAttached) {
      return;
    }

    service.on('locationUpdate').listen((event) {
      if (event != null) {
        print('Location update received: ${event['timestamp']}');
      }
    });

    service.on('locationError').listen((event) {
      if (event != null) {
        print('Location error: ${event['error']} at ${event['timestamp']}');
      }
    });

    service.on('serviceStarted').listen((event) {
      if (event != null) {
        print('Background service started: ${event['message']}');
      }
    });

    service.on('updateNotification').listen((event) {
      if (event != null) {
        print('Notification update: ${event['title']} - ${event['content']}');
      }
    });

    _listenersAttached = true;
  }

  void _startServiceHealthMonitor() {
    if (Platform.isAndroid) {
      _foregroundTimer?.cancel();
      return;
    }
    _foregroundTimer?.cancel();
    _foregroundTimer = Timer.periodic(const Duration(minutes: 1), (timer) async {
      final prefs = await SharedPreferences.getInstance();
      final shouldTrack = prefs.getBool(_trackingEnabledKey) ?? false;
      if (!shouldTrack) {
        timer.cancel();
        return;
      }

      final running = await service.isRunning();
      if (!running && _serviceConfigured) {
        print('Foreground health check restarting tracking service');
        await service.startService();
        service.invoke('updateInterval', {'interval': _trackingIntervalSeconds});
      }

      if (Platform.isAndroid) {
        _debugLog('[SYNC] SKIPPED - using native sync');
      } else {
        await _flushQueuedLocations(
          dbService: _dbService,
          apiUrl: _apiUrl,
          source: 'foreground_watchdog',
        );
      }
    });
  }

  Future<void> stopTracking({
    TrackingStopReason reason = TrackingStopReason.manual,
    bool flushQueuedLocations = true,
  }) async {
    print('Attempting to stop tracking...');
    _debugLog(
      'stopTracking invoked; reason=$reason, flushQueuedLocations=$flushQueuedLocations, '
      'time=${_formatDebugTime(DateTime.now())}',
    );
    _foregroundTimer?.cancel();
    _isTracking = false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_trackingEnabledKey, false);
    await prefs.setBool(_trackingExpectedKey, false);
    await prefs.remove(_nextCaptureAtMillisKey);
    await prefs.remove(_nextSyncAtMillisKey);
    if (flushQueuedLocations) {
      if (Platform.isAndroid) {
        _debugLog('[SYNC] SKIPPED - using native sync');
      } else {
        await _flushQueuedLocations(
          dbService: _dbService,
          apiUrl: _apiUrl,
          force: true,
          source: 'manual',
        );
      }
    }
    trackingHealth.value = TrackingHealthState.stopped(reason: reason);

    if (Platform.isAndroid) {
      try {
        _debugLog('Sending stopNativeTracking to Android service');
        await _nativeLocationChannel.invokeMethod('stopNativeTracking');
      } catch (e) {
        print('Error stopping native tracking: $e');
      }
    } else {
      service.invoke('stopService');
    }
    print('Tracking stopped successfully');
  }

  Future<void> reconcileTrackingState({BuildContext? context}) async {
    _debugLog('reconcileTrackingState invoked at ${_formatDebugTime(DateTime.now())}');
    if (await _enforceDailyAutoStopIfNeeded()) {
      _debugLog('reconcileTrackingState stopped because cutoff has passed');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final shouldTrack =
        prefs.getBool(_trackingExpectedKey) ??
        (prefs.getBool(_trackingEnabledKey) ?? false);

    if (!Platform.isAndroid) {
      return;
    }

    await _ensureNativeStatusListener();
    final nativeStatus = await _getNativeTrackingStatus();
    if (nativeStatus != null) {
      await _applyTrackingStatusEvent(nativeStatus);
    }

    final serviceRunning =
        (nativeStatus?['serviceRunning'] as bool?) ??
        await _isNativeTrackingRunning();
    final trackingEnabled = (nativeStatus?['trackingEnabled'] as bool?) ?? false;

    if (shouldTrack && !serviceRunning) {
      _debugLog(
        'Tracking expected but native service is not running; '
        'waiting for Android native restart handling.',
      );
      return;
    }

    if (!shouldTrack && trackingEnabled) {
      try {
        _debugLog('Stopping rogue native tracking instance during reconciliation');
        await _nativeLocationChannel.invokeMethod('stopNativeTracking');
      } catch (e) {
        print('Failed to stop unexpected native tracking instance: $e');
      }
    }
  }

  Future<void> updateTrackingInterval(int seconds) async {
    if (seconds < _minimumTrackingIntervalSeconds) {
      print('Invalid interval: $seconds seconds is too short');
      return;
    }

    _trackingIntervalSeconds = seconds;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_trackingIntervalKey, seconds);

    if (_isTracking || (prefs.getBool(_trackingEnabledKey) ?? false)) {
      if (!Platform.isAndroid) {
        service.invoke('updateInterval', {'interval': seconds});
      }
    }
  }

  Future<bool> _hasBackgroundTrackingAccess() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return false;
    }

    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return false;
    }

    if (Platform.isAndroid && permission != LocationPermission.always) {
      return false;
    }

    return true;
  }

  /// Calculates total distance in kilometers from a list of location logs
  /// (e.g. from DbService.getPendingLocationLogs or similar).
  static double calculateDistance(List<Map<String, dynamic>> logs) {
    if (logs.length < 2) return 0;
    double totalMeters = 0;
    for (int i = 1; i < logs.length; i++) {
      final prev = logs[i - 1];
      final curr = logs[i];
      final lat1 = (prev['latitude'] as num?)?.toDouble() ?? 0.0;
      final lon1 = (prev['longitude'] as num?)?.toDouble() ?? 0.0;
      final lat2 = (curr['latitude'] as num?)?.toDouble() ?? 0.0;
      final lon2 = (curr['longitude'] as num?)?.toDouble() ?? 0.0;
      totalMeters += Geolocator.distanceBetween(lat1, lon1, lat2, lon2);
    }
    return totalMeters / 1000;
  }

  bool get isTracking => _isTracking;
  int get trackingInterval => _trackingIntervalSeconds;
}

class _ResolvedTrackingSettings {
  const _ResolvedTrackingSettings({
    required this.profile,
    required this.trackingIntervalSeconds,
    required this.requestIntervalSeconds,
    required this.minUpdateIntervalSeconds,
    required this.heartbeatIntervalSeconds,
    required this.distanceFilterMeters,
    required this.maxAccuracyMeters,
    required this.minMovementMeters,
    required this.minSpeedMetersPerSecond,
    required this.maxPlausibleSpeedKmh,
  });

  final String profile;
  final int trackingIntervalSeconds;
  final int requestIntervalSeconds;
  final int minUpdateIntervalSeconds;
  final int heartbeatIntervalSeconds;
  final int distanceFilterMeters;
  final double maxAccuracyMeters;
  final double minMovementMeters;
  final double minSpeedMetersPerSecond;
  final double maxPlausibleSpeedKmh;
}

@immutable
class TrackingHealthState {
  static const String codeIdle = 'tracking_idle';
  static const String codeActive = 'tracking_active';
  static const String codeStopped = 'tracking_stopped';

  const TrackingHealthState({
    required this.code,
    required this.title,
    required this.message,
    required this.action,
    required this.notificationMessage,
    required this.issues,
    required this.trackingEnabled,
    required this.serviceRunning,
    required this.updatedAtMillis,
  });

  final String code;
  final String title;
  final String message;
  final String action;
  final String notificationMessage;
  final List<String> issues;
  final bool trackingEnabled;
  final bool serviceRunning;
  final int updatedAtMillis;

  bool get shouldShowBanner =>
      trackingEnabled && code != codeActive && code != codeStopped;

  factory TrackingHealthState.idle() {
    return const TrackingHealthState(
      code: codeIdle,
      title: 'Tracking idle',
      message: 'Location tracking has not started yet.',
      action: 'none',
      notificationMessage: 'Tracking idle',
      issues: <String>[],
      trackingEnabled: false,
      serviceRunning: false,
      updatedAtMillis: 0,
    );
  }

  factory TrackingHealthState.stopped({
    TrackingStopReason reason = TrackingStopReason.manual,
  }) {
    final isAutoCutoff = reason == TrackingStopReason.autoCutoff;
    return TrackingHealthState(
      code: codeStopped,
      title: 'Tracking stopped',
      message:
          isAutoCutoff
              ? 'Location tracking stopped automatically at 10:00 PM.'
              : 'Location tracking stopped after clock-out.',
      action: 'none',
      notificationMessage:
          isAutoCutoff ? 'Tracking stopped automatically at 10:00 PM.' : 'Tracking stopped',
      issues: <String>[],
      trackingEnabled: false,
      serviceRunning: false,
      updatedAtMillis: 0,
    );
  }

  factory TrackingHealthState.fromMap(Map<String, dynamic> raw) {
    final rawIssues = raw['issues'];
    return TrackingHealthState(
      code: (raw['statusCode'] ?? codeIdle).toString(),
      title: (raw['statusTitle'] ?? 'Tracking update').toString(),
      message: (raw['statusMessage'] ?? 'Tracking status updated.').toString(),
      action: (raw['statusAction'] ?? 'none').toString(),
      notificationMessage:
          (raw['notificationMessage'] ?? 'Tracking update').toString(),
      issues:
          rawIssues is List
              ? List<String>.from(
                rawIssues.map((dynamic issue) => issue.toString()),
              )
              : const <String>[],
      trackingEnabled: raw['trackingEnabled'] == true,
      serviceRunning: raw['serviceRunning'] == true,
      updatedAtMillis:
          raw['updatedAt'] is int
              ? raw['updatedAt'] as int
              : int.tryParse('${raw['updatedAt'] ?? 0}') ?? 0,
    );
  }
}
