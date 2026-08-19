import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/utils/api_error_helper.dart';
import 'package:attendance_app/utils/attendance_submit_result.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../model/employee_model.dart';
import '../../service/Tracking Service.dart';
import '../../service/db_service.dart';
import '../../service/face_enrollment_service.dart';
import '../init_screen.dart';

class FaceRecognitionClockOut extends StatefulWidget {
  final EmployeeModel user;
  const FaceRecognitionClockOut({super.key, required this.user});

  @override
  State<FaceRecognitionClockOut> createState() => _FaceRecognitionClockOutState();
}

class _FaceRecognitionClockOutState extends State<FaceRecognitionClockOut> {
  bool _recognized = false;
  String _clockTime = "";
  bool _isSubmitting = false;
  String? _apiError;
  String? _userStoredFaceId;

  bool _loadingFaceId = true;
  Uint8List? _storedFaceJpg;
  String? _storedPhotoUrl;
  Uint8List? _capturedImageJpeg;
  double? _matchScore;
  bool? _isNewFaceRegistration;

  @override
  void initState() {
    super.initState();
    _loadUserFaceId();
  }

  Future<void> _loadUserFaceId() async {
    final db = DbService();
    await db.init();
    final person = await db.getPersonById(widget.user.id ?? '');
    String? faceId;
    Uint8List? faceJpg;
    String? photoUrl;

    if (person != null && person.faceId != null && person.faceId!.isNotEmpty) {
      faceId = person.faceId;
      faceJpg = person.faceJpg;
      photoUrl = person.photo;
    } else if (widget.user.faceId != null && widget.user.faceId!.isNotEmpty) {
      faceId = widget.user.faceId;
      faceJpg = widget.user.faceJpg;
      photoUrl = widget.user.photo;
    } else if (widget.user.id != null && widget.user.id!.isNotEmpty) {
      faceId = widget.user.id;
      faceJpg = person?.faceJpg ?? widget.user.faceJpg;
      photoUrl = person?.photo ?? widget.user.photo;
    } else if (person != null && person.id != null && person.id!.isNotEmpty) {
      faceId = person.id;
      faceJpg = person.faceJpg;
      photoUrl = person.photo;
    }

    if (photoUrl == null || photoUrl.isEmpty) {
      photoUrl = person?.photo ?? widget.user.photo;
    }

    // Pre-warm: ensure gallery is fully loaded from SharedPreferences before
    // FlutterFaceLiveness mounts its own FaceIdentityService (unawaited init).
    // Fixes race condition where first-login enrollment appears successful but
    // ClockOut immediately fails with "face not registered".
    await FaceEnrollmentService.getIdentityService();

    // Legacy face data (templates blob) is not compatible with the new face_id flow.
    if (mounted) {
      setState(() {
        _userStoredFaceId = faceId;
        _storedFaceJpg = faceJpg;
        _storedPhotoUrl = photoUrl;
        _loadingFaceId = false;
      });
      if (faceId == null || faceId.isEmpty) {
        Fluttertoast.showToast(
          msg: "Face not registered. Please contact HR to register your face.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.orange,
          textColor: Colors.white,
        );
      }
    }
  }

  Future<void> _handleLivenessSuccess(LivenessResult result) async {
    if (_recognized || _isSubmitting) return;

    final faceId = result.faceId;
    print('FlutterFaceLiveness success! Session: ${result.sessionId}, FaceId: $faceId, matchScore: ${result.faceMatchScore}');

    if (_userStoredFaceId == null || _userStoredFaceId!.isEmpty) {
      _handleLivenessFailed(
        "Face not registered. Please contact HR to register your face.",
      );
      return;
    } else {
      if (faceId == null || faceId != _userStoredFaceId) {
        _handleLivenessFailed(
          "Face does not match ${widget.user.name}'s registered face. Attendance not marked.",
        );
        return;
      }
    }

    final clockOutTime = DateTime.now().toIso8601String();

    if (mounted) {
      setState(() {
        _recognized = true;
        _clockTime = "Clocked Out: ${clockOutTime.substring(11, 19)}";
        _capturedImageJpeg = result.capturedImageJpeg;
        _matchScore = result.faceMatchScore;
        _isNewFaceRegistration = result.isFaceIdNew;
      });
    }
  }

  void _handleLivenessFailed(String reason) {
    print('Liveness failed: $reason');
    if (mounted) {
      Fluttertoast.showToast(
        msg: reason,
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
    }
  }

  void _goBackToAttendance() {
    if (mounted) {
      Navigator.pop(context);
    }
  }

  void _loadPermission() async {
    final prefs = await SharedPreferences.getInstance();
    List<String>? localPermissions = prefs.getStringList('user_app_permissions');
    final String? role = prefs.getString('role');

    int? selectedIndex;
    if (localPermissions != null) {
      if (localPermissions.contains('Enrollment') &&
          localPermissions.contains('Attendance')) {
        if (role == 'EMPLOYEE') {
          selectedIndex = 1;
        } else {
          selectedIndex = 2;
        }
      } else if (localPermissions.contains('Attendance')) {
        selectedIndex = 0;
      }
    }

    navigateToHomeScreen(selectedIndex: selectedIndex);
  }

  void navigateToHomeScreen({int? selectedIndex = 0}) {
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (context) => bottomNavBar(selectedIndex: selectedIndex),
        ),
        (route) => false,
      );
    }
  }

  Future<bool> isOnline() async {
    var connectivityResult = await Connectivity().checkConnectivity();
    return !connectivityResult.contains(ConnectivityResult.none);
  }

  Future<AttendanceSubmitResult> submitClockOutAttendance(
    EmployeeModel user,
    String clockOutTime,
  ) async {
    final db = DbService();
    await db.init();

    final prefs = await SharedPreferences.getInstance();
    final fallbackId = (user.id != null && user.id!.isNotEmpty && user.id != 'unknown')
        ? user.id!
        : ((user.employeeId != null && user.employeeId!.isNotEmpty)
            ? user.employeeId!
            : (prefs.getString('user_id') ?? 'unknown'));
    final name = user.name.isNotEmpty ? user.name : (prefs.getString('user_name') ?? '');
    final date = prefs.getString('clock_in_date') ?? clockOutTime.substring(0, 10);
    final createdById = prefs.getString('user_id') ?? fallbackId;

    bool isConnected = await isOnline();

    if (isConnected) {
      try {
        final authToken = prefs.getString('auth_token') ?? '';
        final payload = {
          "attendance": false,
          "userId": fallbackId,
          "name": name,
          "clockOut": DateTime.parse(clockOutTime).toUtc().toIso8601String(),
          "Date": date,
          "clockOutCreatedById": createdById,
        };

        final response = await http
            .post(
              Uri.parse(EnvConfig.buildApiUrl("attendence")),
              headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer $authToken",
              },
              body: jsonEncode(payload),
            )
            .timeout(kAttendanceTimeout);

        if (response.statusCode == 200 || response.statusCode == 201) {
          await prefs.setBool('isClockedIn', false);
          await prefs.remove('attendance_id');
          await prefs.remove('clock_in_date');

          // Save to local SQLite with synced = 1
          await db.insertOrUpdateAttendance(
            employeeId: fallbackId,
            name: name,
            timestamp: clockOutTime,
            date: date,
            isClockIn: false,
            synced: 1,
          );

          try {
            await TrackingService().stopTracking();
            Fluttertoast.showToast(
              msg: "Clock-out successful!",
              toastLength: Toast.LENGTH_LONG,
              gravity: ToastGravity.BOTTOM,
              backgroundColor: Colors.green,
              textColor: Colors.white,
            );
          } catch (e) {
            print('Tracking stop error: $e');
          }

          return AttendanceSubmitResult.succeeded();
        }

        String errorMessage = 'Clock-out failed. Please try again.';
        try {
          final errorBody = jsonDecode(response.body);
          if (errorBody is Map && errorBody['message'] != null) {
            errorMessage = errorBody['message'].toString();
          } else if (errorBody is Map && errorBody['error'] != null) {
            errorMessage = errorBody['error'].toString();
          }
        } catch (_) {
          errorMessage =
              'Clock-out failed (status ${response.statusCode}). Please try again.';
        }
        return AttendanceSubmitResult.failed(errorMessage);
      } on TimeoutException {
        print('Clock-out request timed out, saving locally offline.');
      } on SocketException {
        print('No network during clock-out, saving locally offline.');
      } catch (e) {
        print('API call failed ($e), falling back to offline storage.');
      }
    }

    await prefs.setBool('isClockedIn', false);
    await prefs.remove('attendance_id');
    await prefs.remove('clock_in_date');

    await db.insertOrUpdateAttendance(
      employeeId: fallbackId,
      name: name,
      timestamp: clockOutTime,
      date: date,
      isClockIn: false,
      synced: 0,
    );

    try {
      await TrackingService().stopTracking();
    } catch (e) {
      print('Tracking stop error offline: $e');
    }

    Fluttertoast.showToast(
      msg: "Clock-out stored locally (offline mode).",
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      backgroundColor: Colors.blue,
      textColor: Colors.white,
    );
    return AttendanceSubmitResult.storedLocally();
  }

  void _handleRetake() {
    setState(() {
      _recognized = false;
      _clockTime = "";
      _capturedImageJpeg = null;
      _matchScore = null;
      _isNewFaceRegistration = null;
      _apiError = null;
    });
  }

  void _handleConfirm() async {
    setState(() {
      _isSubmitting = true;
      _apiError = null;
    });

    final clockOutTime = DateTime.now().toIso8601String();
    final result = await submitClockOutAttendance(widget.user, clockOutTime);

    if (!mounted) return;

    setState(() {
      _isSubmitting = false;
      if (!result.success) {
        _apiError = result.errorMessage;
      }
    });

    if (result.success && mounted) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) {
          _loadPermission();
        }
      });
    }
  }

  void _handleRetry() {
    _handleConfirm();
  }

  Widget _buildMatchComparison() {
    final scanned = _capturedImageJpeg;
    final stored  = _storedFaceJpg;
    final photoUrl = _storedPhotoUrl;
    if (scanned == null && stored == null && photoUrl == null) {
      return const SizedBox.shrink();
    }

    Widget photoTile(String label, Widget child) => Column(
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey[700]!),
              ),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
            const SizedBox(height: 6),
            Text(label,
                style: TextStyle(fontSize: 12, color: Colors.grey[400])),
          ],
        );

    Widget photoOrPlaceholder(Uint8List? bytes, String? url) {
      if (bytes != null && bytes.isNotEmpty) {
        return Image.memory(bytes, fit: BoxFit.cover);
      }
      if (url != null && url.isNotEmpty) {
        return CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          placeholder: (context, url) => const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          errorWidget: (context, url, error) => Container(
            color: Colors.grey[850],
            child: const Icon(Icons.person, color: Colors.grey, size: 40),
          ),
        );
      }
      return Container(
        color: Colors.grey[850],
        child: const Icon(Icons.person, color: Colors.grey, size: 40),
      );
    }

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            photoTile('Scanned now', photoOrPlaceholder(scanned, null)),
            const SizedBox(width: 24),
            photoTile('On record', photoOrPlaceholder(stored, photoUrl)),
          ],
        ),
        const SizedBox(height: 16),
        if (_isNewFaceRegistration == true)
          const Text(
            'New face registered',
            style: TextStyle(color: Colors.amber, fontSize: 14),
          )
        else if (_matchScore != null)
          Text(
            '${(_matchScore! * 100).toStringAsFixed(2)}% matched',
            style: const TextStyle(
              color: Colors.greenAccent,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _goBackToAttendance();
        }
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        leading: IconButton(
          onPressed: _goBackToAttendance,
          icon: const Icon(Icons.cancel_outlined, color: Colors.white),
        ),
        title: const Text(
          'Face Recognition - Clock Out',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        toolbarHeight: 70,
        centerTitle: true,
        backgroundColor: Colors.black,
        elevation: 0,
      ),
      body: Stack(
        children: [
          // 1. FlutterFaceLiveness Component
          if (!_recognized && _loadingFaceId)
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          if (!_recognized && !_loadingFaceId)
            FlutterFaceLiveness(
              actions: const [LivenessAction.blink],
              config: LivenessConfig(
                enableFaceId: true,
                faceIdMode: FaceIdMode.verificationOnly,
                faceIdSimilarityThreshold: 0.78,
                enableAntiSpoof: true,
                enableVideoReplayDetection: false,
                videoReplayThreshold: 0.15,
                themeMode: ThemeMode.dark,
                showDebugOverlay: false,
              ),
              onSuccess: _handleLivenessSuccess,
              onFailed: _handleLivenessFailed,
            ),

          // 2. Recognition Confirmation Overlay
          if (_recognized)
            Container(
              width: double.infinity,
              height: double.infinity,
              color: Colors.black,
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 50),
                      Container(
                        padding: const EdgeInsets.all(16.0),
                        decoration: const BoxDecoration(
                          color: Colors.green,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check,
                          color: Colors.white,
                          size: 48,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        widget.user.name,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _clockTime.isNotEmpty
                            ? _clockTime
                            : "Clocked Out: --:--:--",
                        style: TextStyle(
                          fontSize: 18,
                          color: Colors.grey[400],
                        ),
                      ),
                      const SizedBox(height: 30),
                      _buildMatchComparison(),
                      const SizedBox(height: 30),
                      if (_apiError != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.redAccent),
                          ),
                          child: Text(
                            _apiError!,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontSize: 14,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          ElevatedButton(
                            onPressed: _isSubmitting ? null : _handleRetake,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.grey[800],
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12.0),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(Icons.refresh),
                                SizedBox(width: 8),
                                Text(
                                  'Retake',
                                  style: TextStyle(fontSize: 16),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            onPressed: _isSubmitting ? null : _handleConfirm,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF5097C9),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 28,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12.0),
                              ),
                            ),
                            child: _isSubmitting
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                          strokeWidth: 2,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Text('Processing...'),
                                    ],
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(Icons.check, color: Colors.white),
                                      SizedBox(width: 8),
                                      Text(
                                        'Confirm',
                                        style: TextStyle(
                                          fontSize: 16,
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                      if (_apiError != null) ...[
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _isSubmitting ? null : _handleRetry,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange[800],
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12.0),
                            ),
                          ),
                          icon: const Icon(Icons.refresh),
                          label: const Text(
                            'Retry',
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                      ],
                      const SizedBox(height: 30),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    );
  }
}