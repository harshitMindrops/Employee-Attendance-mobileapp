// import 'dart:async';
// import 'dart:io';
// import 'package:flutter/material.dart';
// import 'package:flutter_background_service/flutter_background_service.dart';
// import 'package:flutter_background_service_android/flutter_background_service_android.dart';
// import 'package:geolocator/geolocator.dart';
// import 'package:http/http.dart' as http;
// import 'package:fluttertoast/fluttertoast.dart';
// import 'package:permission_handler/permission_handler.dart';
// import 'dart:convert';
// import 'package:shared_preferences/shared_preferences.dart';
// import 'package:device_info_plus/device_info_plus.dart'; // Add this import
// import 'package:app_settings/app_settings.dart'; // Add this for better settings handling
//
// class TrackingService {
//   static final TrackingService _instance = TrackingService._internal();
//   factory TrackingService() => _instance;
//   TrackingService._internal();
//
//   final service = FlutterBackgroundService();
//   bool _isTracking = false;
//   int _trackingIntervalSeconds = 300;
//   String _apiUrl = 'https://attendance-api.mindrops.com/api/v1/location-log';
//
//   Timer? _foregroundTimer;
//
//   // Initialize the background service and request permissions
//   Future<void> initializeService(BuildContext context) async {
//     print('Initializing TrackingService...');
//
//     // Request permissions before configuring the service
//     bool hasPermission = await requestLocationPermissions(context: context);
//     if (!hasPermission) {
//       print('Failed to initialize service: Location permissions not granted');
//       Fluttertoast.showToast(
//         msg: 'Location permissions are required to initialize tracking.',
//         toastLength: Toast.LENGTH_LONG,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//       return;
//     }
//
//     // Store configuration in SharedPreferences for background service access
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setInt('tracking_interval_seconds', _trackingIntervalSeconds);
//     await prefs.setString('api_url', _apiUrl);
//
//     // Configure the background service
//     await service.configure(
//       androidConfiguration: AndroidConfiguration(
//         onStart: _onStart,
//         autoStart: false,
//         isForegroundMode: true,
//         notificationChannelId: 'location_tracking_channel',
//         foregroundServiceNotificationId: 888,
//         // FIXED: Use location type consistently
//         foregroundServiceTypes: [AndroidForegroundType.location],
//         initialNotificationContent: "Location Tracking Started",
//         initialNotificationTitle: "Attendance Tracker",
//       ),
//       iosConfiguration: IosConfiguration(
//         autoStart: false,
//         onForeground: _onStart,
//         onBackground: _onIosBackground,
//       ),
//     );
//
//     print('TrackingService configured successfully');
//   }
//
//   // Handle iOS background execution
//   @pragma('vm:entry-point')
//   Future<bool> _onIosBackground(ServiceInstance service) async {
//     WidgetsFlutterBinding.ensureInitialized();
//     print('iOS background execution started');
//     return true;
//   }
//
//   @pragma('vm:entry-point')
//   static void _onStart(ServiceInstance service) async {
//     WidgetsFlutterBinding.ensureInitialized();
//
//     final prefs = await SharedPreferences.getInstance();
//     int trackingInterval = prefs.getInt('tracking_interval_seconds') ?? 300;
//     String apiUrl =
//         prefs.getString('api_url') ??
//         'https://attendance-api.mindrops.com/api/v1/location-log';
//
//     print(
//       'Background service started with interval: $trackingInterval seconds',
//     );
//
//     if (service is AndroidServiceInstance) {
//       // FIXED: Set notification info with proper type
//       await service.setForegroundNotificationInfo(
//         title: 'Attendance Tracker',
//         content: 'Tracking location every $trackingInterval seconds',
//       );
//
//       service.on('setAsForeground').listen((event) {
//         service.setAsForegroundService();
//       });
//
//       service.on('setAsBackground').listen((event) {
//         service.setAsBackgroundService();
//       });
//
//       service.on('stopService').listen((event) {
//         print('Received stop service command');
//         service.stopSelf();
//       });
//
//       service.on('updateInterval').listen((event) {
//         if (event != null && event['interval'] is int) {
//           trackingInterval = event['interval'];
//           print('Updated tracking interval to: $trackingInterval seconds');
//         }
//       });
//     }
//
//     // Rest of your existing timer logic remains the same...
//     Timer? locationTimer;
//
//     void startLocationTracking() {
//       locationTimer?.cancel();
//
//       locationTimer = Timer.periodic(Duration(seconds: trackingInterval), (
//         timer,
//       ) async {
//         try {
//           print('Background timer tick - attempting location update');
//
//           final isTracking = prefs.getBool('is_tracking') ?? false;
//           if (!isTracking) {
//             print('Tracking stopped, cancelling timer');
//             timer.cancel();
//             service.stopSelf();
//             return;
//           }
//
//           Position? position = await _getCurrentLocationInBackground();
//           if (position != null) {
//             bool success = await _sendLocationToApiInBackground(
//               position,
//               apiUrl,
//             );
//
//             if (service is AndroidServiceInstance) {
//               await service.setForegroundNotificationInfo(
//                 title: 'Attendance Tracking Active',
//                 content:
//                     success
//                         ? 'Last update: ${DateTime.now().toString().substring(11, 19)}'
//                         : 'Update failed - retrying...',
//               );
//             }
//
//             service.invoke('locationUpdate', {
//               'timestamp': DateTime.now().toIso8601String(),
//               'latitude': position.latitude,
//               'longitude': position.longitude,
//               'success': success,
//             });
//           } else {
//             print('Failed to get location in background');
//             service.invoke('locationError', {
//               'error': 'Failed to get location',
//               'timestamp': DateTime.now().toIso8601String(),
//             });
//           }
//         } catch (e) {
//           print('Error in background location update: $e');
//           service.invoke('locationError', {
//             'error': e.toString(),
//             'timestamp': DateTime.now().toIso8601String(),
//           });
//         }
//       });
//     }
//
//     startLocationTracking();
//
//     service.invoke('serviceStarted', {
//       'message': 'Location tracking started',
//       'interval': trackingInterval,
//       'timestamp': DateTime.now().toIso8601String(),
//     });
//   }
//
//   // Background-compatible location fetching
//   static Future<Position?> _getCurrentLocationInBackground() async {
//     try {
//       bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
//       if (!serviceEnabled) {
//         print('Location services are disabled in background');
//         return null;
//       }
//
//       LocationPermission permission = await Geolocator.checkPermission();
//       if (permission == LocationPermission.denied ||
//           permission == LocationPermission.deniedForever) {
//         print('Location permission denied in background');
//         return null;
//       }
//
//       final position = await Geolocator.getCurrentPosition(
//         desiredAccuracy: LocationAccuracy.high,
//         timeLimit: Duration(seconds: 30),
//       );
//
//       // Removed unused backgroundLocation stream creation - it was not being used and could cause issues
//
//       print(
//         'Background location: Lat: ${position.latitude}, Lon: ${position.longitude}',
//       );
//       return position;
//     } catch (e) {
//       print('Error getting background location: $e');
//       return null;
//     }
//   }
//
//   // Background-compatible API sending
//   static Future<bool> _sendLocationToApiInBackground(
//     Position position,
//     String apiUrl,
//   ) async {
//     try {
//       final prefs = await SharedPreferences.getInstance();
//       final authToken = prefs.getString('auth_token') ?? '';
//       final userId = prefs.getString('user_id') ?? '';
//
//       if (authToken.isEmpty || userId.isEmpty) {
//         print('Auth details missing in background service');
//         return false;
//       }
//
//       final response = await http
//           .post(
//             Uri.parse(apiUrl),
//             headers: {
//               'Authorization': 'Bearer $authToken',
//               'Content-Type': 'application/json',
//             },
//             body: jsonEncode({
//               'latitude': position.latitude,
//               'longitude': position.longitude,
//               'accuracy': position.accuracy,
//               'userId': userId,
//               'timestamp': DateTime.now().toUtc().toIso8601String(),
//             }),
//           )
//           .timeout(Duration(seconds: 30));
//
//       print('Background API Response: ${response.statusCode}');
//       return response.statusCode == 200 || response.statusCode == 201;
//     } catch (e) {
//       print('Error sending location in background: $e');
//       return false;
//     }
//   }
//
//   // IMPROVED: Request permissions with device info checking and better Android 13+ support, added battery optimization for better background reliability
//   Future<bool> requestLocationPermissions({BuildContext? context}) async {
//     print('Requesting location permissions...');
//     try {
//       // Get device info to determine Android version
//       final deviceInfo = DeviceInfoPlugin();
//       late int androidVersion = 0;
//
//       if (Platform.isAndroid) {
//         final androidInfo = await deviceInfo.androidInfo;
//         androidVersion = androidInfo.version.sdkInt;
//         print('Android SDK version: $androidVersion');
//       }
//
//       // Check if location services are enabled
//       bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
//       if (!serviceEnabled) {
//         print('Location services are disabled');
//         if (context != null) {
//           await showDialog(
//             context: context,
//             builder:
//                 (context) => AlertDialog(
//                   title: const Text('Enable Location Services'),
//                   content: const Text(
//                     'Location services are disabled. Please enable them to continue.',
//                   ),
//                   actions: [
//                     TextButton(
//                       onPressed: () async {
//                         Navigator.pop(context);
//                         // Use app_settings for better compatibility
//                         await AppSettings.openAppSettings(
//                           type: AppSettingsType.location,
//                         );
//                       },
//                       child: const Text('Open Settings'),
//                     ),
//                     TextButton(
//                       onPressed: () => Navigator.pop(context),
//                       child: const Text('Cancel'),
//                     ),
//                   ],
//                 ),
//           );
//         } else {
//           Fluttertoast.showToast(
//             msg: 'Please enable location services to continue.',
//             toastLength: Toast.LENGTH_LONG,
//             gravity: ToastGravity.BOTTOM,
//             backgroundColor: Colors.red,
//             textColor: Colors.white,
//           );
//           // Use app_settings instead of Geolocator.openLocationSettings()
//           await AppSettings.openAppSettings(type: AppSettingsType.location);
//         }
//         return false;
//       }
//
//       // Check and request location permissions
//       LocationPermission permission = await Geolocator.checkPermission();
//       if (permission == LocationPermission.denied) {
//         print('Location permission denied, requesting...');
//         permission = await Geolocator.requestPermission();
//         if (permission == LocationPermission.denied) {
//           print('Location permission request denied');
//           Fluttertoast.showToast(
//             msg: 'Location permissions are denied.',
//             toastLength: Toast.LENGTH_LONG,
//             gravity: ToastGravity.BOTTOM,
//             backgroundColor: Colors.red,
//             textColor: Colors.white,
//           );
//           return false;
//         }
//       }
//
//       if (permission == LocationPermission.deniedForever) {
//         print('Location permissions permanently denied');
//         if (context != null) {
//           await showDialog(
//             context: context,
//             builder:
//                 (context) => AlertDialog(
//                   title: const Text('Location Permission Required'),
//                   content: const Text(
//                     'Location permissions are permanently denied. Please enable them in app settings.',
//                   ),
//                   actions: [
//                     TextButton(
//                       onPressed: () async {
//                         Navigator.pop(context);
//                         await AppSettings.openAppSettings();
//                       },
//                       child: const Text('Open Settings'),
//                     ),
//                     TextButton(
//                       onPressed: () => Navigator.pop(context),
//                       child: const Text('Cancel'),
//                     ),
//                   ],
//                 ),
//           );
//         } else {
//           Fluttertoast.showToast(
//             msg:
//                 'Location permissions are permanently denied. Please enable them in settings.',
//             toastLength: Toast.LENGTH_LONG,
//             gravity: ToastGravity.BOTTOM,
//             backgroundColor: Colors.red,
//             textColor: Colors.white,
//           );
//           await AppSettings.openAppSettings();
//         }
//         return false;
//       }
//
//       // For Android, ensure background location permission (LocationPermission.always)
//       if (Platform.isAndroid && permission != LocationPermission.always) {
//         print('Requesting background location permission...');
//         if (context != null) {
//           await showDialog(
//             context: context,
//             builder:
//                 (context) => AlertDialog(
//                   title: const Text('Background Location Required'),
//                   content: const Text(
//                     'For accurate attendance tracking, please select "Allow all the time" in the next screen.',
//                   ),
//                   actions: [
//                     TextButton(
//                       onPressed: () async {
//                         Navigator.pop(context);
//                         permission = await Geolocator.requestPermission();
//                       },
//                       child: const Text('Continue'),
//                     ),
//                   ],
//                 ),
//           );
//         } else {
//           permission = await Geolocator.requestPermission();
//         }
//
//         if (permission != LocationPermission.always) {
//           print('Background location permission not granted');
//           Fluttertoast.showToast(
//             msg: 'Background location permission is required.',
//             toastLength: Toast.LENGTH_LONG,
//             gravity: ToastGravity.BOTTOM,
//             backgroundColor: Colors.red,
//             textColor: Colors.white,
//           );
//           return false;
//         }
//       }
//
//       // For Android 13+ (SDK 33+): Request notification permission
//       if (Platform.isAndroid && androidVersion >= 33) {
//         PermissionStatus notificationStatus =
//             await Permission.notification.status;
//
//         if (!notificationStatus.isGranted) {
//           print('Notification permission not granted, requesting...');
//
//           if (context != null) {
//             await showDialog(
//               context: context,
//               builder:
//                   (context) => AlertDialog(
//                     title: const Text('Notification Permission Required'),
//                     content: const Text(
//                       'Android 13+ requires notification permission for background tracking. This will show a persistent notification while tracking is active.',
//                     ),
//                     actions: [
//                       TextButton(
//                         onPressed: () async {
//                           Navigator.pop(context);
//                           notificationStatus =
//                               await Permission.notification.request();
//                         },
//                         child: const Text('Grant Permission'),
//                       ),
//                       TextButton(
//                         onPressed: () => Navigator.pop(context),
//                         child: const Text('Cancel'),
//                       ),
//                     ],
//                   ),
//             );
//           } else {
//             notificationStatus = await Permission.notification.request();
//           }
//
//           if (!notificationStatus.isGranted) {
//             print('Notification permission denied');
//
//             if (notificationStatus.isPermanentlyDenied) {
//               Fluttertoast.showToast(
//                 msg:
//                     'Notification permission is permanently denied. Please enable it in app settings.',
//                 toastLength: Toast.LENGTH_LONG,
//                 gravity: ToastGravity.BOTTOM,
//                 backgroundColor: Colors.red,
//                 textColor: Colors.white,
//               );
//               await AppSettings.openAppSettings();
//             } else {
//               Fluttertoast.showToast(
//                 msg:
//                     'Notification permission is required for background tracking.',
//                 toastLength: Toast.LENGTH_LONG,
//                 gravity: ToastGravity.BOTTOM,
//                 backgroundColor: Colors.red,
//                 textColor: Colors.white,
//               );
//             }
//             return false;
//           }
//         }
//
//         print('Notification permission granted for Android 13+');
//       }
//
//       // Request to ignore battery optimizations for better background execution (all Android versions)
//       if (Platform.isAndroid) {
//         PermissionStatus batteryStatus =
//             await Permission.ignoreBatteryOptimizations.status;
//         if (!batteryStatus.isGranted) {
//           print('Battery optimization ignore not granted, requesting...');
//           if (context != null) {
//             await showDialog(
//               context: context,
//               builder:
//                   (context) => AlertDialog(
//                     title: const Text('Disable Battery Optimization'),
//                     content: const Text(
//                       'To ensure reliable background tracking, please disable battery optimization for this app.',
//                     ),
//                     actions: [
//                       TextButton(
//                         onPressed: () async {
//                           Navigator.pop(context);
//                           batteryStatus =
//                               await Permission.ignoreBatteryOptimizations
//                                   .request();
//                         },
//                         child: const Text('Grant'),
//                       ),
//                       TextButton(
//                         onPressed: () => Navigator.pop(context),
//                         child: const Text('Cancel'),
//                       ),
//                     ],
//                   ),
//             );
//           } else {
//             batteryStatus =
//                 await Permission.ignoreBatteryOptimizations.request();
//           }
//
//           if (!batteryStatus.isGranted) {
//             print('Battery optimization ignore denied');
//             Fluttertoast.showToast(
//               msg:
//                   'Battery optimization should be disabled for best performance.',
//               toastLength: Toast.LENGTH_LONG,
//               gravity: ToastGravity.BOTTOM,
//               backgroundColor: Colors.orange,
//               textColor: Colors.white,
//             );
//             // Not fatal, proceed anyway
//           }
//         }
//       }
//
//       print('All required permissions granted successfully');
//       return true;
//     } catch (e) {
//       print('Error requesting permissions: $e');
//       Fluttertoast.showToast(
//         msg: 'Error requesting permissions: $e',
//         toastLength: Toast.LENGTH_LONG,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//       return false;
//     }
//   }
//
//   // Get current location
//   Future<Position?> _getCurrentLocation() async {
//     try {
//       print('Fetching current location...');
//       final position = await Geolocator.getCurrentPosition(
//         desiredAccuracy: LocationAccuracy.high,
//         timeLimit: Duration(seconds: 30),
//       );
//       print(
//         'Location fetched: Lat: ${position.latitude}, Lon: ${position.longitude}',
//       );
//       return position;
//     } catch (e) {
//       print('Error getting location: $e');
//       Fluttertoast.showToast(
//         msg: 'Failed to get location: $e',
//         toastLength: Toast.LENGTH_LONG,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//       return null;
//     }
//   }
//
//   // Send location to API
//   Future<bool> _sendLocationToApi(Position position) async {
//     final prefs = await SharedPreferences.getInstance();
//     final authToken = prefs.getString('auth_token') ?? '';
//     final userId = prefs.getString('user_id') ?? '';
//
//     print('Auth token: $authToken, User ID: $userId');
//     if (authToken.isEmpty || userId.isEmpty) {
//       print('Error: Auth token or user ID is missing');
//       Fluttertoast.showToast(
//         msg: 'Authentication details missing.',
//         toastLength: Toast.LENGTH_LONG,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//       return false;
//     }
//
//     try {
//       print(
//         'Sending location to API: Lat: ${position.latitude}, Lon: ${position.longitude}',
//       );
//       final response = await http
//           .post(
//             Uri.parse(_apiUrl),
//             headers: {
//               'Authorization': 'Bearer $authToken',
//               'Content-Type': 'application/json',
//             },
//             body: jsonEncode({
//               'latitude': position.latitude,
//               'longitude': position.longitude,
//               'accuracy': position.accuracy,
//               'userId': userId,
//               'timestamp': DateTime.now().toUtc().toIso8601String(),
//             }),
//           )
//           .timeout(Duration(seconds: 30));
//
//       if (response.statusCode == 200 || response.statusCode == 201) {
//         print(
//           'Location sent to API successfully: Status ${response.statusCode}',
//         );
//         return true;
//       } else {
//         print(
//           'Failed to send location to API: ${response.statusCode} - ${response.body}',
//         );
//         return false;
//       }
//     } catch (e) {
//       print('Error sending location to API: $e');
//       return false;
//     }
//   }
//
//   // Start location tracking (called on clock-in)
//   Future<void> startTracking({String? userId}) async {
//     print('Attempting to start tracking...');
//     if (_isTracking) {
//       print('Tracking already active');
//       Fluttertoast.showToast(
//         msg: 'Location tracking is already active.',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.orange,
//         textColor: Colors.white,
//       );
//       return;
//     }
//
//     // Re-check all permissions before starting
//     bool hasPermission = await requestLocationPermissions();
//     if (!hasPermission) {
//       print('Failed to start tracking: Permissions not granted');
//       return;
//     }
//
//     Position? position = await _getCurrentLocation();
//     if (position != null) {
//       await _sendLocationToApi(position);
//
//       _isTracking = true;
//       final prefs = await SharedPreferences.getInstance();
//       await prefs.setBool('is_tracking', true);
//       await prefs.setString('tracking_user_id', userId ?? '');
//
//       _setupServiceListeners();
//
//       await service.startService();
//
//       _startForegroundTracking();
//
//       print('Tracking started successfully');
//       Fluttertoast.showToast(
//         msg: 'Location tracking started successfully.',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.green,
//         textColor: Colors.white,
//       );
//     } else {
//       print('Failed to start tracking: Could not get initial location');
//       Fluttertoast.showToast(
//         msg: 'Could not get initial location. Please try again.',
//         toastLength: Toast.LENGTH_LONG,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//     }
//   }
//
//   // Setup service event listeners
//   void _setupServiceListeners() {
//     service.on('locationUpdate').listen((event) {
//       if (event != null) {
//         print('Location update received: ${event['timestamp']}');
//         print('Success: ${event['success']}');
//       }
//     });
//
//     service.on('locationError').listen((event) {
//       if (event != null) {
//         print('Location error: ${event['error']} at ${event['timestamp']}');
//       }
//     });
//
//     service.on('serviceStarted').listen((event) {
//       if (event != null) {
//         print('Background service started: ${event['message']}');
//       }
//     });
//   }
//
//   // Start foreground tracking (runs at the same interval for consistency in foreground)
//   void _startForegroundTracking() {
//     _foregroundTimer?.cancel();
//     _foregroundTimer = Timer.periodic(
//       Duration(seconds: _trackingIntervalSeconds),
//       (timer) async {
//         if (!_isTracking) {
//           timer.cancel();
//           return;
//         }
//
//         try {
//           Position? position = await _getCurrentLocation();
//           if (position != null) {
//             await _sendLocationToApi(position);
//             print('Foreground location sent');
//           }
//         } catch (e) {
//           print('Foreground tracking error: $e');
//         }
//       },
//     );
//   }
//
//   // Stop location tracking
//   Future<void> stopTracking() async {
//     print('Attempting to stop tracking...');
//     if (!_isTracking) {
//       print('Tracking not active');
//       Fluttertoast.showToast(
//         msg: 'Location tracking is not active.',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.orange,
//         textColor: Colors.white,
//       );
//       return;
//     }
//
//     _foregroundTimer?.cancel();
//
//     _isTracking = false;
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setBool('is_tracking', false);
//
//     service.invoke('stopService');
//
//     print('Tracking stopped successfully');
//     Fluttertoast.showToast(
//       msg: 'Location tracking stopped.',
//       toastLength: Toast.LENGTH_SHORT,
//       gravity: ToastGravity.BOTTOM,
//       backgroundColor: Colors.green,
//       textColor: Colors.white,
//     );
//   }
//
//   // Update tracking interval
//   Future<void> updateTrackingInterval(int seconds) async {
//     print('Updating tracking interval to $seconds seconds');
//     if (seconds < 30) {
//       print('Invalid interval: $seconds seconds is too short');
//       Fluttertoast.showToast(
//         msg:
//             'Tracking interval must be at least 30 seconds for battery optimization.',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//       );
//       return;
//     }
//
//     _trackingIntervalSeconds = seconds;
//
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setInt('tracking_interval_seconds', seconds);
//
//     if (_isTracking) {
//       service.invoke('updateInterval', {'interval': seconds});
//       // Restart foreground timer with new interval
//       _startForegroundTracking();
//       print('Tracking interval updated in running service');
//     }
//
//     Fluttertoast.showToast(
//       msg: 'Tracking interval updated to $seconds seconds.',
//       toastLength: Toast.LENGTH_SHORT,
//       gravity: ToastGravity.BOTTOM,
//       backgroundColor: Colors.green,
//       textColor: Colors.white,
//     );
//   }
//
//   bool get isTracking => _isTracking;
//   int get trackingInterval => _trackingIntervalSeconds;
// }
