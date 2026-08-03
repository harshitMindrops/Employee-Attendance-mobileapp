import 'dart:async';
import 'dart:convert';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:facesdk_plugin/facedetection_interface.dart';
import 'package:facesdk_plugin/facesdk_plugin.dart';
import 'package:http/http.dart' as http;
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
  final _facesdkPlugin = FacesdkPlugin();
  FaceDetectionViewController? _faceDetectionViewController;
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

    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 10), () async {
      if (!_recognized && mounted) {
        setState(() {
          _statusMessage = "Face not detected.";
        });
        if (mounted) {
          _loadPermission();
        }
      }
    });

    await _faceDetectionViewController?.startCamera(cameraLens ?? 1);
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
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

  Future<bool> onFaceDetected(faces) async {
    if (_recognized || !mounted) return false;
    print('onFaceDetected called, faces: $faces');
    setState(() {
      _faces = faces;
    });

    bool recognized = false;
    double similarity = -1;
    double liveness = -1;
    var identifiedFace;

    try {
      if (faces.isNotEmpty) {
        var face = faces[0];

        // Compare with the single user's template
        if (widget.user.templates != null && face['templates'] != null) {
          similarity =
              await _facesdkPlugin.similarityCalculation(
                face['templates'] as Uint8List, // Ensure non-null
                widget.user.templates!, // Ensure non-null
              ) ??
              -1;
        } else {
          print(
            'Templates missing: user=${widget.user.templates != null}, face=${face['templates'] != null}',
          );
        }

        liveness = face['liveness'] ?? -1;
        identifiedFace = face['faceJpg'];

        // Check if this is the correct user
        if (similarity > _identifyThreshold && liveness > _livenessThreshold) {
          recognized = true;
        }
      }

      if (recognized) {
        _timeoutTimer?.cancel();
        final clockInTime = DateTime.now().toIso8601String();

        if (mounted) {
          setState(() {
            _recognized = true;
            _statusMessage = "Recognized ${widget.user.name}!";
            _identifiedSimilarity = similarity.toStringAsFixed(2);
            _identifiedLiveness = liveness.toStringAsFixed(2);
            _clockTime = "Clocked In: ${clockInTime.substring(11, 19)}";
            _enrolledFace = widget.user.faceJpg;
            _identifiedFace = identifiedFace;
            print('Face recognized: $_clockTime');
          });
        }

        await _faceDetectionViewController?.stopCamera();
        _scanningAnimationController.stop();

        if (mounted) {
          setState(() {
            _faces = null;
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
    _faceDetectionViewController?.stopCamera();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        print('WillPopScope triggered');
        _timeoutTimer?.cancel();
        _displayTimer?.cancel();
        await _faceDetectionViewController?.stopCamera();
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
            // Camera view
            FadeTransition(
              opacity: _scanningAnimationController,
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).primaryColor,
                    width: 2.0,
                  ),
                  borderRadius: BorderRadius.circular(12.0),
                ),
                margin: const EdgeInsets.all(16.0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10.0),
                  child: FaceDetectionView(
                    onFaceDetectedCallback: onFaceDetected,
                    controller: (controller) {
                      _faceDetectionViewController = controller;
                    },
                  ),
                ),
              ),
            ),

            // Face detection overlay
            if (!_recognized)
              Positioned.fill(
                child: Container(
                  margin: const EdgeInsets.all(16.0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10.0),
                    child: SizedBox(
                      width: double.infinity,
                      height: double.infinity,
                      child: CustomPaint(
                        painter: FacePainter(
                          faces: _faces,
                          livenessThreshold: _livenessThreshold,
                        ),
                      ),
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

// Keep the existing FaceDetectionView, FacePainter, and other classes unchanged
// Just change the constructor calls to use the new single-user approach

class FaceDetectionView extends StatefulWidget {
  final Future<bool> Function(dynamic faces) onFaceDetectedCallback;
  final Function(FaceDetectionViewController) controller;

  const FaceDetectionView({
    super.key,
    required this.onFaceDetectedCallback,
    required this.controller,
  });

  @override
  State<FaceDetectionView> createState() => _FaceDetectionViewState();
}

class _FaceDetectionViewState extends State<FaceDetectionView>
    implements FaceDetectionInterface {
  @override
  Future<void> onFaceDetected(faces) async {
    await widget.onFaceDetectedCallback(faces);
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidView(
        viewType: 'facedetectionview',
        onPlatformViewCreated: _onPlatformViewCreated,
      );
    } else {
      return UiKitView(
        viewType: 'facedetectionview',
        onPlatformViewCreated: _onPlatformViewCreated,
      );
    }
  }

  void _onPlatformViewCreated(int id) async {
    final prefs = await SharedPreferences.getInstance();
    var cameraLens = prefs.getInt("camera_lens");
    final controller = FaceDetectionViewController(id, this);
    widget.controller(controller);
    await controller.initHandler();
    int? livenessLevel = prefs.getInt("liveness_level");
    await FacesdkPlugin().setParam({
      'check_liveness_level': livenessLevel ?? 0,
    });
    await controller.startCamera(cameraLens ?? 1);
  }
}

class FacePainter extends CustomPainter {
  final dynamic faces;
  final double livenessThreshold;

  const FacePainter({required this.faces, required this.livenessThreshold});

  @override
  void paint(Canvas canvas, Size size) {
    if (faces != null) {
      var paint =
          Paint()
            ..color = const Color.fromARGB(0xff, 0xff, 0, 0)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3;

      for (var face in faces) {
        double xScale = face['frameWidth'] / size.width;
        double yScale = face['frameHeight'] / size.height;
        String title = "";
        Color color = const Color.fromARGB(0xff, 0xff, 0, 0);

        if (face['liveness'] < livenessThreshold) {
          color = const Color.fromARGB(0xff, 0xff, 0, 0);
          title = "Spoof ${face['liveness'].toStringAsFixed(2)}";
        } else {
          color = const Color.fromARGB(0xff, 0, 0xff, 0);
          title = "Real ${face['liveness'].toStringAsFixed(2)}";
        }

        TextSpan span = TextSpan(
          style: TextStyle(color: color, fontSize: 20),
          text: title,
        );
        TextPainter tp = TextPainter(
          text: span,
          textAlign: TextAlign.left,
          textDirection: TextDirection.ltr,
        );
        tp.layout();
        tp.paint(canvas, Offset(face['x1'] / xScale, face['y1'] / yScale - 30));

        paint.color = color;
        canvas.drawRect(
          Offset(face['x1'] / xScale, face['y1'] / yScale) &
              Size(
                (face['x2'] - face['x1']) / xScale,
                (face['y2'] - face['y1']) / yScale,
              ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => true;
}
