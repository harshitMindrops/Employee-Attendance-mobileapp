import 'dart:convert';
import 'package:animated_text_kit/animated_text_kit.dart';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/view/Screen/settings.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io' show File, InternetAddress, Platform;
import 'package:connectivity_plus/connectivity_plus.dart';
import '../../model/employee_model.dart';
import '../../service/Tracking Service.dart';
import '../../service/api_service.dart';
import '../../service/battery_services.dart';
import '../../service/db_service.dart';
import '../auth/phone.dart';
import 'about.dart';
import 'capture_preview_screen.dart';
import 'face_recognition_ClockIn.dart';
import 'face_recognition_ClockOut.dart';

class MyHomePage extends StatefulWidget {
  MyHomePage({super.key});

  @override
  MyHomePageState createState() => MyHomePageState();
}

class MyHomePageState extends State<MyHomePage> {
  String _warningState = "";
  bool _visibleWarning = false;
  final _dbService = DbService();
  bool _isLoading = true;
  EmployeeModel? _user;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  bool _isSyncing = false;
  Timer? _backgroundSyncTimer;
  List<File> _images = [];
  List<File> _selectedImages = [];
  bool _showImageSheet = false;
  final ImagePicker _picker = ImagePicker();
  final int _maxImages = 5;
  bool _isLoggedIn = false;
  bool _hasLocationAlways = true;

  @override
  void initState() {
    super.initState();
    init();
    _setupConnectivityListener();
    _startBackgroundSync();
    _checkLoginStatus();
  }

  Future<void> init() async {
    String warningState = "";
    bool visibleWarning = false;

    if (!mounted) return;

    await SettingsPageState.initSettings();

    await _loadData();
    await _checkLocationAlwaysStatus();

    if (mounted) {
      setState(() {
        _warningState = warningState;
        _visibleWarning = visibleWarning;
        _isLoading = false;
      });
    }
  }

  Future<void> _checkLoginStatus() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    final prefs = await SharedPreferences.getInstance();
    final userId =
        prefs.getString('user_id') ??
        _user?.id ??
        _user?.employeeId ??
        '';
    final authToken = prefs.getString('auth_token');

    bool resolvedLoggedIn = false;

    // 1. First check local DB for today's attendance
    await _dbService.init();
    final localToday =
        userId.isNotEmpty ? await _dbService.getTodayAttendance(userId) : null;
    final bool hasUnsyncedLocal =
        localToday != null && localToday['synced'] == 0;

    if (localToday != null && localToday['clockOut'] != null) {
      // User clocked out locally today -> ALWAYS clocked out!
      resolvedLoggedIn = false;
      await prefs.setBool('isClockedIn', false);
      print('Local DB has clockOut for today -> resolvedLoggedIn = false');
    } else if (hasUnsyncedLocal &&
        localToday['clockIn'] != null &&
        localToday['clockOut'] == null) {
      // User clocked in locally offline and has not clocked out -> Clocked in!
      resolvedLoggedIn = true;
      await prefs.setBool('isClockedIn', true);
      print('Local DB has unsynced clockIn -> resolvedLoggedIn = true');
    } else if (userId.isNotEmpty && authToken != null && await _isOnline()) {
      // No conflicting unsynced local state: query online API
      final result = await ApiService().getLoginStatus();
      print("Login Status API Result: $result");

      if (result['success'] == true) {
        resolvedLoggedIn = result['response'] == true;
        await prefs.setBool('isClockedIn', resolvedLoggedIn);

        final attendance = result['attendance'];
        if (attendance != null) {
          final attId = attendance['id']?.toString();
          if (attId != null && resolvedLoggedIn) {
            await prefs.setString('attendance_id', attId);
          }
          final clockIn = attendance['clockIn']?.toString();
          final clockOut = attendance['clockOut']?.toString();
          final date =
              attendance['Date']?.toString() ??
              (clockIn != null && clockIn.length >= 10
                  ? clockIn.substring(0, 10)
                  : DateTime.now().toIso8601String().substring(0, 10));
          final userName = _user?.name ?? prefs.getString('user_name') ?? '';

          // Only cache from server if local does not have unsynced changes
          final currentLocal = await _dbService.getTodayAttendance(userId);
          if (currentLocal == null || currentLocal['synced'] != 0) {
            if (clockIn != null) {
              await _dbService.insertOrUpdateAttendance(
                employeeId: userId,
                name: userName,
                timestamp: clockIn,
                date: date,
                isClockIn: true,
                synced: 1,
              );
            }
            if (clockOut != null) {
              await _dbService.insertOrUpdateAttendance(
                employeeId: userId,
                name: userName,
                timestamp: clockOut,
                date: date,
                isClockIn: false,
                synced: 1,
              );
            }
          }
        }
      } else {
        // API failed: rely on local state
        if (localToday != null) {
          final hasIn = localToday['clockIn'] != null;
          final hasOut = localToday['clockOut'] != null;
          resolvedLoggedIn = hasIn && !hasOut;
        } else {
          resolvedLoggedIn = prefs.getBool('isClockedIn') ?? false;
        }
      }
    } else {
      // Offline fallback
      if (localToday != null) {
        final hasIn = localToday['clockIn'] != null;
        final hasOut = localToday['clockOut'] != null;
        resolvedLoggedIn = hasIn && !hasOut;
      } else {
        resolvedLoggedIn = prefs.getBool('isClockedIn') ?? false;
      }
    }

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _isLoggedIn = resolvedLoggedIn;
      print('Homepage _isLoggedIn updated to: $_isLoggedIn');
    });

    // Start or stop tracking accordingly
    if (_isLoggedIn) {
      final activeUserId =
          userId.isNotEmpty
              ? userId
              : (prefs.getString('user_id') ??
                  _user?.id ??
                  _user?.employeeId ??
                  '');
      if (activeUserId.isNotEmpty) {
        if (!mounted) return;
        await TrackingService().startTracking(
          userId: activeUserId,
          context: context,
        );
      }
    } else {
      try {
        await TrackingService().stopTracking();
      } catch (e) {
        print('Error stopping tracking in _checkLoginStatus: $e');
      }
    }

    // If there are unsynced records and online, trigger background sync
    if (hasUnsyncedLocal && await _isOnline()) {
      unawaited(syncData(isManual: false));
    }

    await _checkLocationAlwaysStatus();
  }

  Future<void> _loadData() async {
    try {
      await _dbService.init();
      _user = await _dbService.getUser();

      if (_user == null) {
        print('No user found in database');
        Fluttertoast.showToast(
          msg: 'No user data found. Please log in again.',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
        await signOut();
        return;
      }

      // Note: faceJpg/templates check removed — face verification now uses
      // flutter_face_liveness face_id, not legacy MobileFaceNet embeddings.

      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      print('Error loading data: $e');
      Fluttertoast.showToast(
        msg: 'Error loading data: $e',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.red,
        textColor: Colors.white,
      );
    }
  }

  void _setupConnectivityListener() {
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      List<ConnectivityResult> results,
    ) async {
      if (results.any((result) => result != ConnectivityResult.none) &&
          mounted) {
        if (await _isOnline()) {
          await syncData(isManual: false);
          if (mounted) {
            await _checkLoginStatus();
          }
        }
      }
    });
  }

  void _startBackgroundSync() {
    _backgroundSyncTimer = Timer.periodic(Duration(minutes: 5), (timer) async {
      if (mounted && await _isOnline() && !_isSyncing) {
        await syncData(isManual: false);
        if (mounted) {
          await _checkLoginStatus();
        }
      }
    });
  }

  Future<bool> _isOnline() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      return !connectivityResult.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  Future<void> syncData({required bool isManual}) async {
    if (_isSyncing) {
      print('Sync skipped: Already syncing');
      return;
    }

    setState(() {
      _isSyncing = true;
    });

    bool syncSuccessful = false;
    try {
      syncSuccessful = await ApiService().syncPendingAttendance();
      if (isManual && mounted) {
        Fluttertoast.showToast(
          msg: syncSuccessful ? 'Sync complete.' : 'Sync completed with errors.',
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: syncSuccessful ? Colors.green : Colors.orange,
          textColor: Colors.white,
        );
      }
    } catch (e) {
      syncSuccessful = false;
      print('Sync error: $e');
      if (isManual && mounted) {
        Fluttertoast.showToast(
          msg: 'Sync error: $e',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSyncing = false;
        });
        await _checkLoginStatus();
      }
    }

    print(
      'Sync completed: ${syncSuccessful ? 'Success' : 'Failed'}, Manual: $isManual',
    );
  }

  Future<void> _refresh() async {
    setState(() {
      _isLoading = true;
    });
    if (await _isOnline()) {
      await syncData(isManual: false);
    }
    await _loadData();
    await _checkLoginStatus();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> signOut() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('auth_token');
      await prefs.remove('user_id');
      await prefs.remove('user_name');
      await prefs.remove('user_phone');
      await _dbService.deleteAllPersons();

      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => MyPhone()),
        );
      }

      Fluttertoast.showToast(
        msg: 'Logged out successfully',
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.green,
        textColor: Colors.white,
      );
    } catch (e) {
      print('Error during sign out: $e');
      if (mounted) {
        Fluttertoast.showToast(
          msg: 'Error logging out: $e',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
      }
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_images.length >= _maxImages) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Maximum 5 photos allowed')));
      return;
    }
    final XFile? pickedFile = await _picker.pickImage(source: source);
    if (pickedFile != null) {
      setState(() {
        _images.add(File(pickedFile.path));
      });
    }
  }

  void _showPickerOptions() {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext bc) {
        return SafeArea(
          child: Wrap(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Gallery'),
                onTap: () {
                  Navigator.of(bc).pop();
                  _pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera),
                title: const Text('Camera'),
                onTap: () {
                  Navigator.of(bc).pop();
                  _pickImage(ImageSource.camera);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // Compress image before adding
  Future<File?> _compressImage(File file) async {
    final result = await FlutterImageCompress.compressWithFile(
      file.absolute.path,
      minWidth: 800,
      minHeight: 800,
      quality: 85,
    );
    if (result == null) return null;
    final compressedFile = File(
      '${file.parent.path}/compressed_${file.path.split('/').last}',
    );
    await compressedFile.writeAsBytes(result);
    return compressedFile;
  }

  // Show modal sheet for image options
  void _showImageOptionsSheet() {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext bc) {
        return SafeArea(
          child: Wrap(
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Upload Image'),
                onTap: () async {
                  Navigator.of(bc).pop();
                  final XFile? pickedFile = await _picker.pickImage(
                    source: ImageSource.gallery,
                  );
                  if (pickedFile != null &&
                      _selectedImages.length < _maxImages) {
                    final compressed = await _compressImage(
                      File(pickedFile.path),
                    );
                    if (compressed != null) {
                      setState(() {
                        _selectedImages.add(compressed);
                      });
                      _showSelectedImagesSheet(context);
                    }
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera),
                title: const Text('Take Photo'),
                onTap: () async {
                  Navigator.of(bc).pop();
                  final XFile? pickedFile = await _picker.pickImage(
                    source: ImageSource.camera,
                  );
                  if (pickedFile != null &&
                      _selectedImages.length < _maxImages) {
                    final compressed = await _compressImage(
                      File(pickedFile.path),
                    );
                    if (compressed != null) {
                      setState(() {
                        _selectedImages.add(compressed);
                      });
                      _showSelectedImagesSheet(context);
                    }
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showSelectedImagesSheet(BuildContext parentContext) {
    List<File> tempSelectedImages = List.from(_selectedImages);

    showModalBottomSheet(
      context: parentContext,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext modalContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter modalSetState) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(24),
                  topRight: Radius.circular(24),
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16.0),
                        color: const Color(0xFFF5F5F5),
                        child: Center(
                          child: Text(
                            'Selected Images',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF192155),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Images (${tempSelectedImages.length}/$_maxImages)',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF192155),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (tempSelectedImages.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text(
                            'No images selected',
                            style: TextStyle(fontSize: 14, color: Colors.grey),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: tempSelectedImages.length,
                            itemBuilder: (context, index) {
                              final file = tempSelectedImages[index];
                              final fileName = 'file ${index + 1}';
                              final fileSize =
                                  (file.lengthSync() / (1024 * 1024))
                                      .toStringAsFixed(1) +
                                  'MB';
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8.0),
                                padding: const EdgeInsets.all(8.0),
                                color: const Color(0xFFF5F5F5),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.image,
                                          color: Color(0xFF192155),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            fileName,
                                            style: const TextStyle(
                                              fontSize: 14,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.remove_red_eye,
                                            color: Colors.blue,
                                          ),
                                          onPressed: () {
                                            showGeneralDialog(
                                              context: context,
                                              barrierDismissible: true,
                                              barrierLabel: 'Image Preview',
                                              pageBuilder: (
                                                context,
                                                anim1,
                                                anim2,
                                              ) {
                                                return Center(
                                                  child: Material(
                                                    color: Colors.transparent,
                                                    child: Container(
                                                      margin:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 24,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.white,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              16,
                                                            ),
                                                        boxShadow: [
                                                          BoxShadow(
                                                            color:
                                                                Colors.black26,
                                                            blurRadius: 12,
                                                            offset:
                                                                const Offset(
                                                                  0,
                                                                  6,
                                                                ),
                                                          ),
                                                        ],
                                                      ),
                                                      child: Stack(
                                                        children: [
                                                          Padding(
                                                            padding:
                                                                const EdgeInsets.fromLTRB(
                                                                  24,
                                                                  56,
                                                                  24,
                                                                  24,
                                                                ),
                                                            child: Column(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                const Text(
                                                                  'Image Preview',
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        22,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .bold,
                                                                  ),
                                                                ),
                                                                const SizedBox(
                                                                  height: 16,
                                                                ),
                                                                Divider(
                                                                  height: 1,
                                                                  thickness: 1,
                                                                  color:
                                                                      Colors
                                                                          .grey,
                                                                ),
                                                                const SizedBox(
                                                                  height: 16,
                                                                ),
                                                                SizedBox(
                                                                  width:
                                                                      double
                                                                          .maxFinite,
                                                                  height: 400,
                                                                  child: ClipRRect(
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                          8,
                                                                        ),
                                                                    child: Image.file(
                                                                      file,
                                                                      fit:
                                                                          BoxFit
                                                                              .contain,
                                                                    ),
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          Positioned(
                                                            top: 12,
                                                            right: 12,
                                                            child: InkWell(
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    24,
                                                                  ),
                                                              onTap:
                                                                  () =>
                                                                      Navigator.of(
                                                                        context,
                                                                      ).pop(),
                                                              child: Container(
                                                                padding:
                                                                    const EdgeInsets.all(
                                                                      8,
                                                                    ),
                                                                decoration: BoxDecoration(
                                                                  shape:
                                                                      BoxShape
                                                                          .circle,
                                                                  color:
                                                                      Colors
                                                                          .grey[200],
                                                                ),
                                                                child:
                                                                    const Icon(
                                                                      Icons
                                                                          .close,
                                                                      size: 20,
                                                                    ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              },
                                              transitionBuilder: (
                                                context,
                                                anim1,
                                                anim2,
                                                child,
                                              ) {
                                                return FadeTransition(
                                                  opacity: anim1,
                                                  child: child,
                                                );
                                              },
                                              transitionDuration:
                                                  const Duration(
                                                    milliseconds: 250,
                                                  ),
                                            );
                                          },
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.close,
                                            color: Colors.red,
                                          ),
                                          onPressed: () {
                                            modalSetState(() {
                                              tempSelectedImages.removeAt(
                                                index,
                                              );
                                            });
                                            setState(() {
                                              _selectedImages = List.from(
                                                tempSelectedImages,
                                              );
                                            });
                                          },
                                        ),
                                      ],
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        left: 32.0,
                                      ),
                                      child: Text(
                                        '($fileSize)',
                                        style: const TextStyle(fontSize: 14),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 16),
                      if (_isLoading)
                        Column(
                          children: [
                            AnimatedTextKit(
                              animatedTexts: [
                                TypewriterAnimatedText(
                                  'Uploading Images .....',
                                  textStyle: GoogleFonts.poppins(
                                    color: Color(0xFF5097C9),
                                    fontSize: 18,
                                    fontWeight: FontWeight.w500,
                                    decoration: TextDecoration.none,
                                    shadows: [
                                      Shadow(
                                        blurRadius: 10.0,
                                        color: Colors.black.withOpacity(0.3),
                                        offset: Offset(2, 2),
                                      ),
                                    ],
                                  ),
                                  speed: Duration(milliseconds: 100),
                                ),
                              ],
                              repeatForever: true,
                            ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          ElevatedButton(
                            onPressed:
                                tempSelectedImages.isNotEmpty && !_isLoading
                                    ? () {
                                      modalSetState(() {
                                        tempSelectedImages.clear();
                                      });
                                      setState(() {
                                        _selectedImages.clear();
                                      });
                                    }
                                    : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  tempSelectedImages.isNotEmpty && !_isLoading
                                      ? const Color(0xFFF1652D) // Light orange
                                      : Colors.grey[200],
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8.0),
                              ),
                              minimumSize: const Size(100, 48),
                            ),
                            child: const Text('Reset'),
                          ),
                          ElevatedButton(
                            onPressed:
                                tempSelectedImages.length < _maxImages &&
                                        !_isLoading
                                    ? () async {
                                      Navigator.pop(modalContext);
                                      _showImageOptionsSheet();
                                    }
                                    : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  tempSelectedImages.length < _maxImages &&
                                          !_isLoading
                                      ? Colors.blue
                                      : Colors.grey[200],
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8.0),
                              ),
                              minimumSize: const Size(100, 48),
                            ),
                            child: const Text('Add'),
                          ),
                          ElevatedButton(
                            onPressed:
                                tempSelectedImages.isNotEmpty && !_isLoading
                                    ? () async {
                                      modalSetState(() {
                                        _isLoading = true;
                                      });
                                      try {
                                        await _submitImages(parentContext);
                                        modalSetState(() {
                                          _isLoading = false;
                                        });
                                        Navigator.pop(modalContext);
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Submission Successful!',
                                            ),
                                            backgroundColor: Colors.green,
                                            duration: Duration(seconds: 2),
                                          ),
                                        );
                                      } catch (e) {
                                        modalSetState(() {
                                          _isLoading = false;
                                        });
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Submission Failed: $e',
                                            ),
                                            backgroundColor: Colors.red,
                                            duration: const Duration(
                                              seconds: 2,
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                    : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  tempSelectedImages.isNotEmpty && !_isLoading
                                      ? Colors.green
                                      : Colors.grey[200],
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8.0),
                              ),
                              minimumSize: const Size(100, 48),
                            ),
                            child:
                                _isLoading
                                    ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2,
                                      ),
                                    )
                                    : const Text('Submit'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // Reset image list
  void _resetImages() {
    setState(() {
      _selectedImages.clear();
    });
    _showImageOptionsSheet();
  }

  // Add more images
  void _addImage() {
    if (_selectedImages.length < _maxImages) {
      _showImageOptionsSheet();
    }
  }

  // Submit images
  Future<void> _submitImages(BuildContext context) async {
    if (_selectedImages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add at least one photo')),
      );
      return;
    }
    setState(() {
      _isLoading = true;
    });
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location services are disabled')),
        );
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location permissions are denied')),
          );
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Location permissions are permanently denied'),
          ),
        );
        return;
      }
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      final response = await ApiService().postTravelLog(
        photos: _selectedImages,
        latitude: position.latitude.toString(),
        longitude: position.longitude.toString(),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        setState(() {
          _selectedImages.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Successfully uploaded photos'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to upload photos'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
      );
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _checkLocationAlwaysStatus() async {
    try {
      if (!Platform.isAndroid) return;
      final status = await Permission.locationAlways.status;
      if (mounted) {
        setState(() {
          _hasLocationAlways = status.isGranted;
        });
      }
    } catch (_) {}
  }

  // Check and request permissions
  Future<bool> _checkAndRequestPermissions() async {
    try {
      bool locationGranted = await _checkLocationPermissions();
      return locationGranted;
    } catch (e) {
      print('Error checking permissions: $e');
      return false;
    }
  }

  Future<bool> _checkLocationPermissions() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await Geolocator.openLocationSettings();
        return false;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        return false;
      }

      if (Platform.isAndroid) {
        final alwaysStatus = await Permission.locationAlways.status;
        if (!alwaysStatus.isGranted) {
          final requested = await Permission.locationAlways.request();
          await _checkLocationAlwaysStatus();
          return requested.isGranted;
        }
      }

      await _checkLocationAlwaysStatus();
      return true;
    } catch (e) {
      print('Error checking location permissions: $e');
      return false;
    }
  }

  // Show rich explanatory dialog if Location Always is missing
  void _showLocationAlwaysExplanationDialog() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder:
          (BuildContext dialogContext) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
            contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF9800).withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.location_on_rounded,
                    color: Color(0xFFE65100),
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Location Permission',
                    style: GoogleFonts.poppins(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF182D3B),
                    ),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Continuous shift & travel tracking requires "Allow all the time" permission.',
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    color: const Color(0xFF555555),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4F8FB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD9E7F2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '📌 How to enable:',
                        style: GoogleFonts.poppins(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF182D3B),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '1. Tap "Continue" below.\n'
                        '2. Go to Permissions > Location in Settings.\n'
                        '3. Select "Allow all the time".',
                        style: GoogleFonts.poppins(
                          fontSize: 11.5,
                          color: const Color(0xFF445566),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF666666),
                          side: const BorderSide(color: Color(0xFFCCCCCC)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.poppins(fontSize: 13),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        onPressed: () async {
                          Navigator.pop(dialogContext);

                          // 1. Check if GPS is enabled
                          final serviceEnabled =
                              await Geolocator.isLocationServiceEnabled();
                          if (!serviceEnabled) {
                            await Geolocator.openLocationSettings();
                            return;
                          }

                          // 2. Ensure foreground location permission is granted first
                          var fgStatus = await Permission.location.status;
                          if (!fgStatus.isGranted) {
                            fgStatus = await Permission.location.request();
                            if (!fgStatus.isGranted) {
                              if (fgStatus.isPermanentlyDenied) {
                                await openAppSettings();
                              }
                              return;
                            }
                          }

                          // 3. Request "Allow all the time" (or fallback to App Settings)
                          final alwaysStatus =
                              await Permission.locationAlways.request();
                          if (!alwaysStatus.isGranted) {
                            await TrackingService().openTrackingIssueSettings('open_permission_settings');
                          }
                          await _checkLocationAlwaysStatus();

                          if (_hasLocationAlways && _isLoggedIn && mounted) {
                            final activeUserId =
                                _user?.id ?? _user?.employeeId ?? '';
                            if (activeUserId.isNotEmpty) {
                              await TrackingService().startTracking(
                                userId: activeUserId,
                                context: context,
                              );
                            }
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF3F85B5),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(
                          'Continue',
                          style: GoogleFonts.poppins(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
    );
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    _backgroundSyncTimer?.cancel();
    super.dispose();
  }

  // Capture with Location: opens camera, gets GPS, navigates to preview
  Future<void> _captureWithLocation() async {
    try {
      // Check location permissions first
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location services are disabled')),
          );
        }
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Location permissions are denied')),
            );
          }
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permissions are permanently denied'),
            ),
          );
        }
        return;
      }

      // Open Camera
      final XFile? pickedFile = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (pickedFile == null) return;

      // Get current position
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      // Navigate to preview screen
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CapturePreviewScreen(
              imageFile: File(pickedFile.path),
              position: position,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // Manual Location Log: gets current GPS location and queues it offline/online
  Future<void> _manualLocationLog() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location services are disabled')),
          );
        }
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Location permissions are denied')),
            );
          }
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permissions are permanently denied'),
            ),
          );
        }
        return;
      }

      Fluttertoast.showToast(
        msg: "Capturing location...",
        toastLength: Toast.LENGTH_SHORT,
      );

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      final prefs = await SharedPreferences.getInstance();
      final userId =
          prefs.getString('user_id') ?? _user?.id ?? _user?.employeeId ?? '';
      if (userId.isNotEmpty) {
        await _dbService.init();
        await _dbService.insertLocationLog(
          userId: userId,
          attendanceId: prefs.getString('attendance_id'),
          latitude: position.latitude,
          longitude: position.longitude,
          accuracy: position.accuracy,
          speed: position.speed,
          heading: position.heading,
          altitude: position.altitude,
          capturedAt: DateTime.now().toIso8601String(),
        );

        if (await _isOnline()) {
          unawaited(syncData(isManual: false));
        }

        Fluttertoast.showToast(
          msg: "Location logged successfully!",
          toastLength: Toast.LENGTH_SHORT,
          backgroundColor: Colors.green,
          textColor: Colors.white,
        );
      }
    } catch (e) {
      Fluttertoast.showToast(
        msg: "Error logging location: $e",
        toastLength: Toast.LENGTH_SHORT,
        backgroundColor: Colors.red,
        textColor: Colors.white,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F8FB),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: const Color(0xFF5097C9),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Padding(
            padding: const EdgeInsets.only(
              left: 20.0,
              right: 20.0,
              top: 16.0,
              bottom: 100.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Warning Banner
                Visibility(
                  visible: _visibleWarning,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    margin: const EdgeInsets.only(bottom: 16.0),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD32F2F),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _warningState,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontSize: 13,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),

                // Loading state
                if (_isLoading && _user == null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 100),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const CircularProgressIndicator(
                            color: Color(0xFF5097C9),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Loading user data...',
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              color: const Color(0xFF6B7F74),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  // Header Greeting & Date Pill
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _user?.name != null
                                  ? 'Hello, ${_user!.name.split(' ').first} 👋'
                                  : 'Daily Attendance',
                              style: GoogleFonts.poppins(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF182D3B),
                                letterSpacing: -0.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Mark your presence with AI verification',
                              style: GoogleFonts.poppins(
                                fontSize: 13,
                                color: const Color(0xFF6B7F74),
                                fontWeight: FontWeight.w400,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _isLoggedIn
                              ? const Color(0xFFE5F1FA)
                              : const Color(0xFFFFF3E0),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _isLoggedIn
                                ? const Color(0xFFD5E7F6)
                                : const Color(0xFFFFE0B2),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isLoggedIn
                                    ? const Color(0xFF3F85B5)
                                    : const Color(0xFFE65100),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _isLoggedIn ? 'Clocked In' : 'Clocked Out',
                              style: GoogleFonts.poppins(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _isLoggedIn
                                    ? const Color(0xFF3F85B5)
                                    : const Color(0xFFE65100),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Location Permission Warning Banner if "Allow all the time" is missing
                  if (!_hasLocationAlways) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 18),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF4E5),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFFFD599)),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFE65100).withValues(alpha: 0.06),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF9800).withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.location_on_rounded,
                              color: Color(0xFFE65100),
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Set Location: "Allow all the time"',
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFFE65100),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Required to track shift hours and travel in the background.',
                                  style: GoogleFonts.poppins(
                                    fontSize: 11,
                                    color: const Color(0xFF7A4B00),
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: _showLocationAlwaysExplanationDialog,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFE65100),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              textStyle: GoogleFonts.poppins(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              elevation: 0,
                            ),
                            child: const Text('Fix Now'),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Clock In / Clock Out Cards
                  Row(
                    children: [
                      // Clock In Card
                      Expanded(
                        child: GestureDetector(
                          onTap: _user != null && !_isLoggedIn
                              ? () async {
                                  bool hasPermissions =
                                      await _checkAndRequestPermissions();
                                  if (hasPermissions) {
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            FaceRecognitionClockIn(
                                              user: _user!,
                                            ),
                                      ),
                                    );
                                    if (mounted) {
                                      await _checkLoginStatus();
                                    }
                                  } else {
                                    _showLocationAlwaysExplanationDialog();
                                  }
                                }
                              : null,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: 180,
                            decoration: BoxDecoration(
                              color: !_isLoggedIn
                                  ? const Color(0xFF5097C9)
                                  : const Color(0xFFE8ECE9),
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: !_isLoggedIn
                                      ? const Color(0xFF5097C9).withValues(alpha: 0.35)
                                      : Colors.black.withValues(alpha: 0.04),
                                  blurRadius: 16,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 60,
                                  height: 60,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: !_isLoggedIn
                                        ? Colors.white.withValues(alpha: 0.15)
                                        : Colors.grey.shade300,
                                    border: Border.all(
                                      color: !_isLoggedIn
                                          ? Colors.white.withValues(alpha: 0.4)
                                          : Colors.grey.shade400,
                                      width: 2,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.login_rounded,
                                    size: 28,
                                    color: !_isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade500,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Clock In',
                                  style: GoogleFonts.poppins(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: !_isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  !_isLoggedIn
                                      ? 'Tap to start shift'
                                      : 'Already done',
                                  style: GoogleFonts.poppins(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: !_isLoggedIn
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.grey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 14),

                      // Clock Out Card
                      Expanded(
                        child: GestureDetector(
                          onTap: _user != null && _isLoggedIn
                              ? () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          FaceRecognitionClockOut(
                                            user: _user!,
                                          ),
                                    ),
                                  );
                                  if (mounted) {
                                    await _checkLoginStatus();
                                  }
                                }
                              : null,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: 180,
                            decoration: BoxDecoration(
                              color: _isLoggedIn
                                  ? const Color(0xFFE53935)
                                  : const Color(0xFFE8ECE9),
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: _isLoggedIn
                                      ? const Color(0xFFC62828).withValues(alpha: 0.35)
                                      : Colors.black.withValues(alpha: 0.04),
                                  blurRadius: 16,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 60,
                                  height: 60,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isLoggedIn
                                        ? Colors.white.withValues(alpha: 0.15)
                                        : Colors.grey.shade300,
                                    border: Border.all(
                                      color: _isLoggedIn
                                          ? Colors.white.withValues(alpha: 0.4)
                                          : Colors.grey.shade400,
                                      width: 2,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.logout_rounded,
                                    size: 28,
                                    color: _isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade500,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Clock Out',
                                  style: GoogleFonts.poppins(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: _isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _isLoggedIn
                                      ? 'Tap to end shift'
                                      : 'Not available',
                                  style: GoogleFonts.poppins(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: _isLoggedIn
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.grey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 32),

                  // Actions Header
                  Text(
                    'Quick Actions',
                    style: GoogleFonts.poppins(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF182D3B),
                      letterSpacing: -0.3,
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Actions Card
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                      border: Border.all(
                        color: const Color(0xFFE8F2EC),
                        width: 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        // Add Location Manually
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(20),
                              topRight: Radius.circular(20),
                            ),
                            onTap: _isLoggedIn ? _manualLocationLog : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 16,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: _isLoggedIn
                                          ? const Color(0xFFE5F1FA)
                                          : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      Icons.location_on_outlined,
                                      color: _isLoggedIn
                                          ? const Color(0xFF5097C9)
                                          : Colors.grey.shade400,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Manual Location Log',
                                          style: GoogleFonts.poppins(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: _isLoggedIn
                                                ? const Color(0xFF182D3B)
                                                : Colors.grey.shade400,
                                          ),
                                        ),
                                        Text(
                                          'Record current site GPS coordinates',
                                          style: GoogleFonts.poppins(
                                            fontSize: 12,
                                            color: const Color(0xFF6B7F74),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: _isLoggedIn
                                        ? const Color(0xFF8A9E93)
                                        : Colors.grey.shade300,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: Colors.grey.shade200,
                        ),

                        // Capture with Location
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: const BorderRadius.only(
                              bottomLeft: Radius.circular(20),
                              bottomRight: Radius.circular(20),
                            ),
                            onTap: _isLoggedIn ? _captureWithLocation : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 16,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: _isLoggedIn
                                          ? const Color(0xFFE5F1FA)
                                          : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      Icons.camera_alt_outlined,
                                      color: _isLoggedIn
                                          ? const Color(0xFF5097C9)
                                          : Colors.grey.shade400,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Capture with Location',
                                          style: GoogleFonts.poppins(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: _isLoggedIn
                                                ? const Color(0xFF182D3B)
                                                : Colors.grey.shade400,
                                          ),
                                        ),
                                        Text(
                                          'Take site photo with auto-tagged GPS',
                                          style: GoogleFonts.poppins(
                                            fontSize: 12,
                                            color: const Color(0xFF6B7F74),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: _isLoggedIn
                                        ? const Color(0xFF8A9E93)
                                        : Colors.grey.shade300,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      // Capture & Upload FAB
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor:
            _isLoggedIn ? const Color(0xFF5097C9) : Colors.grey.shade400,
        elevation: 3,
        onPressed: _isLoggedIn && _selectedImages.length < _maxImages
            ? _captureWithLocation
            : null,
        icon: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
        label: Text(
          'Capture & Upload',
          style: GoogleFonts.poppins(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
    );
  }
}