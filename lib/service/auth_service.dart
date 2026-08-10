import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../model/employee_model.dart';
import 'db_service.dart';

class AuthService {
  final DbService _dbService = DbService();

  /// Send OTP to phone number
  Future<String> sendPhoneNumber(String phone) async {
    final url = Uri.parse(EnvConfig.buildApiUrl('send-otp'));
    final response = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'phone': phone}),
    );

    debugPrint("Send phone number: ${response.statusCode}-${response.body}");

    if (response.statusCode != 200) {
      throw Exception(response.body);
    }

    final data = jsonDecode(response.body);
    return data['message'] ?? 'OTP sent successfully';
  }

  /// Verify OTP and login - Modified for single user
  Future<bool> verifyOtp(
    String phone,
    String otp, {
    required String baseUrl,
  }) async {
    try {
      final url = Uri.parse(
        EnvConfig.buildApiUrl("verify-otp"),
      );
      print('Request URL: $url');
      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'phone': phone, 'otp': otp}),
          )
          .timeout(Duration(seconds: 10));

      print('Verify OTP Phone: $phone, OTP: $otp');
      print('Verify OTP Status: ${response.statusCode}');
      print('Verify OTP Response: ${response.body}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // final user = data['employee'];
        final user = data['user'];
        final token = data['token'];

        if (user == null || token == null) {
          print('Error: Missing user or token in response');
          Fluttertoast.showToast(
            msg: 'Invalid response from server. Please try again.',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red,
            textColor: Colors.white,
          );
          return false;
        }

        print('User object: $user');

        // Save auth_token and permissions to SharedPreferences
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('auth_token', token);
        await prefs.setString(
          'user_name',
          user['name']?.toString() ?? 'Unknown',
        );
        await prefs.setString('user_phone', user['phone']?.toString() ?? phone);
        await prefs.setString('user_id', user['id']?.toString() ?? '');
        await prefs.setString('role', user['role']?.toString() ?? '');
        await prefs.setString('siteName', user['siteName']?.toString() ?? '');

        final List<String> appPermissions = List<String>.from(
          user['permissions']?['app'] ?? [],
        );
        await prefs.setStringList('user_app_permissions', appPermissions);

        // Clear any existing user data and save new user data to SQLite
        await _dbService.deleteAllPersons();

        String? photoUrl = user['photo']?.toString();
        String? shiftTime = user['shift_time']?.toString();

        final person = EmployeeModel(
          name: user['name']?.toString() ?? 'Unknown',
          faceJpg: null, // Face extraction will be done in init_screen.dart
          templates: null,
          employeeId: null, // Will be set after clock-in if needed
          id: user['id']?.toString(),
          phone: user['phone']?.toString(),
          photo: photoUrl,
          shiftTime: shiftTime,
        );

        await _dbService.insertPerson(person, isSynced: true);
        print('Verification successful, saved user to SQLite');
        return true;
      } else {
        print('Verification failed with status: ${response.statusCode}');
        if (response.statusCode == 404) {
          print(
            'Error: API endpoint not found. Check baseUrl or endpoint path.',
          );
        }

        Fluttertoast.showToast(
          msg: 'OTP verification failed. Please try again.',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
        return false;
      }
    } catch (e) {
      print('Verify OTP error: $e');
      Fluttertoast.showToast(
        msg: 'Error during OTP verification: $e',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.red,
        textColor: Colors.white,
      );
      return false;
    }
  }

  Future<Map<String, dynamic>?> fetchAppPermission() async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token') ?? '';

    if (authToken.isEmpty) {
      print("No auth token found in SharedPreferences");
      return null;
    }

    print("Fetch auth token: $authToken");
    final url = Uri.parse(
      EnvConfig.buildApiUrl("user/validate"),
    );

    try {
      final response = await http.get(
        url,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $authToken",
        },
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        debugPrint(
          "Permission Auth: ${response.statusCode} - ${response.body}",
        );

        // Extract permissions and allow_login
        final permissions = data['permissions']?['app'];
        final allowLogin = data['user']['allow_login'] as bool?;

        if (permissions != null && permissions is List) {
          // Extract user data
          final user = data['user'];
          if (user != null) {
            // Check if photo exists in SQLite
            final userId = prefs.getString('user_id') ?? '';
            final existingPerson = await _dbService.getPersonById(userId);

            if (existingPerson == null ||
                existingPerson.photo == null ||
                existingPerson.photo!.isEmpty) {
              // Photo is missing, fetch from API response
              String? photoUrl = user['photo']?.toString();
              if (photoUrl != null && photoUrl.isNotEmpty) {
                // Update or insert user with photo in SQLite
                //
                // IMPORTANT: `updatePerson` replaces the ENTIRE row (see
                // DbService.updatePerson — ConflictAlgorithm.replace). This
                // block only has a photo URL to add, so it must carry over
                // the employee's already-enrolled face data (faceJpg,
                // templates, faceId, employeeId) from `existingPerson`
                // rather than hardcoding null — otherwise a routine
                // permission/photo refresh silently wipes their registered
                // face and they get treated as never-enrolled on the next
                // clock-in/out.
                final person = EmployeeModel(
                  name:
                      user['name']?.toString() ??
                      prefs.getString('user_name') ??
                      'Unknown',
                  faceJpg: existingPerson?.faceJpg,
                  templates: existingPerson?.templates,
                  employeeId: existingPerson?.employeeId,
                  id: userId,
                  phone:
                      user['phone']?.toString() ??
                      prefs.getString('user_phone') ??
                      '',
                  photo: photoUrl,
                  shiftTime: user['shift_time']?.toString(),
                  faceId: existingPerson?.faceId,
                );

                if (existingPerson == null) {
                  // Insert new person
                  await _dbService.insertPerson(person, isSynced: true);
                  print('Inserted new user with photo to SQLite');
                } else {
                  // Update existing person with photo
                  await _dbService.updatePerson(person);
                  print('Updated user with photo in SQLite');
                }
              } else {
                print('No photo URL found in API response');
              }
            } else {
              print('Photo already exists in SQLite for user: $userId');
            }
          } else {
            print('No user data found in API response');
          }

          return {
            'permissions': List<String>.from(permissions),
            'allow_login': allowLogin, // Default to true if null
          };
        } else {
          print("No valid app permissions found in response: ${response.body}");
          return null;
        }
      } else if (response.statusCode == 403) {
        print("Auth API failed: ${response.body} (Forbidden)");
        return null;
      } else if (response.statusCode == 401) {
        print("Auth API failed: ${response.body} (Unauthorized)");
        return null;
      } else {
        print("Auth API failed: ${response.statusCode} - ${response.body}");
        return null;
      }
    } catch (e) {
      print("Error fetching permissions: $e");
      return null;
    }
  }

  /// Get stored token
  Future<String?> getAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('auth_token');
  }

  /// Sign out
  Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await _dbService.deleteAllPersons();
  }
}
