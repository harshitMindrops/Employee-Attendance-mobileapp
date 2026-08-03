import 'dart:convert';

import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keys for pending install state in SharedPreferences.
const String _keyPendingInstall = 'update_pending_install';
const String _keyPendingVersion = 'update_pending_version';

/// Checks whether the pending install flag is set.
Future<bool> hasPendingInstall() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_keyPendingInstall) ?? false;
}

/// Returns the pending version if installer was opened but not confirmed yet.
Future<String?> getPendingInstallVersion() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_keyPendingVersion);
}

/// Call when the installer is opened. Stores the pending version for resume check.
Future<void> setPendingInstall(String version) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_keyPendingInstall, true);
  await prefs.setString(_keyPendingVersion, version);
}

/// Clears the pending install flag.
Future<void> clearPendingInstall() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(_keyPendingInstall);
  await prefs.remove(_keyPendingVersion);
}

/// Compares two semver-style version strings. Returns true if current >= latest.
bool _isVersionEqualOrNewer(String current, String latest) {
  try {
    final currParts = current.split('.').map(int.parse).toList();
    final latestParts = latest.split('.').map(int.parse).toList();
    final len = currParts.length > latestParts.length ? currParts.length : latestParts.length;
    for (int i = 0; i < len; i++) {
      final c = i < currParts.length ? currParts[i] : 0;
      final l = i < latestParts.length ? latestParts[i] : 0;
      if (c > l) return true;
      if (c < l) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Fetches the latest version from the version API.
Future<String?> fetchLatestVersion() async {
  try {
    final base = EnvConfig.baseUrl.endsWith('/')
        ? EnvConfig.baseUrl.substring(0, EnvConfig.baseUrl.length - 1)
        : EnvConfig.baseUrl;
    final url = '$base/api/files/version/version.json';
    final response = await http.get(Uri.parse(url));
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['versionName'] as String?;
    }
  } catch (e) {
    print('UpdateResumeChecker: failed to fetch latest version: $e');
  }
  return null;
}

/// Call when the app resumes. If a pending install was recorded, re-checks
/// the version and shows "Update installed" or "Installation pending".
Future<void> checkPendingInstallOnResume(BuildContext context) async {
  if (!context.mounted) return;

  final prefs = await SharedPreferences.getInstance();
  final pending = prefs.getBool(_keyPendingInstall) ?? false;
  if (!pending) return;

  // Clear flag so we only show the message once per resume
  await clearPendingInstall();

  try {
    final packageInfo = await PackageInfo.fromPlatform();
    final currentVersion = packageInfo.version;
    final latestVersion = await fetchLatestVersion();

    if (latestVersion == null) return;

    if (_isVersionEqualOrNewer(currentVersion, latestVersion)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Update installed! You\'re on the latest version.'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Installation pending - please tap Install in the system screen to complete the update.',
              style: const TextStyle(fontSize: 14),
            ),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  } catch (e) {
    print('UpdateResumeChecker: error: $e');
  }
}
