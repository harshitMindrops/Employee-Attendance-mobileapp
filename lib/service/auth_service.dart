import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../model/employee_model.dart';
import 'db_service.dart';
import 'face_enrollment_service.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';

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
        final userId = user['id']?.toString() ?? '';
        String faceId = userId;

        final person = EmployeeModel(
          name: user['name']?.toString() ?? 'Unknown',
          faceJpg: null,
          templates: null,
          employeeId: null,
          id: userId,
          phone: user['phone']?.toString(),
          photo: photoUrl,
          shiftTime: shiftTime,
          faceId: faceId,
        );

        await _dbService.insertPerson(person, isSynced: true);
        print('Verification successful, saved user (id/faceId: $userId) to SQLite');

        // Queue gallery enrollment from server photo
        if (photoUrl != null && photoUrl.isNotEmpty && userId.isNotEmpty) {
          _lastLoginFaceId   = userId;
          _lastLoginPhotoUrl = photoUrl;
        }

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

            String? apiFaceId = user['face_id']?.toString() ?? user['faceId']?.toString();
            String? photoUrl = user['photo']?.toString();

            if (existingPerson == null ||
                existingPerson.photo == null ||
                existingPerson.photo!.isEmpty ||
                (apiFaceId != null && apiFaceId.isNotEmpty && existingPerson.faceId != apiFaceId)) {
              String? effectivePhoto = (photoUrl != null && photoUrl.isNotEmpty)
                  ? photoUrl
                  : existingPerson?.photo;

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
                photo: effectivePhoto,
                shiftTime: user['shift_time']?.toString(),
                faceId: apiFaceId ?? existingPerson?.faceId,
              );

              if (existingPerson == null) {
                await _dbService.insertPerson(person, isSynced: true);
                print('Inserted new user to SQLite with faceId: ${person.faceId}');
              } else {
                await _dbService.updatePerson(person);
                print('Updated user in SQLite with faceId: ${person.faceId}');
              }
            } else {
              print('User data up to date in SQLite for user: $userId');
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

  /// Pending face enrollment data set after a successful OTP login.
  /// Consumed by [enrollUserFace].
  static String? _lastLoginFaceId;
  static String? _lastLoginPhotoUrl;

  /// Enroll the logged-in user's face in the local SDK gallery.
  ///
  /// Call this from the UI layer right after [verifyOtp] returns `true`.
  /// Shows a "Loading face data..." dialog while the enrollment runs, then
  /// shows a retry dialog if ML Kit cannot detect a face in the server photo.
  ///
  /// Safe to call even when photo/faceId are absent — returns immediately.
  static Future<void> enrollUserFace(BuildContext context) async {
    final faceId   = _lastLoginFaceId;
    final photoUrl = _lastLoginPhotoUrl;
    _lastLoginFaceId   = null;
    _lastLoginPhotoUrl = null;

    if (faceId == null || faceId.isEmpty) return;
    if (photoUrl == null || photoUrl.isEmpty) {
      debugPrint('[AuthService] enrollUserFace — no photo URL, skipping.');
      return;
    }

    // Show loading dialog
    if (context.mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text('Loading face data...')),
            ],
          ),
        ),
      );
    }

    final result = await FaceEnrollmentService.enrollFromUrl(
      photoUrl: photoUrl,
      faceId:   faceId,
    );

    // Dismiss loading dialog
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    if (result.success) {
      debugPrint('[AuthService] enrollUserFace ✓ faceId=$faceId');
      Fluttertoast.showToast(
        msg: 'Face data synced successfully!',
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.green,
        textColor: Colors.white,
      );
    } else if (!result.success && context.mounted) {
      Fluttertoast.showToast(
        msg: result.errorMessage ?? 'Face data sync failed.',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
      // Show retry dialog
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Face Setup Failed'),
          content: Text(
            '${result.errorMessage}\n\n'
            'You can still log in, but face recognition may not work until your '
            'photo is updated by HR.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Skip'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0A683A),
              ),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await enrollUserFace(context); // retry
              },
              child: const Text('Retry', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
    }
  }

  /// Ensure the logged-in user's face is enrolled in the local SDK gallery.
  ///
  /// Called on every app open from [bottomNavBar.initState].
  /// • If [userId] is already in the gallery → silent no-op (fast path).
  /// • If not → shows "Loading face data..." dialog, downloads photo from
  ///   server/SQLite, enrolls into gallery, then shows success/failure toast.
  ///
  /// Safe to call repeatedly — the gallery check prevents redundant downloads.
  static Future<void> ensureUserFaceEnrolled(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('user_id') ?? '';
    if (userId.isEmpty) return;

    // Fast path: check if already enrolled in the local gallery
    final identityService = await FaceEnrollmentService.getIdentityService();
    if (identityService.registeredFaceIds.contains(userId)) {
      debugPrint('[AuthService] ensureUserFaceEnrolled — already enrolled: $userId');
      return;
    }

    debugPrint('[AuthService] ensureUserFaceEnrolled — not in gallery, fetching photo for $userId');

    // Try to get photo URL from SQLite first, fallback to SharedPreferences
    String? photoUrl;
    try {
      final db = DbService();
      await db.init();
      final person = await db.getPersonById(userId);
      photoUrl = person?.photo;
    } catch (e) {
      debugPrint('[AuthService] ensureUserFaceEnrolled — SQLite read error: $e');
    }

    if (photoUrl == null || photoUrl.isEmpty) {
      debugPrint('[AuthService] ensureUserFaceEnrolled — no photo URL, skipping.');
      return;
    }

    // Show loading dialog
    if (context.mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text('Loading face data...')),
            ],
          ),
        ),
      );
    }

    final result = await FaceEnrollmentService.enrollFromUrl(
      photoUrl: photoUrl,
      faceId: userId,
    );

    // Dismiss loading dialog
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    if (result.success) {
      debugPrint('[AuthService] ensureUserFaceEnrolled ✓ faceId=$userId');
      Fluttertoast.showToast(
        msg: 'Face data loaded successfully!',
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.green,
        textColor: Colors.white,
      );
    } else if (context.mounted) {
      debugPrint('[AuthService] ensureUserFaceEnrolled ✗ ${result.errorMessage}');
      Fluttertoast.showToast(
        msg: result.errorMessage ?? 'Face data sync failed.',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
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
