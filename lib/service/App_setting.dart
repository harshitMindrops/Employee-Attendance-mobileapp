import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AppSettingsService {
  String get baseUrl => EnvConfig.apiBaseUrl;

  Future<Map<String, String>?> fetchAllSettingsFromApi() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token') ?? '';

      if (authToken.isEmpty) {
        print('Auth token missing.');
        return null;
      }

      final response = await http.get(
        Uri.parse('$baseUrl/app-settings/all'),
        headers: {
          'Authorization': 'Bearer $authToken',
          'Content-Type': 'application/json',
        },
      );

      print('API raw response: ${response.body}');

      if (response.statusCode != 200) {
        print('Failed to fetch app settings: ${response.statusCode}');
        return null;
      }

      final data = jsonDecode(response.body);
      if (data is! Map || data['data'] is! List) {
        print('Unexpected API response structure.');
        return null;
      }

      final List<dynamic> settingsList = data['data'] as List<dynamic>;
      final Map<String, String> settings = {};

      for (final item in settingsList) {
        if (item is Map && item['key'] != null && item['value'] != null) {
          settings[item['key'].toString()] = item['value'].toString();
        }
      }

      return settings;
    } catch (e, st) {
      print('Error fetching app settings: $e');
      print(st);
      return null;
    }
  }

  Future<int?> fetchTrackingIntervalFromApi() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final settings = await fetchAllSettingsFromApi();
      if (settings == null) {
        return null;
      }

      final intervalValue = settings['location_log_interval'];
      if (intervalValue == null) {
        print('location_log_interval key not found in API response.');
        return null;
      }

      final intervalMinutes = int.tryParse(intervalValue) ?? 5;
      await prefs.setInt('tracking_interval_seconds', intervalMinutes * 60);
      return intervalMinutes * 60;
    } catch (e, st) {
      print('Error fetching tracking interval: $e');
      print(st);
    }
    return null;
  }
}
