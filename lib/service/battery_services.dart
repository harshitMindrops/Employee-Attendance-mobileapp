import 'package:flutter/services.dart';

class BatteryOptimization {
  static const platform = MethodChannel('com.example.app/battery_optimization');

  static Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      final bool result = await platform.invokeMethod(
        'isIgnoringBatteryOptimizations',
      );
      return result;
    } catch (e) {
      return false;
    }
  }

  static Future<void> requestDisableBatteryOptimization() async {
    try {
      await platform.invokeMethod('requestDisableBatteryOptimization');
    } catch (e) {
      print('Error requesting battery optimization: $e');
    }
  }
}
