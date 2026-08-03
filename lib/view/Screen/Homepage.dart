import 'dart:convert';
import 'package:animated_text_kit/animated_text_kit.dart';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/view/Screen/settings.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'dart:async';
import 'package:facesdk_plugin/facesdk_plugin.dart';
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
  final _facesdkPlugin = FacesdkPlugin();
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

  @override
  void initState() {
    super.initState();
    init();
    _setupConnectivityListener();
    _startBackgroundSync();
    _checkLoginStatus();
  }

  Future<void> init() async {
    int facepluginState = -1;
    String warningState = "";
    bool visibleWarning = false;

    try {
      if (Platform.isAndroid) {
        facepluginState =
            await _facesdkPlugin.setActivation(
              "PjnUMBHfBhtT/oa8ySF6mwinqAj2oBls4vSsDmsdrpL/xHwPLtq9Dll/4IIe2KIkXQEh81/21yQhK"
              "AUQOmCvuuNcaZX+DS/EBhinprH+Y+XBzdGz2KWKEZjeDnhoSo8ql1CDDmMiCdRleZ7PbcPv10/dkdI"
              "mwGLFerErQxL/qKIz+8CQqOryw/7RjpNgkbpufY+Nd635HN3dbG4Z+AKdpsl2hB+hl/16O1IhQiGia"
              "4V2+1q9PsFfj6HFST+CQD17kXfsXkoQzMsFwQn4BSuyiiPUdHfJ+EFYMoeF96Jhqfe1CH3af41l0wK"
              "LNqXthBE24m96v06lDFPXkxDOCZCzug==",
            ) ??
            -1;
      } else {
        facepluginState =
            await _facesdkPlugin.setActivation(
              "LvqLS/kUqek3yNzQYaskd7H2oQZeZ/9msTJ16au/DAz0ZcDtnJUqlY6Du5YffkGKZ2oWlCrE8JBJfb"
              "rVcPvchPnZv6ZDOSZ9R1JCg+KlmyCQ2s6Xre6nhcjoAjvKbVhY3wFpwWOeKuvsCzv6hmKf5YBUMa6I"
              "yTwcqsoCKbcVq5mJDWbWpQXwKOiFXwhmyXHBruWzI1Jd6i6cNzYRixgqLWi1sS3Kak5EiHhc91TKPd"
              "LmZkLQQwWxr2OFSS8s3MRhrooAxxRU7XVglU+cg7tpqjvMcUSfbcLE8OYCV8DDIZfbBpEp5y1YN/gg"
              "OpX04tojhkSIhX9l5MRTiZfMdovaZg=",
            ) ??
            -1;
      }

      if (facepluginState == 0) {
        facepluginState = await _facesdkPlugin.init() ?? -1;
      }
    } catch (e) {
      print('Error during FaceSDK activation/init: $e');
    }

    if (!mounted) return;

    await SettingsPageState.initSettings();
    final prefs = await SharedPreferences.getInstance();
    int? livenessLevel = prefs.getInt("liveliness_level");

    try {
      await _facesdkPlugin.setParam({
        'check_liveness_level': livenessLevel ?? 0,
      });
    } catch (e) {
      print('Error setting FaceSDK params: $e');
    }

    await _loadData();

    // FaceSDK Error Codes (from facesdk_api.h):
    // 0 = SDK_SUCCESS
    // -1 = SDK_LICENSE_KEY_ERROR (Invalid license key)
    // -2 = SDK_LICENSE_APPID_ERROR (License doesn't match app ID/bundle ID)
    // -3 = SDK_LICENSE_EXPIRED (License expired)
    // -4 = SDK_NO_ACTIVATED (Not activated)
    // -5 = SDK_INIT_ERROR (Initialization error)

    if (facepluginState == -1) {
      warningState = "Invalid license key! Please check your FaceSDK license.";
      visibleWarning = true;
      print('FaceSDK Error: Invalid license key (Error Code: -1)');
      print('Android Package: com.kbyai.facerecognition_flutter');
      print('iOS Bundle ID: com.example.employeeTrackingAndAttendanceApp');
    } else if (facepluginState == -2) {
      warningState =
          "License App ID mismatch! License doesn't match app package/bundle ID.";
      visibleWarning = true;
      print('FaceSDK Error: License App ID mismatch (Error Code: -2)');
      print('Android Package: com.kbyai.facerecognition_flutter');
      print('iOS Bundle ID: com.example.employeeTrackingAndAttendanceApp');
      print('Please ensure the license is generated for the correct app IDs.');
    } else if (facepluginState == -3) {
      warningState = "License expired! Please renew your FaceSDK license.";
      visibleWarning = true;
      print('FaceSDK Error: License expired (Error Code: -3)');
    } else if (facepluginState == -4) {
      warningState = "FaceSDK not activated! Please activate the license.";
      visibleWarning = true;
      print('FaceSDK Error: Not activated (Error Code: -4)');
    } else if (facepluginState == -5) {
      warningState =
          "FaceSDK initialization error! Please check the SDK setup.";
      visibleWarning = true;
      print('FaceSDK Error: Initialization error (Error Code: -5)');
    } else if (facepluginState != 0) {
      warningState =
          "FaceSDK error (Code: $facepluginState)! Please contact support.";
      visibleWarning = true;
      print('FaceSDK Error: Unknown error code $facepluginState');
    }

    if (mounted) {
      setState(() {
        _warningState = warningState;
        _visibleWarning = visibleWarning;
        _isLoading = false;
      });
    }
  }

  Future<void> _checkLoginStatus() async {
    setState(() => _isLoading = true);
    final result = await ApiService().getLoginStatus();
    print("Login Status: $result");
    setState(() {
      _isLoading = false;
      _isLoggedIn = result['response'];

      print('Login status: ${_isLoggedIn}');
    });

    // Start tracking if the user is logged in
    if (_isLoggedIn) {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id') ?? '';
      if (userId.isNotEmpty) {
        await TrackingService().startTracking(userId: userId, context: context);
      } else {
        print('User ID is missing, cannot start tracking');
        // Fluttertoast.showToast(
        //   msg: 'User ID not found. Please log in again.',
        //   toastLength: Toast.LENGTH_LONG,
        //   gravity: ToastGravity.BOTTOM,
        //   backgroundColor: Colors.red,
        //   textColor: Colors.white,
        // );
      }
    } else {
      print('User not logged in, tracking not started');
      // Fluttertoast.showToast(
      //   msg: 'Please log in to start location tracking.',
      //   toastLength: Toast.LENGTH_LONG,
      //   gravity: ToastGravity.BOTTOM,
      //   backgroundColor: Colors.red,
      //   textColor: Colors.white,
      // );
    }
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

      if (_user!.faceJpg == null || _user!.templates == null) {
        print('Warning: User ${_user!.name} has no face data');
        Fluttertoast.showToast(
          msg:
              'Face data not available. Please restart the app to process face data.',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.orange,
          textColor: Colors.white,
        );
      }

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
        }
      }
    });
  }

  void _startBackgroundSync() {
    _backgroundSyncTimer = Timer.periodic(Duration(minutes: 5), (timer) async {
      if (mounted && await _isOnline() && !_isSyncing) {
        await syncData(isManual: false);
      }
    });
  }

  Future<bool> _isOnline() async {
    try {
      final result = await InternetAddress.lookup(
        'google.com',
      ).timeout(Duration(seconds: 5));
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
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
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token') ?? '';
      final unsyncedRecords = await _dbService.getUnsyncedAttendance();
      List<int> syncedAttendanceIds = [];

      for (var record in unsyncedRecords) {
        try {
          final response = await http.post(
            Uri.parse(EnvConfig.buildApiUrl("attendance")),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'employeeId': record['employeeId'],
              'name': record['name'],
              'clockIn': record['clockIn'],
              'clockOut': record['clockOut'],
              'date': record['date'],
            }),
          );

          if (response.statusCode == 200 || response.statusCode == 201) {
            await _dbService.markAttendanceAsSynced(record['id'] as int);
            syncedAttendanceIds.add(record['id'] as int);
          } else {
            await _dbService.updateSyncError(
              record['id'] as int,
              'Failed to sync: ${response.statusCode} - ${response.body}',
            );
          }
        } catch (e) {
          await _dbService.updateSyncError(record['id'] as int, e.toString());
        }
      }

      syncSuccessful = true;
      if (isManual && syncedAttendanceIds.isNotEmpty && mounted) {
        showDialog(
          context: context,
          builder:
              (BuildContext dialogContext) => AlertDialog(
                title: const Text('Sync Complete'),
                content: Text(
                  'Successfully synced and removed ${syncedAttendanceIds.length} attendance records from local storage.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('OK'),
                  ),
                ],
              ),
        );
      }
    } catch (e) {
      syncSuccessful = false;
      print('Sync error: $e');
      if (isManual) {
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
    await _loadData();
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

  void _showLogoutDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          title: Row(
            children: const [
              Icon(Icons.logout, color: Color(0xFF0A683A)),
              SizedBox(width: 8),
              Text('Confirm Logout'),
            ],
          ),
          content: const Text.rich(
            TextSpan(
              text: 'Are you sure you want to ',
              children: [
                TextSpan(
                  text: 'logout',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0A683A),
                  ),
                ),
                TextSpan(text: '?'),
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          actions: [
            OutlinedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(dialogContext);
                await signOut();
              },
              icon: const Icon(Icons.exit_to_app),
              label: const Text('Logout'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0A683A),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ],
        );
      },
    );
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
                                    color: Color(0xFF0A683A),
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

  // Check and request permissions
  Future<bool> _checkAndRequestPermissions() async {
    try {
      bool locationPermissionGranted = await _checkLocationPermissions();
      // bool batteryOptimizationDisabled = await _checkBatteryOptimization();
      // return locationPermissionGranted && batteryOptimizationDisabled;
      return locationPermissionGranted;
    } catch (e) {
      print('Error checking permissions: $e');
      return false;
    }
  }

  // Check and request location permissions
  Future<bool> _checkLocationPermissions() async {
    try {
      // Check Android version
      final deviceInfo = DeviceInfoPlugin();
      final androidInfo = await deviceInfo.androidInfo;
      final androidVersion = androidInfo.version.sdkInt;

      // Request location permissions
      bool locationAlwaysGranted = false;

      // For Android 10+ (API 29+), request background location
      if (androidVersion >= 29) {
        var status = await Permission.locationAlways.status;
        if (!status.isGranted) {
          status = await Permission.locationAlways.request();
        }
        locationAlwaysGranted = status.isGranted;
      } else {
        // For older Android versions, request location permission
        var status = await Permission.location.status;
        if (!status.isGranted) {
          status = await Permission.location.request();
        }
        locationAlwaysGranted = status.isGranted;
      }

      return locationAlwaysGranted;
    } catch (e) {
      print('Error checking location permissions: $e');
      return false;
    }
  }

  // Show dialog if permissions are not granted
  void _showPermissionDialog() {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text('Permissions Required'),
            content: Text(
              'This app requires "Location Always" permission. Please enable them in settings.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Cancel'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(context);
                  // Open app settings for the user to enable permissions
                  await openAppSettings();
                },
                child: Text('Open Settings'),
              ),
            ],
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: const Color(0xFF2E7D32),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Padding(
            padding: const EdgeInsets.only(
              left: 20.0,
              right: 20.0,
              top: 12.0,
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
                      horizontal: 12,
                      vertical: 10,
                    ),
                    margin: const EdgeInsets.only(bottom: 16.0),
                    decoration: BoxDecoration(
                      color: Colors.redAccent,
                      borderRadius: BorderRadius.circular(8),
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
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.only(top: 100),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircularProgressIndicator(
                            color: Color(0xFF2E7D32),
                          ),
                          SizedBox(height: 16),
                          Text(
                            'Loading user data...',
                            style: TextStyle(fontSize: 16),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  // Header: Attendance title + subtitle
                  Text(
                    'Track your daily activity',
                    style: GoogleFonts.poppins(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'You can clock in and clock out only once per day.',
                    style: GoogleFonts.poppins(
                      fontSize: 14,
                      color: Colors.black45,
                      fontWeight: FontWeight.w400,
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Clock In / Clock Out Cards
                  Row(
                    children: [
                      // Clock In Card
                      Expanded(
                        child: GestureDetector(
                          onTap: _user != null &&
                                  _user!.faceJpg != null &&
                                  _user!.templates != null &&
                                  !_isLoggedIn
                              ? () async {
                                  bool hasPermissions =
                                      await _checkAndRequestPermissions();
                                  if (hasPermissions) {
                                    Navigator.pushReplacement(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            FaceRecognitionClockIn(
                                              user: _user!,
                                            ),
                                      ),
                                    );
                                  } else {
                                    _showPermissionDialog();
                                  }
                                }
                              : null,
                          child: Container(
                            height: 170,
                            decoration: BoxDecoration(
                              color: !_isLoggedIn
                                  ? const Color(0xFF2E7D32)
                                  : const Color(0xFFBDBDBD),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: !_isLoggedIn
                                      ? const Color(0xFF2E7D32)
                                          .withOpacity(0.3)
                                      : Colors.black.withOpacity(0.08),
                                  blurRadius: 12,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: !_isLoggedIn
                                          ? Colors.white
                                          : Colors.grey.shade400,
                                      width: 3,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.access_time_rounded,
                                    size: 32,
                                    color: !_isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade500,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Clock In',
                                  style: GoogleFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: !_isLoggedIn
                                        ? Colors.white
                                        : Colors.grey.shade600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  !_isLoggedIn
                                      ? 'Ready to clock in'
                                      : 'Already clocked in',
                                  style: GoogleFonts.poppins(
                                    fontSize: 12,
                                    color: !_isLoggedIn
                                        ? Colors.white.withOpacity(0.8)
                                        : Colors.grey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 16),

                      // Clock Out Card
                      Expanded(
                        child: GestureDetector(
                          onTap: _user != null &&
                                  _user!.faceJpg != null &&
                                  _user!.templates != null &&
                                  _isLoggedIn
                              ? () {
                                  Navigator.pushReplacement(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          FaceRecognitionClockOut(
                                            user: _user!,
                                          ),
                                    ),
                                  );
                                }
                              : null,
                          child: Container(
                            height: 170,
                            decoration: BoxDecoration(
                              color: _isLoggedIn
                                  ? const Color(0xFFE0E0E0)
                                  : const Color(0xFFBDBDBD),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.06),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _isLoggedIn
                                          ? Colors.grey.shade600
                                          : Colors.grey.shade400,
                                      width: 3,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.south_west_rounded,
                                    size: 32,
                                    color: _isLoggedIn
                                        ? Colors.grey.shade700
                                        : Colors.grey.shade500,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Clock Out',
                                  style: GoogleFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: _isLoggedIn
                                        ? Colors.grey.shade700
                                        : Colors.grey.shade600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _isLoggedIn
                                      ? 'Ready to clock out'
                                      : 'Not available',
                                  style: GoogleFonts.poppins(
                                    fontSize: 12,
                                    color: Colors.grey.shade500,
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
                    'Actions',
                    style: GoogleFonts.poppins(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Actions Card
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        // Add Location Manually
                        Material(
                          color: Colors.transparent,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 18,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE8F5E9),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.location_on_outlined,
                                    color: Color(0xFF2E7D32),
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    'Add Location Manually',
                                    style: GoogleFonts.poppins(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.black87,
                                    ),
                                  ),
                                ),
                              ],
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
                              bottomLeft: Radius.circular(16),
                              bottomRight: Radius.circular(16),
                            ),
                            onTap: _isLoggedIn ? _captureWithLocation : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 18,
                              ),
                              child: Row(
                                children: [
                                  const SizedBox(width: 54),
                                  Icon(
                                    Icons.camera_alt_outlined,
                                    color: Colors.grey.shade600,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Capture with Location',
                                      style: GoogleFonts.poppins(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.black54,
                                      ),
                                    ),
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
            _isLoggedIn ? const Color(0xFF2E7D32) : Colors.grey,
        onPressed: _isLoggedIn && _selectedImages.length < _maxImages
            ? _captureWithLocation
            : null,
        icon: const Icon(Icons.camera_alt, color: Colors.white, size: 20),
        label: Text(
          'Capture & Upload',
          style: GoogleFonts.poppins(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        elevation: 4,
      ),
    );
  }
}

