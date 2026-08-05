import 'dart:async';
import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../model/employee_model.dart';
import '../../service/App_setting.dart';
import '../../service/Tracking Service.dart';
import '../../service/api_service.dart';
import '../../service/db_service.dart';
import '../init_screen.dart';

class FaceRecognitionClockIn extends StatefulWidget {
  final EmployeeModel user;
  const FaceRecognitionClockIn({super.key, required this.user});

  @override
  State<FaceRecognitionClockIn> createState() => _FaceRecognitionClockInState();
}

class _FaceRecognitionClockInState extends State<FaceRecognitionClockIn> {
  bool _recognized = false;
  String _statusMessage = "Align face in circle and blink";
  String _clockTime = "";
  bool _isSubmitting = false;
  String? _userStoredFaceId;

  @override
  void initState() {
    super.initState();
    _loadUserFaceId();
  }

  Future<void> _loadUserFaceId() async {
    final db = DbService();
    await db.init();
    final person = await db.getPersonById(widget.user.id ?? '');
    if (person != null && person.faceId != null && person.faceId!.isNotEmpty) {
      setState(() {
        _userStoredFaceId = person.faceId;
      });
    } else if (widget.user.faceId != null && widget.user.faceId!.isNotEmpty) {
      setState(() {
        _userStoredFaceId = widget.user.faceId;
      });
    }
  }

  Future<void> _handleLivenessSuccess(LivenessResult result) async {
    if (_recognized || _isSubmitting) return;

    final faceId = result.faceId;
    print('FlutterFaceLiveness success! Session: ${result.sessionId}, FaceId: $faceId');

    final db = DbService();
    await db.init();

    if (_userStoredFaceId == null || _userStoredFaceId!.isEmpty) {
      // First-time face association for this employee
      if (faceId != null) {
        await db.updatePersonFaceId(name: widget.user.name, faceId: faceId);
        setState(() {
          _userStoredFaceId = faceId;
        });
      }
    } else {
      // Verify face ID match
      if (faceId != null && faceId != _userStoredFaceId) {
        if (!mounted) return;
        Fluttertoast.showToast(
          msg: "Face match failed! Face does not belong to ${widget.user.name}.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
        setState(() {
          _statusMessage = "Face mismatch. Please try again.";
        });
        return;
      }
    }

    final clockInTime = DateTime.now().toIso8601String();

    if (mounted) {
      setState(() {
        _recognized = true;
        _statusMessage = "Verified ${widget.user.name}!";
        _clockTime = "Clocked In: ${clockInTime.substring(11, 19)}";
      });
    }
  }

  void _handleLivenessFailed(String reason) {
    print('Liveness failed: $reason');
    if (mounted) {
      setState(() {
        _statusMessage = "Verification failed: $reason";
      });
      Fluttertoast.showToast(
        msg: reason,
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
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

  Future<bool> submitOrStoreAttendance(
    EmployeeModel user,
    String clockInTime,
  ) async {
    final fallbackId = user.id ?? 'unknown';
    final name = user.name;
    final date = clockInTime.substring(0, 10);

    final db = DbService();
    await db.init();

    final prefs = await SharedPreferences.getInstance();
    final createdById = prefs.getString('user_id') ?? 'unknown';

    try {
      final loginStatus = await ApiService().getLoginStatus();
      final attendance = loginStatus['attendance'];

      if (attendance != null) {
        final existingClockIn = attendance['clockIn'];
        final existingClockOut = attendance['clockOut'];

        if (existingClockIn != null) {
          Fluttertoast.showToast(
            msg: existingClockOut == null
                ? "You are already clocked in! Please clock out first."
                : "You have already completed today's attendance.",
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red,
            textColor: Colors.white,
          );
          return false;
        }
        navigateToHomeScreen();
      }
    } catch (e) {
      print('Error checking login status: $e');
    }

    bool isConnected = await isOnline();

    if (isConnected) {
      try {
        final authToken = prefs.getString('auth_token') ?? '';
        final payload = {
          "attendance": true,
          "userId": fallbackId,
          "name": name,
          "clockIn": DateTime.parse(clockInTime).toUtc().toIso8601String(),
          "Date": date,
          "clockInCreatedById": createdById,
        };

        final response = await http.post(
          Uri.parse(EnvConfig.buildApiUrl("attendence")),
          headers: {
            "Content-Type": "application/json",
            "Authorization": "Bearer $authToken",
          },
          body: jsonEncode(payload),
        );

        if (response.statusCode == 200 || response.statusCode == 201) {
          final responseData = jsonDecode(response.body);
          final attendanceId = responseData['data']?['id']?.toString();

          if (attendanceId != null) {
            await prefs.setString('attendance_id', attendanceId);
            await prefs.setBool('isClockedIn', true);
          }

          try {
            await AppSettingsService().fetchTrackingIntervalFromApi();
            await TrackingService().startTracking(userId: fallbackId);
            await Future.delayed(const Duration(seconds: 2));

            if (TrackingService().isTracking) {
              Fluttertoast.showToast(
                msg: "Clock-in successful!",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                backgroundColor: Colors.green,
                textColor: Colors.white,
              );
            } else {
              Fluttertoast.showToast(
                msg: "Clock-in successful, location tracking initializing.",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                backgroundColor: Colors.orange,
                textColor: Colors.white,
              );
            }
          } catch (trackingError) {
            print('Error starting tracking: $trackingError');
          }

          return true;
        }
      } catch (e) {
        print('API call failed: $e');
      }
    }

    await db.insertOrUpdateAttendance(
      employeeId: fallbackId,
      name: name,
      timestamp: clockInTime,
      date: date,
      isClockIn: true,
    );

    try {
      await TrackingService().startTracking(userId: fallbackId);
    } catch (e) {
      print('Tracking error in offline mode: $e');
    }

    Fluttertoast.showToast(
      msg: "Clock-in stored locally.",
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      backgroundColor: isConnected ? Colors.orange : Colors.blue,
      textColor: Colors.white,
    );
    return true;
  }

  void _handleRetake() {
    setState(() {
      _recognized = false;
      _statusMessage = "Align face in circle and blink";
      _clockTime = "";
    });
  }

  void _handleConfirm() async {
    setState(() {
      _isSubmitting = true;
    });

    final clockInTime = DateTime.now().toIso8601String();
    bool success = await submitOrStoreAttendance(widget.user, clockInTime);

    setState(() {
      _isSubmitting = false;
    });

    if (success && mounted) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) {
          _loadPermission();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => _loadPermission(),
          icon: const Icon(Icons.cancel_outlined, color: Colors.white),
        ),
        title: const Text(
          'Face Recognition - Clock In',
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
          if (!_recognized)
            FlutterFaceLiveness(
              actions: const [
                LivenessAction.blink,
              ],
              config: LivenessConfig(
                enableFaceId: true,
                faceIdMode: FaceIdMode.auto,
                enableAntiSpoof: true,
                enableVideoReplayDetection: true,
                videoReplayThreshold: 0.45,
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
                            : "Clocked In: --:--:--",
                        style: TextStyle(
                          fontSize: 18,
                          color: Colors.grey[400],
                        ),
                      ),
                      const SizedBox(height: 50),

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
                              backgroundColor: const Color(0xFF0A683A),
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
                      const SizedBox(height: 30),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}