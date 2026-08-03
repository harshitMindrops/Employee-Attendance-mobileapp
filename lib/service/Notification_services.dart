import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;

  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  Future<void> initialize() async {
    // Initialize notification settings for Android
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initializationSettings =
        InitializationSettings(android: androidSettings);
    await _notificationsPlugin.initialize(initializationSettings);

    // Listen for notification updates from the background service
    FlutterBackgroundService().on('updateNotification').listen((event) {
      print('Notification event received: $event');
      if (event != null) {
        print('Updating notification: ${event['title']} - ${event['content']}');
        showNotification(
          title: event['title'] ?? 'Attendance Tracking Active',
          body: event['content'] ?? 'Tracking in progress...',
        );
      } else {
        print('Notification event is null');
      }
    });
  }

  Future<void> showNotification({
    required String title,
    required String body,
  }) async {
    const AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
          'location_tracking_channel',
          'Location Tracking',
          channelDescription: 'Notifications for location tracking service',
          importance: Importance.max,
          priority: Priority.high,
          ongoing: true,
        );
    const NotificationDetails notificationDetails = NotificationDetails(
      android: androidDetails,
    );
    await _notificationsPlugin.show(
      888, // Same ID as foregroundServiceNotificationId in TrackingService
      title,
      body,
      notificationDetails,
    );
  }
}
