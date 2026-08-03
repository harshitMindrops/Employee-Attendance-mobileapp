import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'liveness_screen.dart';
import 'package:http/http.dart' as http;
import '../../service/face_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../model/employee_model.dart';
import '../../service/App_setting.dart';
import '../../service/Tracking Service.dart';
import '../../service/api_service.dart';
import '../../service/db_service.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../init_screen.dart';
import 'Homepage.dart';

class FaceRecognitionClockIn extends StatefulWidget {
  final EmployeeModel user; // Changed from personList to single user
  const FaceRecognitionClockIn({super.key, required this.user});

  @override
  State<FaceRecognitionClockIn> createState() => _FaceRecognitionClockInState();
}

class _FaceRecognitionClockInState extends State<FaceRecognitionClockIn>
    with SingleTickerProviderStateMixin {
  dynamic _faces;
  double _livenessThreshold = 0.7;
  double _identifyThreshold = 0.8;
  bool _recognized = false;
  String _statusMessage = "Scanning for face...";
  String _identifiedSimilarity = "";
  String _identifiedLiveness = "";
  String _clockTime = "";
  var _identifiedFace;
  var _enrolledFace;
  FaceService? _faceService;
  bool _isScanning = false;
  Timer? _timeoutTimer;
  Timer? _displayTimer;
  bool _isLoading = false;
  late AnimationController _scanningAnimationController;
  bool _isSubmitting = false;
  final attendanceIndex = 0;

  @override
  void initState() {
    super.initState();
    _scanningAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    loadSettings();
    startFaceRecognition();
  }

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    String? livenessThreshold = prefs.getString("liveness_threshold");
    String? identifyThreshold = prefs.getString("identify_threshold");
    if (mounted) {
      setState(() {
        _livenessThreshold = double.parse(livenessThreshold ?? "0.7");
        _identifyThreshold = double.parse(identifyThreshold ?? "0.8");
      });
    }
  }

  Future<void> startFaceRecognition() async {
    final prefs = await SharedPreferences.getInstance();
    var cameraLens = prefs.getInt("camera_lens");

    if (mounted) {
      setState(() {
        _faces = null;
        _recognized = false;
        _statusMessage = "Scanning for face...";
        _identifiedSimilarity = "";
        _identifiedLiveness = "";
        _clockTime = "";
        _enrolledFace = null;
        _identifiedFace = null;
        _isLoading = true;
      });
    }

    print('Recognizing user: Name: ${widget.user.name}, ID: ${widget.user.id}');

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }

    // Small delay so the scanning screen is visible before the liveness
    // screen pops up on top of it.
    await Future.delayed(const Duration(milliseconds: 300));
    await _runFaceLivenessAndMatch();
  }

  /// Runs the on-device liveness check (blink) then matches the captured
  /// face against widget.user.templates using FaceService.
  Future<void> _runFaceLivenessAndMatch() async {
    if (_recognized || !mounted || _isScanning) return;
    _isScanning = true;

    final result = await LivenessScreen.show(
      context,
      title: 'Face Recognition - Clock In',
    );

    _isScanning = false;

    if (!mounted) return;

    if (result == null || !result.success || result.capturedImage == null) {
      setState(() {
        _statusMessage = "Face not detected. Please try again.";
      });
      // Let user retry instead of navigating away
      _isScanning = false;
      return;
    }

    await onFaceDetected(result.capturedImage!);
  }

  void _loadPermission() async {
    final prefs = await SharedPreferences.getInstance();
    List<String>? localPermissions = prefs.getStringList(
      'user_app_permissions',
    );
    final String? role = prefs.getString('role');
    print("Loaded permissions: $localPermissions");

    // Determine selectedIndex based on permissions
    int? selectedIndex;
    if (localPermissions != null) {
      if (localPermissions.contains('Enrollment') &&
          localPermissions.contains('Attendance')) {
        // When both Enrollment and Attendance are present, the tab index for
        // Attendance depends on role:
        // - EMPLOYEE: [Employees, Attendance, Leaves] -> Attendance = index 1
        // - HR (and others): [Enrollment, Employees, Attendance, Leaves] -> Attendance = index 2
        if (role == 'EMPLOYEE') {
          selectedIndex = 1;
        } else {
          selectedIndex = 2;
        }
      } else if (localPermissions.contains('Attendance')) {
        selectedIndex = 0;
      }
    }

    // Pass selectedIndex to bottomNavBar directly in navigateToHomeScreen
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

  /// [capturedImage] is the photo taken during the liveness check
  /// (liveness itself is already confirmed by the time this runs).
  Future<bool> onFaceDetected(File capturedImage) async {
    if (_recognized || !mounted) return false;
    print('onFaceDetected called with captured image');

    bool recognized = false;
    double similarity = -1;
    Uint8List? identifiedFace;

    try {
      _faceService ??= await FaceService.getInstance();

      if (widget.user.templates != null) {
        final extracted = await _faceService!.extractFaces(
          capturedImage.path,
        );

        if (extracted != null) {
          identifiedFace = extracted['faceJpg'];
          similarity =
              await _faceService!.similarityCalculation(
                extracted['templates'],
                widget.user.templates,
              ) ??
              -1;
        }
      } else {
        print('Templates missing for enrolled user: ${widget.user.name}');
      }

      // Liveness was already verified by FaceLiveness.show() (blink gesture),
      // so we only need to check the match threshold here.
      if (similarity > _identifyThreshold) {
        recognized = true;
      }

      if (recognized) {
        _timeoutTimer?.cancel();
        final clockInTime = DateTime.now().toIso8601String();

        if (mounted) {
          setState(() {
            _recognized = true;
            _statusMessage = "Recognized ${widget.user.name}!";
            _identifiedSimilarity = similarity.toStringAsFixed(2);
            _identifiedLiveness = "Live"; // confirmed via blink gesture
            _clockTime = "Clocked In: ${clockInTime.substring(11, 19)}";
            _enrolledFace = widget.user.faceJpg;
            _identifiedFace = identifiedFace;
            print('Face recognized: $_clockTime');
          });
        }
        _scanningAnimationController.stop();
      } else {
        if (mounted) {
          setState(() {
            _statusMessage = "Face not recognized. Please try again.";
          });
        }
      }
    } catch (e) {
      print('Error in onFaceDetected: $e');
      if (mounted) {
        setState(() {
          _statusMessage = "Error during face detection.";
        });
      }
    }

    return recognized;
  }

  Future<bool> isOnline() async {
    var connectivityResult = await Connectivity().checkConnectivity();
    return connectivityResult != ConnectivityResult.none;
  }

  Future<bool> submitOrStoreAttendance(
    EmployeeModel user,
    String clockInTime,
  ) async {
    final fallbackId = user.id ?? 'unknown';
    final employeeId = user.employeeId;
    final name = user.name;
    final date = clockInTime.substring(0, 10); // e.g., "2025-08-21"

    final db = DbService();
    await db.init();

    final prefs = await SharedPreferences.getInstance();
    final createdById = prefs.getString('user_id') ?? 'unknown';

    // Check login status using ApiService
    // Check login status using ApiService
    try {
      final loginStatus = await ApiService().getLoginStatus();
      print('Login Status: $loginStatus');

      // Extract today's attendance record
      final attendance = loginStatus['attendance'];
      print('Attendance: $attendance');

      if (attendance != null) {
        final existingClockIn = attendance['clockIn'];
        final existingClockOut = attendance['clockOut'];

        // If user already has a clockIn, block another clock-in
        if (existingClockIn != null) {
          Fluttertoast.showToast(
            msg:
                existingClockOut == null
                    ? "You are already clocked in! Please clock out first."
                    : "You have already completed today's attendance.",
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red,
            textColor: Colors.white,
          );
          return false;
          // Prevent new clock-in
        }
        navigateToHomeScreen();
      }
    } catch (e) {
      print('Error checking login status: $e');
      // Proceed to allow clock-in if API call fails (optional: you can return false instead)
    }

    bool isConnected = await isOnline();
    print('Is online: $isConnected');

    if (isConnected) {
      print("User Id: $fallbackId");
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

        print(
          'Clock In API Response: ${response.statusCode} - ${response.body}',
        );

        if (response.statusCode == 200 || response.statusCode == 201) {
          // Parse the response to get attendance ID
          final responseData = jsonDecode(response.body);
          print("Response Data: $responseData");
          final attendanceId = responseData['data']?['id']?.toString();
          print("Attendance ID is : $attendanceId");

          if (attendanceId != null) {
            // Save attendance ID to SharedPreferences
            await prefs.setString('attendance_id', attendanceId);
            await prefs.setBool('isClockedIn', true);
            print('Saved attendance ID: $attendanceId');
          }

          // START LOCATION TRACKING - IMPROVED VERSION
          try {
            await AppSettingsService().fetchTrackingIntervalFromApi();
            print('Starting location tracking for user: $fallbackId');
            await TrackingService().startTracking(userId: fallbackId);

            // Wait a moment to ensure service starts properly
            await Future.delayed(Duration(seconds: 2));

            // Verify tracking started
            if (TrackingService().isTracking) {
              print('Location tracking confirmed active');
              Fluttertoast.showToast(
                msg: "Clock-in successful!",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                backgroundColor: Colors.green,
                textColor: Colors.white,
              );
            } else {
              print('Location tracking failed to start');
              Fluttertoast.showToast(
                msg:
                    "Clock-in successful, but location tracking may not be active.",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                backgroundColor: Colors.orange,
                textColor: Colors.white,
              );
            }
          } catch (trackingError) {
            print('Error starting location tracking: $trackingError');
            Fluttertoast.showToast(
              msg:
                  "Clock-in successful, but location tracking failed to start.",
              toastLength: Toast.LENGTH_LONG,
              gravity: ToastGravity.BOTTOM,
              backgroundColor: Colors.orange,
              textColor: Colors.white,
            );
          }

          return true;
        } else {
          throw Exception("Clock-in failed, fallback to local");
        }
      } catch (e) {
        print('API call failed: $e');
        // Continue to fallback...
      }
    }

    // Fallback: store locally
    await db.insertOrUpdateAttendance(
      employeeId: fallbackId,
      name: name,
      timestamp: clockInTime,
      date: date,
      isClockIn: true,
    );
    // Start tracking even in offline mode
    try {
      await TrackingService().startTracking(userId: fallbackId);
      Fluttertoast.showToast(
        msg: "Clock-in stored locally.",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.blue,
        textColor: Colors.white,
      );
    } catch (e) {
      print('Error starting tracking in offline mode: $e');
      Fluttertoast.showToast(
        msg: "Clock-in stored locally. Location tracking may not be available.",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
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
      _faces = null;
      _statusMessage = "Scanning for face...";
      _identifiedSimilarity = "";
      _identifiedLiveness = "";
      _clockTime = "";
      _enrolledFace = null;
      _identifiedFace = null;
    });
    _timeoutTimer?.cancel();
    _displayTimer?.cancel();
    _scanningAnimationController.repeat(reverse: true);
    startFaceRecognition();
  }

  // 2. Add tracking status verification method:
  Future<void> _verifyTrackingStatus() async {
    // Wait a moment for service to initialize
    await Future.delayed(Duration(seconds: 3));

    if (mounted && TrackingService().isTracking) {
      // ScaffoldMessenger.of(context).showSnackBar(
      //   SnackBar(
      //     content: Row(
      //       children: [
      //         Icon(Icons.location_on, color: Colors.white),
      //         SizedBox(width: 8),
      //         Text('Location tracking is active'),
      //       ],
      //     ),
      //     backgroundColor: Colors.green,
      //     duration: Duration(seconds: 3),
      //   ),
      // );
    } else if (mounted) {
      // ScaffoldMessenger.of(context).showSnackBar(
      //   SnackBar(
      //     content: Row(
      //       children: [
      //         Icon(Icons.location_off, color: Colors.white),
      //         SizedBox(width: 8),
      //         Text('Location tracking may not be active'),
      //       ],
      //     ),
      //     backgroundColor: Colors.orange,
      //     duration: Duration(seconds: 3),
      //   ),
      // );
    }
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
      // Verify tracking status before navigating
      _verifyTrackingStatus();

      // Navigate after a short delay
      Future.delayed(Duration(seconds: 2), () {
        if (mounted) {
          _loadPermission();
        }
      });
    }
  }

  @override
  void dispose() {
    print('FaceRecognitionClockInState dispose');
    _timeoutTimer?.cancel();
    _displayTimer?.cancel();
    _scanningAnimationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        print('WillPopScope triggered');
        _timeoutTimer?.cancel();
        _displayTimer?.cancel();
        return true;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          leading: IconButton(
            onPressed: () => _loadPermission(),
            icon: const Icon(Icons.cancel_outlined, color: Colors.white),
          ),
          title: const Text(
            'Face Recognition - Clock In',
            style: TextStyle(color: Colors.white),
          ),
          toolbarHeight: 70,
          centerTitle: true,
          backgroundColor: Colors.black,
          elevation: 0,
        ),
        body: Stack(
          children: [
            // Placeholder background (actual camera opens in the
            // FaceLiveness screen shown on top of this one).
            if (!_recognized)
              FadeTransition(
                opacity: _scanningAnimationController,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).primaryColor,
                      width: 2.0,
                    ),
                    borderRadius: BorderRadius.circular(12.0),
                    color: Colors.grey[900],
                  ),
                  margin: const EdgeInsets.all(16.0),
                  child: const Center(
                    child: Icon(
                      Icons.face_retouching_natural,
                      color: Colors.white54,
                      size: 100,
                    ),
                  ),
                ),
              ),

            // Scanning animation overlay
            if (!_recognized)
              Positioned.fill(
                child: Container(
                  margin: const EdgeInsets.all(16.0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10.0),
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, -0.7),
                        end: const Offset(0, 0.7),
                      ).animate(_scanningAnimationController),
                      child: Container(
                        height: 2.0,
                        width: double.infinity,
                        color: Colors.greenAccent.withOpacity(0.5),
                      ),
                    ),
                  ),
                ),
              ),

            // Status message
            if (!_recognized)
              Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.only(top: 30.0),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.7),
                    borderRadius: BorderRadius.circular(20.0),
                  ),
                  child: Text(
                    _statusMessage,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

            // Retry button when face detection fails
            if (!_recognized && !_isScanning && !_isLoading &&
                _statusMessage.contains('not detected') ||
                (!_recognized && !_isScanning && !_isLoading &&
                 _statusMessage.contains('not recognized')))
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 40.0),
                  child: ElevatedButton.icon(
                    onPressed: () => _runFaceLivenessAndMatch(),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Scan Again'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blueAccent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                  ),
                ),
              ),

            // Loading indicator
            if (_isLoading)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),

            // Scanning guide
            if (!_recognized && !_isLoading)
              Align(
                alignment: Alignment.center,
                child: Container(
                  width: 200,
                  height: 250,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Colors.white.withOpacity(0.5),
                      width: 2.0,
                    ),
                    borderRadius: BorderRadius.circular(100.0),
                  ),
                ),
              ),

            // Recognition result overlay
            if (_recognized)
              Container(
                width: double.infinity,
                height: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Theme.of(context).colorScheme.background,
                      Theme.of(
                        context,
                      ).colorScheme.background.withOpacity(0.95),
                    ],
                  ),
                ),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const SizedBox(height: 20),

                        // Success icon
                        Container(
                          padding: const EdgeInsets.all(12.0),
                          decoration: BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check,
                            color: Colors.white,
                            size: 40,
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Employee name
                        Text(
                          widget.user.name,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 5),

                        // Time info
                        Text(
                          _clockTime.isNotEmpty
                              ? _clockTime
                              : "Clocked In: --:--:--",
                          style: TextStyle(
                            fontSize: 18,
                            color: Colors.grey[600],
                          ),
                        ),
                        const SizedBox(height: 25),

                        // Face images comparison
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            if (_enrolledFace != null)
                              Column(
                                children: [
                                  Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10.0),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.2),
                                          spreadRadius: 1,
                                          blurRadius: 5,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10.0),
                                      child: Image.memory(
                                        _enrolledFace,
                                        width: 140,
                                        height: 140,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Enrolled',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            if (_identifiedFace != null)
                              Column(
                                children: [
                                  Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10.0),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.2),
                                          spreadRadius: 1,
                                          blurRadius: 5,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10.0),
                                      child: Image.memory(
                                        _identifiedFace,
                                        width: 140,
                                        height: 140,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Identified',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        const SizedBox(height: 25),
                        const SizedBox(height: 30),

                        // Action buttons
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            ElevatedButton(
                              onPressed: _isSubmitting ? null : _handleRetake,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.grey[200],
                                foregroundColor: Colors.black87,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8.0),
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
                                  horizontal: 24,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8.0),
                                ),
                              ),
                              child:
                                  _isSubmitting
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
                                          Text(
                                            'Processing...',
                                            style: TextStyle(fontSize: 16),
                                          ),
                                        ],
                                      )
                                      : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: const [
                                          Icon(
                                            Icons.check,
                                            color: Colors.white,
                                          ),
                                          SizedBox(width: 8),
                                          Text(
                                            'Confirm',
                                            style: TextStyle(
                                              fontSize: 16,
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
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
      ),
    );
  }
}