import 'dart:convert';
import 'dart:io';

import 'package:attendance_app/config/env_config.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppVersionService {
  Future<void> syncLoggedInAppVersion() async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token') ?? '';

    if (authToken.isEmpty) {
      return;
    }

    final packageInfo = await PackageInfo.fromPlatform();
    final buildNumber = int.tryParse(packageInfo.buildNumber) ?? 0;

    final payload = {
      'appVersion': packageInfo.version,
      'buildNumber': buildNumber,
      'platform': _platformName,
    };

    final response = await http.post(
      Uri.parse(EnvConfig.buildApiUrl('user/app-version')),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $authToken',
      },
      body: jsonEncode(payload),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'App version sync failed: ${response.statusCode} ${response.body}',
      );
    }
  }

  String get _platformName {
    if (Platform.isAndroid) {
      return 'android';
    }
    if (Platform.isIOS) {
      return 'ios';
    }
    if (Platform.isWindows) {
      return 'windows';
    }
    if (Platform.isMacOS) {
      return 'macos';
    }
    if (Platform.isLinux) {
      return 'linux';
    }
    return 'unknown';
  }
}
