import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:google_fonts/google_fonts.dart';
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
  static bool _isFaceSyncInProgress = false;

  /// Enroll the logged-in user's face in the local SDK gallery.
  ///
  /// Modern, themed face sync loading dialog
  static void _showFaceSyncLoadingDialog(
    BuildContext context, {
    String title = 'Setting Up Face Recognition',
    String subtitle = 'Downloading secure photo & generating AI face embeddings...',
  }) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF5097C9).withValues(alpha: 0.18),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Animated badge with spinner
                Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 76,
                      height: 76,
                      child: CircularProgressIndicator(
                        strokeWidth: 3.5,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF5097C9),
                        ),
                        backgroundColor: const Color(0xFF5097C9).withValues(alpha: 0.15),
                      ),
                    ),
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F8FB),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFDCE8F1),
                          width: 1.5,
                        ),
                      ),
                      child: const Icon(
                        Icons.face_retouching_natural_rounded,
                        color: Color(0xFF5097C9),
                        size: 28,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF182D3B),
                    letterSpacing: -0.3,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w400,
                    height: 1.45,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                // Security & Privacy Chip
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4F8FB),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFDCE8F1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.verified_user_rounded,
                        size: 13,
                        color: Color(0xFF5097C9),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Secure AI Biometric Setup',
                        style: GoogleFonts.poppins(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF5097C9),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Call this from the UI layer right after [verifyOtp] returns `true`.
  /// Shows a modern face sync dialog while enrollment runs.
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

    if (_isFaceSyncInProgress) {
      debugPrint('[AuthService] enrollUserFace — sync already in progress, skipping duplicate.');
      return;
    }

    final identityService = await FaceEnrollmentService.getIdentityService();
    if (identityService.registeredFaceIds.contains(faceId)) {
      debugPrint('[AuthService] enrollUserFace — already enrolled: $faceId, skipping.');
      return;
    }

    _isFaceSyncInProgress = true;
    bool dialogShown = false;
    try {
      // Show loading dialog
      if (context.mounted) {
        dialogShown = true;
        _showFaceSyncLoadingDialog(
          context,
          title: 'Syncing Face Recognition',
          subtitle: 'Downloading secure photo & generating AI face embeddings...',
        );
      }

      final result = await FaceEnrollmentService.enrollFromUrl(
        photoUrl: photoUrl,
        faceId:   faceId,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () => EnrollmentResult.fail('Face sync timed out. Please check your internet connection.'),
      );

      // Dismiss loading dialog immediately
      if (dialogShown && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogShown = false;
      }

      if (result.success) {
        debugPrint('[AuthService] enrollUserFace ✓ faceId=$faceId');
        Fluttertoast.showToast(
          msg: 'Face data synced successfully!',
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: const Color(0xFF5097C9),
          textColor: Colors.white,
        );
      } else if (context.mounted) {
        // Show modern retry dialog
        showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 28),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 28,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.orange,
                      size: 36,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Face Sync Issue',
                    style: GoogleFonts.poppins(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF182D3B),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${result.errorMessage}\n\nYou can still log in, but face recognition may require your photo to be updated by HR.',
                    style: GoogleFonts.poppins(
                      fontSize: 12.5,
                      color: Colors.grey.shade600,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            'Skip',
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF5097C9),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await enrollUserFace(context); // retry
                          },
                          child: Text(
                            'Retry',
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }
    } catch (e, st) {
      debugPrint('[AuthService] enrollUserFace error: $e\n$st');
    } finally {
      if (dialogShown && context.mounted) {
        try {
          Navigator.of(context, rootNavigator: true).pop();
        } catch (_) {}
      }
      _isFaceSyncInProgress = false;
    }
  }

  /// Ensure the logged-in user's face is enrolled in the local SDK gallery.
  ///
  /// Called on every app open from [bottomNavBar.initState].
  /// • If [userId] is already in the gallery → silent no-op (fast path).
  /// • If not → shows modern face sync dialog, downloads photo from
  ///   server/SQLite, enrolls into gallery, then shows success/failure toast.
  static Future<void> ensureUserFaceEnrolled(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('user_id') ?? '';
    if (userId.isEmpty) return;

    if (_isFaceSyncInProgress) {
      debugPrint('[AuthService] ensureUserFaceEnrolled — sync already in progress, skipping duplicate.');
      return;
    }

    // Fast path: check if already enrolled in the local gallery
    final identityService = await FaceEnrollmentService.getIdentityService();
    if (identityService.registeredFaceIds.contains(userId)) {
      debugPrint('[AuthService] ensureUserFaceEnrolled — already enrolled: $userId');
      return;
    }

    _isFaceSyncInProgress = true;
    bool dialogShown = false;
    try {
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
        dialogShown = true;
        _showFaceSyncLoadingDialog(
          context,
          title: 'Syncing Face Recognition',
          subtitle: 'Preparing biometric authentication profile for offline and online recognition...',
        );
      }

      final result = await FaceEnrollmentService.enrollFromUrl(
        photoUrl: photoUrl,
        faceId: userId,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () => EnrollmentResult.fail('Face sync timed out. Please check your internet connection.'),
      );

      // Dismiss loading dialog immediately
      if (dialogShown && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogShown = false;
      }

      if (result.success) {
        debugPrint('[AuthService] ensureUserFaceEnrolled ✓ faceId=$userId');
        Fluttertoast.showToast(
          msg: 'Face data synced successfully!',
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: const Color(0xFF5097C9),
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
    } catch (e, st) {
      debugPrint('[AuthService] ensureUserFaceEnrolled error: $e\n$st');
    } finally {
      if (dialogShown && context.mounted) {
        try {
          Navigator.of(context, rootNavigator: true).pop();
        } catch (_) {}
      }
      _isFaceSyncInProgress = false;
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
