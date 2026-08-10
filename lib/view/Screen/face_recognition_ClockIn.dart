import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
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
  String _clockTime = "";
  bool _isSubmitting = false;
  String? _userStoredFaceId;

  // Resolved before the camera/liveness widget is ever built, so the SDK is
  // always configured with the correct FaceIdMode from the very first frame
  // — see _loadUserFaceId for why this matters.
  bool _loadingFaceId = true;

  // Populated from the last successful session — shown on the confirmation
  // screen alongside the employee's stored reference photo.
  Uint8List? _storedFaceJpg;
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
    if (person != null && person.faceId != null && person.faceId!.isNotEmpty) {
      faceId = person.faceId;
      faceJpg = person.faceJpg;
    } else if (widget.user.faceId != null && widget.user.faceId!.isNotEmpty) {
      faceId = widget.user.faceId;
      faceJpg = widget.user.faceJpg;
    }

    // No faceId in either source, but there IS a non-empty `templates` blob —
    // that's the fingerprint of the old native facesdk_plugin pipeline
    // (raw template bytes, byte-compared, no faceId/gallery concept at all).
    // The old and new formats are not interchangeable, so instead of
    // silently falling through into a fresh registration below with no
    // explanation, tell the employee why they're being asked to scan again.
    final legacyTemplates = person?.templates ?? widget.user.templates;
    final isLegacyFaceData = (faceId == null || faceId.isEmpty) &&
        legacyTemplates != null &&
        legacyTemplates.isNotEmpty;

    if (mounted) {
      setState(() {
        _userStoredFaceId = faceId;
        _storedFaceJpg = faceJpg;
        _loadingFaceId = false;
      });
      if (isLegacyFaceData) {
        Fluttertoast.showToast(
          msg: "Your face data is from an older app version and needs to "
              "be re-scanned. Please register your face again.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.blueGrey,
          textColor: Colors.white,
        );
      }
    }
  }

  Future<void> _handleLivenessSuccess(LivenessResult result) async {
    if (_recognized || _isSubmitting) return;

    final faceId = result.faceId;
    print('FlutterFaceLiveness success! Session: ${result.sessionId}, FaceId: $faceId, matchScore: ${result.faceMatchScore}');

    final db = DbService();
    await db.init();

    if (_userStoredFaceId == null || _userStoredFaceId!.isEmpty) {
      // First-time face enrollment for this employee — no baseline yet, so accept it.
      // Config below runs this branch in FaceIdMode.registrationOnly, which
      // already blocks the case where this face is a duplicate of someone
      // else's enrolled face (see build()).
      if (faceId != null && faceId.isNotEmpty) {
        await db.updatePersonFaceId(name: widget.user.name, faceId: faceId);
        if (result.capturedImageJpeg != null) {
          await db.updateUserFaceData(
            name: widget.user.name,
            faceJpg: result.capturedImageJpeg!,
            templates: Uint8List(0),
          );
        }
        setState(() {
          _userStoredFaceId = faceId;
          _storedFaceJpg = result.capturedImageJpeg ?? _storedFaceJpg;
        });
      } else {
        _handleLivenessFailed("Could not register your face. Please try again.");
        return;
      }
    } else {
      // ✅ Actual identity verification: the scanned face MUST match this
      // employee's previously enrolled faceId. Do NOT overwrite the stored
      // baseline here — that was the bug letting any face mark attendance.
      // Config below runs this branch in FaceIdMode.verificationOnly, so a
      // borderline-but-genuine match no longer gets silently registered as
      // a brand-new, unrelated face — see build() for details.
      if (faceId == null || faceId != _userStoredFaceId) {
        _handleLivenessFailed(
          "Face does not match ${widget.user.name}'s registered face. Attendance not marked.",
        );
        return;
      }
    }

    final clockInTime = DateTime.now().toIso8601String();

    if (mounted) {
      setState(() {
        _recognized = true;
        _clockTime = "Clocked In: ${clockInTime.substring(11, 19)}";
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
      _clockTime = "";
      _capturedImageJpeg = null;
      _matchScore = null;
      _isNewFaceRegistration = null;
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

  // Shows the just-scanned face next to the employee's stored reference
  // photo, plus the cosine-similarity match score as a percentage.
  Widget _buildMatchComparison() {
    final scanned = _capturedImageJpeg;
    final stored  = _storedFaceJpg;
    if (scanned == null && stored == null) return const SizedBox.shrink();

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

    Widget photoOrPlaceholder(Uint8List? bytes) => bytes != null
        ? Image.memory(bytes, fit: BoxFit.cover)
        : Container(
            color: Colors.grey[850],
            child: const Icon(Icons.person, color: Colors.grey, size: 40),
          );

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            photoTile('Scanned now', photoOrPlaceholder(scanned)),
            const SizedBox(width: 24),
            photoTile('On record', photoOrPlaceholder(stored)),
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
            '${(_matchScore! * 100).toStringAsFixed(1)}% matched',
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
          // Wait for _userStoredFaceId to resolve before mounting the SDK
          // widget — its FaceIdMode is fixed at construction time, so
          // building this before the DB lookup completes would silently
          // pick the wrong mode for a returning employee.
          if (!_recognized && _loadingFaceId)
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          if (!_recognized && !_loadingFaceId)
            FlutterFaceLiveness(
              actions: const [LivenessAction.blink],
              config: LivenessConfig(
                enableFaceId: true,
                // Returning employee → verify against their own enrolled
                // face only; a below-threshold frame now correctly fails
                // instead of silently registering a brand-new random ID
                // (that mismatch was the "sometimes matches, sometimes
                // doesn't" bug). First-time enrollment → registrationOnly,
                // which still blocks registering a face that's already
                // someone else's.
                faceIdMode: (_userStoredFaceId != null && _userStoredFaceId!.isNotEmpty)
                    ? FaceIdMode.verificationOnly
                    : FaceIdMode.registrationOnly,
                // Lowered from 0.82 — 0.82 was rejecting genuine matches
                // under normal lighting/angle variance. Tune further based
                // on real-world false-accept/false-reject rates.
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
                            : "Clocked In: --:--:--",
                        style: TextStyle(
                          fontSize: 18,
                          color: Colors.grey[400],
                        ),
                      ),
                      const SizedBox(height: 30),
                      _buildMatchComparison(),
                      const SizedBox(height: 30),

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