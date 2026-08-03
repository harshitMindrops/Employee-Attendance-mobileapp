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
import '../../service/Tracking Service.dart';
import '../../service/api_service.dart';
import '../../service/db_service.dart';
import '../init_screen.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import 'Homepage.dart';
import 'face_recognition_ClockIn.dart';

// ignore: must_be_immutable
class FaceRecognitionClockOut extends StatefulWidget {
  final EmployeeModel user; // Changed from personList to single user
  const FaceRecognitionClockOut({super.key, required this.user});

  @override
  State<StatefulWidget> createState() => FaceRecognitionClockOutState();
}

class FaceRecognitionClockOutState extends State<FaceRecognitionClockOut>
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
  FaceDetectionViewController? faceDetectionViewController;
  Timer? _timeoutTimer;
  Timer? _displayTimer;
  EmployeeModel? _recognizedPerson;
  bool _isLoading = false;
  late AnimationController _scanningAnimationController;
  bool _isSubmitting = false;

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
        _recognizedPerson = null;
        _statusMessage = "Scanning for face...";
        _isLoading = true;
      });
    }
    // print(
    //   'Person list: ${widget.user.map((p) => "Name: ${p.name}, ID: ${p.id}").toList()}',
    // );

    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 15), () async {
      if (!_recognized && mounted) {
        setState(() {
          _statusMessage = "Face not detected.";
        });

        // Show a dialog instead of immediately navigating away
        showDialog(
          context: context,
          barrierDismissible: false,
          builder:
              (context) => AlertDialog(
                title: const Text('No Face Detected'),
                content: const Text(
                  'Would you like to try again or return to home?',
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      startFaceRecognition();
                    },
                    child: const Text('Try Again'),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      _loadPermission();
                    },
                    child: const Text('Return to Home'),
                  ),
                ],
              ),
        );
      }
    });

    await faceDetectionViewController?.startCamera(cameraLens ?? 1);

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
        if (widget.user.templates != null) {
          similarity =
              await _facesdkPlugin.similarityCalculation(
                face['templates'],
                widget.user.templates!,
              ) ??
              -1;
        }

        liveness = face['liveness'];
        identifiedFace = face['faceJpg'];

        // Check if this is the correct user
        if (similarity > _identifyThreshold && liveness > _livenessThreshold) {
          recognized = true;
          _recognizedPerson = widget.user; // Set the recognized person
        }
      }

      if (recognized && _recognizedPerson != null) {
        _timeoutTimer?.cancel();
        final clockOutTime = DateTime.now().toIso8601String();
        if (mounted) {
          setState(() {
            _recognized = true;
            _statusMessage = "Recognized ${_recognizedPerson!.name}!";
            _identifiedSimilarity = similarity.toStringAsFixed(2);
            _identifiedLiveness = liveness.toStringAsFixed(2);
            _clockTime = "Clocked Out: ${clockOutTime.substring(11, 19)}";
            _enrolledFace = _recognizedPerson!.faceJpg;
            _identifiedFace = identifiedFace;
            print('Face recognized: $_clockTime');
          });
        }

        faceDetectionViewController?.stopCamera();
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
    EmployeeModel person,
    String clockOutTime,
  ) async {
    final String fallbackId =
        person.id ?? 'unknown'; // used for syncing and storage
    final String? employeeId = person.employeeId;
    final String name = person.name;
    final String date = clockOutTime.substring(0, 10);

    final db = DbService();
    await db.init();

    // Use fallbackId for all local operations
    final String storageId = fallbackId;

    print("EmployeeId: ${employeeId}");

    // Check if already clocked out today
    // if (await db.hasClockedOutToday(storageId)) {
    //   Fluttertoast.showToast(
    //     msg: "$name has already clocked out today!",
    //     toastLength: Toast.LENGTH_LONG,
    //     gravity: ToastGravity.BOTTOM,
    //     backgroundColor: Colors.red,
    //     textColor: Colors.white,
    //   );
    //   if (mounted) {
    //     setState(() {
    //       _statusMessage = "Already clocked out today!";
    //     });
    //   }
    //   _displayTimer?.cancel();
    //   _displayTimer = Timer(const Duration(seconds: 5), () {
    //     if (mounted) {
    //       Navigator.pushAndRemoveUntil(
    //         context,
    //         MaterialPageRoute(builder: (context) => MyHomePage()),
    //         (route) => false,
    //       );
    //     }
    //   });
    //   return false;
    // }

    if (await isOnline()) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final authToken = prefs.getString('auth_token') ?? '';

        // Fetch attendance ID from ApiService().getLoginStatus()
        final result = await ApiService().getLoginStatus();
        final attendanceId =
            result['id'] ?? ''; // Adjust key based on actual API response

        print("Attendance id : $attendanceId");

        if (attendanceId.isNotEmpty) {
          // Try syncing via API with attendanceId
          final response = await http.patch(
            Uri.parse(
              "${EnvConfig.apiBaseUrl}/attendence/$attendanceId",
            ),
            headers: {
              "Content-Type": "application/json",
              "Authorization": "Bearer $authToken",
            },
            body: jsonEncode({
              "clockOut":
                  DateTime.parse(clockOutTime).toUtc().toIso8601String(),
            }),
          );

          if (response.statusCode == 200) {
            // STOP LOCATION TRACKING - IMPROVED VERSION
            try {
              print('Stopping location tracking...');
              await TrackingService().stopTracking();

              // Wait a moment to ensure service stops properly
              await Future.delayed(Duration(seconds: 1));

              // Verify tracking stopped
              if (!TrackingService().isTracking) {
                print('Location tracking confirmed stopped');
                Fluttertoast.showToast(
                  msg: "Clock-out successful!",
                  toastLength: Toast.LENGTH_LONG,
                  gravity: ToastGravity.BOTTOM,
                  backgroundColor: Colors.green,
                  textColor: Colors.white,
                );
              } else {
                print('Location tracking may still be active');
                Fluttertoast.showToast(
                  msg: "Clock-out successful,",
                  toastLength: Toast.LENGTH_LONG,
                  gravity: ToastGravity.BOTTOM,
                  backgroundColor: Colors.orange,
                  textColor: Colors.white,
                );
              }
            } catch (trackingError) {
              print('Error stopping location tracking: $trackingError');
              Fluttertoast.showToast(
                msg: "Clock-out successful",
                toastLength: Toast.LENGTH_LONG,
                gravity: ToastGravity.BOTTOM,
                backgroundColor: Colors.orange,
                textColor: Colors.white,
              );
            }

            // Update isClockedIn status in SharedPreferences
            await prefs.setBool('isClockedIn', false);
            print('Clock-in status updated in SharedPreferences');

            // Update previous offline records to use this official attendanceId
            await db.updateAttendanceEmployeeId(
              oldId: fallbackId,
              newEmployeeId: attendanceId,
            );
            return true;
          } else {
            throw Exception("API error: ${response.statusCode}");
          }
        } else {
          throw Exception("Missing attendanceId from API response");
        }
      } catch (e) {
        print("Clock Out API failed: $e");
      }
    }

    // Fallback to local storage with person.id
    await db.insertOrUpdateAttendance(
      employeeId: storageId,
      name: name,
      timestamp: clockOutTime,
      date: date,
      isClockIn: false,
    );
    Fluttertoast.showToast(
      //msg: "Stored locally (Offline or failed API)",
      msg: "Stored locally Offline ",
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      backgroundColor: Colors.orange,
      textColor: Colors.white,
    );

    // Stop tracking even in offline mode
    try {
      await TrackingService().stopTracking();
      Fluttertoast.showToast(
        msg: "Clock-out stored locally.",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.blue,
        textColor: Colors.white,
      );
    } catch (e) {
      print('Error stopping tracking in offline mode: $e');
      Fluttertoast.showToast(
        msg: "Clock-out stored locally",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.orange,
        textColor: Colors.white,
      );
    }

    return true;
  }

  @override
  void dispose() {
    print('FaceRecognitionClockOutState dispose');
    _timeoutTimer?.cancel();
    _displayTimer?.cancel();
    _scanningAnimationController.dispose();
    faceDetectionViewController?.stopCamera();
    super.dispose();
  }

  void _handleRetake() {
    // Reset state and restart face recognition
    setState(() {
      _recognized = false;
      _faces = null;
      _recognizedPerson = null;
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
  Future<void> _verifyTrackingStoppedStatus() async {
    // Wait a moment for service to stop
    await Future.delayed(Duration(seconds: 2));

    if (mounted && !TrackingService().isTracking) {
      // ScaffoldMessenger.of(context).showSnackBar(
      //   SnackBar(
      //     content: Row(
      //       children: [
      //         Icon(Icons.location_off, color: Colors.white),
      //         SizedBox(width: 8),
      //         Text('Location tracking stopped successfully'),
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
      //         Icon(Icons.warning, color: Colors.white),
      //         SizedBox(width: 8),
      //         Text('Location tracking may still be active'),
      //       ],
      //     ),
      //     backgroundColor: Colors.orange,
      //     duration: Duration(seconds: 3),
      //     action: SnackBarAction(
      //       label: 'Check',
      //       textColor: Colors.white,
      //       onPressed: () {
      //         // Navigate to a settings or status page if available
      //       },
      //     ),
      //   ),
      // );
    }
  }

  // 3. Update the confirm handler:
  void _handleConfirm() async {
    setState(() {
      _isSubmitting = true;
    });

    final clockOutTime = DateTime.now().toIso8601String();
    bool success = await submitOrStoreAttendance(
      _recognizedPerson!,
      clockOutTime,
    );

    setState(() {
      _isSubmitting = false;
    });

    if (success && mounted) {
      // Verify tracking stopped before navigating
      _verifyTrackingStoppedStatus();

      // Navigate after a short delay
      Future.delayed(Duration(seconds: 2), () {
        if (mounted) {
          _loadPermission();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        print('WillPopScope triggered');
        _timeoutTimer?.cancel();
        _displayTimer?.cancel();
        faceDetectionViewController?.stopCamera();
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
            'Face Recognition - Clock Out',
            style: TextStyle(color: Colors.white),
          ),
          toolbarHeight: 70,
          centerTitle: true,
          backgroundColor: Colors.black,
          elevation: 0,
        ),
        body: Stack(
          children: <Widget>[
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
                      faceDetectionViewController = controller;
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
                          _recognizedPerson != null
                              ? _recognizedPerson!.name
                              : 'Unknown',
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
                              : "Clocked Out: --:--:--",
                          style: TextStyle(
                            fontSize: 18,
                            color: Colors.grey[600],
                          ),
                        ),

                        const SizedBox(height: 25),

                        // Face images comparison
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: <Widget>[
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
