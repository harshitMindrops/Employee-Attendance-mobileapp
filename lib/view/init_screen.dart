import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_exif_rotation/flutter_exif_rotation.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:lottie/lottie.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:facesdk_plugin/facesdk_plugin.dart';
import 'package:google_fonts/google_fonts.dart'; // For custom fonts
import 'package:salomon_bottom_bar/salomon_bottom_bar.dart'; // For a modern bottom nav bar
import 'package:animated_text_kit/animated_text_kit.dart';
import '../service/app_version_service.dart';
import '../service/Tracking Service.dart';
import '../service/update_resume_checker.dart';
import '../service/api_service.dart';
import '../service/auth_service.dart';
import '../service/db_service.dart';
import '../model/employee_model.dart';
import 'Screen/Homepage.dart';
import 'Screen/apply for leave.dart';
import 'Screen/employee _data.dart';
import 'Screen/enrollment_screen.dart';
import 'auth/phone.dart';

class bottomNavBar extends StatefulWidget {
  final int? selectedIndex;
  final EmployeeModel? user;
  const bottomNavBar({super.key, this.selectedIndex = 0, this.user});

  @override
  State<bottomNavBar> createState() => _bottomNavBarState();
}

class _bottomNavBarState extends State<bottomNavBar>
    with WidgetsBindingObserver {
  late int _selectedIndex;
  List<Widget> _pages = [];
  List<SalomonBottomBarItem> _navItems = [];
  List<String> _permissions = [];
  final authService = AuthService();
  final dbService = DbService();
  final _facesdkPlugin = FacesdkPlugin();
  bool _isLoading = true;
  String? _userName;
  String? _userPhone;
  String? _userRole;
  String? _userSiteName;
  EmployeeModel? _user;
  bool _isServiceInitialized = false;
  final TrackingService _trackingService = TrackingService();
  final AppVersionService _appVersionService = AppVersionService();
  Timer? _faceExtractTimer;

  // Color Palette
  final Color primaryColor = const Color(0xFF4A90E2); // Blue
  final Color secondaryColor = const Color(0xFF50E3C2); // Teal
  final Color backgroundColor = const Color(0xFFF0F2F5); // Light Gray
  final Color cardColor = Colors.white;
  final Color textColor = const Color(0xFF333333); // Dark Gray
  final Color subtitleColor = const Color(0xFF888888); // Gray

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
    _selectedIndex = widget.selectedIndex!;
    _user = widget.user;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_isServiceInitialized) {
        _isServiceInitialized = await _trackingService.initializeService(
          context: context,
        );
      }
      await _trackingService.reconcileTrackingState(context: context);
      await _checkAndResumeTracking();
    });

    _faceExtractTimer = Timer.periodic(const Duration(minutes: 1), (_) async {
      if (!mounted) return;
      print("⏳ Checking face is extracted again...");
      await _extractFaceDataIfNeeded();
      if (!mounted) return;
      await _loadUserInfo();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _faceExtractTimer?.cancel();
    _faceExtractTimer = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_trackingService.reconcileTrackingState(context: context));
      unawaited(checkPendingInstallOnResume(context));
      unawaited(_syncAppVersionOnResume());
    }
  }

  Future<void> _checkAndResumeTracking() async {
    try {
      final result = await ApiService().getLoginStatus();
      final prefs = await SharedPreferences.getInstance();
      final isTracking = result['response'] ?? false;
      final userId = prefs.getString('user_id');

      print('Tracking status from API: $isTracking');

      if (isTracking && userId!.isNotEmpty) {
        print('Resuming tracking for user: $userId');
        await _trackingService.startTracking(userId: userId, context: context);
      } else {
        print('Tracking not active, skipping resume.');
        await _trackingService.stopTracking();
      }
    } catch (e) {
      print('Error checking tracking status: $e');
    }
  }

  Future<void> _syncAppVersionOnResume() async {
    try {
      await _appVersionService.syncLoggedInAppVersion();
    } catch (e) {
      debugPrint('App version sync failed on resume: $e');
    }
  }

  Future<void> _initialize() async {
    try {
      await dbService.init();
      await _loadUserInfo();
      await _extractFaceDataIfNeeded();
      await _loadPermissions();
    } catch (e) {
      print('Initialization error: $e');
      Fluttertoast.showToast(
        msg: 'Error initializing app: $e',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.red,
        textColor: Colors.white,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadUserInfo() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _userName = prefs.getString('user_name') ?? 'User';
      _userPhone = prefs.getString('user_phone') ?? 'user@example.com';
      _userRole = prefs.getString('role') ?? 'user@example.com';
      _userSiteName = prefs.getString('siteName') ?? 'user@example.com';
    });

    if (_user == null) {
      _user = await dbService.getUser();
      if (!mounted) return;
      print('Loaded user from database: ${_user?.name ?? "null"}');
    }

    final userName = prefs.getString('user_name') ?? '';
    if (userName.isNotEmpty) {
      final exists = await dbService.userExists(userName);
      if (!exists) {
        print('User $userName not found in SQLite');
        Fluttertoast.showToast(
          msg: 'User data not found in local storage. Please log in again.',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
        await signOut();
      }
    }
  }



  Future<void> _loadPermissions() async {
    final prefs = await SharedPreferences.getInstance();
    List<String>? localPermissions = prefs.getStringList(
      'user_app_permissions',
    );
    print('Local permissions: $localPermissions');

    try {
      // Fetch permissions and allow_login from API
      final permissionData = await authService.fetchAppPermission();
      print("Permission data from API: $permissionData");

      if (permissionData != null) {
        // Extract permissions and allow_login
        final latestPermissions =
            permissionData['permissions'] as List<String>?;
        final allowLogin = permissionData['allow_login'] as bool?;

        print('allow_login: $allowLogin');

        // Check allow_login value
        if (allowLogin != null && !allowLogin) {
          print('allow_login is false, logging out user');
          await signOut();
          return; // Exit early since user is logged out
        }

        // Update permissions if API call is successful
        _permissions = latestPermissions ?? [];
        // Update SharedPreferences to reflect API permissions
        await prefs.setStringList('user_app_permissions', _permissions);
        print('Permissions updated from API: $_permissions');
      } else {
        // If API returns null, use local permissions or empty list
        _permissions = localPermissions ?? [];
        print('Using local permissions (API returned null): $_permissions');
      }
    } catch (e) {
      print('Error fetching permissions: $e');
      // On error, use local permissions or empty list
      _permissions = localPermissions ?? [];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showOfflineModeDialog();
      });
    }

    print("Permissions: $_permissions");

    // Set up pages based on permissions
    _setupPages();

    // If no permissions, show the no permission dialog
    if (_permissions.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showNoPermissionDialog();
      });
    } else {
      // Set the selected index after setting up pages
      print(
        'widget.selectedIndex: ${widget.selectedIndex}, type: ${widget.selectedIndex.runtimeType}',
      );
      if (widget.selectedIndex == null) {
        _selectedIndex = _pages.indexWhere((page) => page is MyHomePage);
        if (_selectedIndex < 0) _selectedIndex = 0;
      } else {
        if (widget.selectedIndex is int) {
          _selectedIndex = widget.selectedIndex!;
        } else {
          print('Error: widget.selectedIndex is not an int, defaulting to 0');
          _selectedIndex = 0;
        }
      }
    }

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _extractFaceDataIfNeeded() async {
    try {
      if (_user == null) {
        _user = await dbService.getUser();
        print('Fetched user for face extraction: ${_user?.name ?? "null"}');
      }
      if (_user == null) {
        print('No user found in database');
        return;
      }

      if (_user!.faceJpg != null && _user!.templates != null) {
        print('Face data already exists for user: ${_user!.name}');
        return;
      }

      if (_user!.photo != null && _user!.photo!.isNotEmpty) {
        print('Extracting face data from photo: ${_user!.photo}');

        await _initializeFaceSDK();

        final imageBytes = await _downloadImage("${_user!.photo}");

        if (imageBytes == null) {
          print('Failed to download user photo');
          return;
        }

        final extractionResult = await _extractFaceFeatures(imageBytes);
        if (extractionResult != null &&
            extractionResult['faceJpg'] != null &&
            extractionResult['templates'] != null) {
          await dbService.updateUserFaceData(
            name: _user!.name,
            faceJpg: extractionResult['faceJpg']!,
            templates: extractionResult['templates']!,
          );

          print(
            'Successfully extracted and saved face data for user: ${_user!.name}',
          );
          Fluttertoast.showToast(
            msg: 'Face data processed successfully!',
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green,
            textColor: Colors.white,
          );

          if (mounted) {
            setState(() {
              _user = EmployeeModel(
                name: _user!.name,
                photo: _user!.photo,
                faceJpg: extractionResult['faceJpg']!,
                templates: extractionResult['templates']!,
              );
            });
          }
        } else {
          print('Failed to extract face features or data is null');
          Fluttertoast.showToast(
            msg: 'Could not process face data from photo.',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.orange,
            textColor: Colors.white,
          );
        }
      } else {
        print('No photo URL found for user: ${_user!.name}');
      }
    } catch (e) {
      print('Error extracting face data: $e');
      Fluttertoast.showToast(
        msg: 'Error processing face data: $e',
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.red,
        textColor: Colors.white,
      );
    }
  }

  Future<void> _initializeFaceSDK() async {
    try {
      int facepluginState = -1;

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
              "nLvqLS/kUqek3yNzQYaskd7H2oQZeZ/9msTJ16au/DAz0ZcDtnJUqlY6Du5YffkGKZ2oWlCrE8JBJfb"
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

      if (facepluginState != 0) {
        // FaceSDK Error Codes:
        // 0 = SDK_SUCCESS
        // -1 = SDK_LICENSE_KEY_ERROR (Invalid license key)
        // -2 = SDK_LICENSE_APPID_ERROR (License doesn't match app ID/bundle ID)
        // -3 = SDK_LICENSE_EXPIRED (License expired)
        // -4 = SDK_NO_ACTIVATED (Not activated)
        // -5 = SDK_INIT_ERROR (Initialization error)
        
        String errorMessage = 'Unknown error';
        if (facepluginState == -1) {
          errorMessage = 'Invalid license key';
        } else if (facepluginState == -2) {
          errorMessage = 'License App ID mismatch';
        } else if (facepluginState == -3) {
          errorMessage = 'License expired';
        } else if (facepluginState == -4) {
          errorMessage = 'Not activated';
        } else if (facepluginState == -5) {
          errorMessage = 'Initialization error';
        }
        
        print('FaceSDK initialization failed with state: $facepluginState ($errorMessage)');
        print('Android Package: com.kbyai.facerecognition_flutter');
        print('iOS Bundle ID: com.example.employeeTrackingAndAttendanceApp');
      }
    } catch (e) {
      print('Error initializing FaceSDK: $e');
    }
  }

  Future<Uint8List?> _downloadImage(String imageUrl) async {
    try {
      print('Dowloading image from URL: $imageUrl');
      final response = await http.get(Uri.parse(imageUrl));
      if (response.statusCode == 200) {
        print('Downloaded image: ${response.bodyBytes.length} bytes');
        return response.bodyBytes;
      } else {
        print('Failed to download image: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error downloading image: $e');
      return null;
    }
  }

  Future<Map<String, Uint8List>?> _extractFaceFeatures(
    Uint8List imageBytes,
  ) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/temp_image.jpg');
      await tempFile.writeAsBytes(imageBytes);

      var rotatedImage = await FlutterExifRotation.rotateImage(
        path: tempFile.path,
      );

      final result = await _facesdkPlugin.extractFaces(rotatedImage.path);

      if (result != null && result.isNotEmpty) {
        final faceData = result[0];
        print(
          'Extracted face data: faceJpg=${faceData['faceJpg']?.length ?? 0} bytes, templates=${faceData['templates']?.length ?? 0} bytes',
        );
        return {
          'faceJpg': faceData['faceJpg'] as Uint8List,
          'templates': faceData['templates'] as Uint8List,
        };
      } else {
        print('No faces detected in the image');
        return null;
      }
    } catch (e) {
      print('Error extracting face features: $e');
      return null;
    }
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  void _setupPages() {
    _pages.clear();
    _navItems.clear();

    // Add screens only if the corresponding permission is present
    if (_permissions.contains('Enrollment')) {
      // Role-based behavior for Enrollment-related tabs:
      // - EMPLOYEE: show only Employees tab
      // - HR (or any other role): show Enrollment + Employees tabs
      if (_userRole == 'EMPLOYEE') {
        _pages.add(const EmployeeData());
        _navItems.add(
          SalomonBottomBarItem(
            icon: const Icon(Icons.group_outlined),
            title: const Text('Employees'),
            selectedColor: Color(0xFF0A683A),
          ),
        );
      } else {
        _pages.add(const EnrollmentScreen());
        _navItems.add(
          SalomonBottomBarItem(
            icon: const Icon(Icons.person_add_alt_1_outlined),
            title: const Text('Enrollment'),
            selectedColor: Color(0xFF0A683A),
          ),
        );
        _pages.add(const EmployeeData());
        _navItems.add(
          SalomonBottomBarItem(
            icon: const Icon(Icons.group_outlined),
            title: const Text('Employees'),
            selectedColor: Color(0xFF0A683A),
          ),
        );
      }
    }

    if (_permissions.contains('Attendance')) {
      _pages.add(MyHomePage());
      _navItems.add(
        SalomonBottomBarItem(
          icon: const Icon(Icons.face_retouching_natural),
          title: const Text('Attendance'),
          selectedColor: Color(0xFF0A683A),
        ),
      );
      _pages.add(const LeavePage());
      _navItems.add(
        SalomonBottomBarItem(
          icon: const Icon(Icons.calendar_today_outlined),
          title: const Text('Leaves'),
          selectedColor: Color(0xFF0A683A),
        ),
      );
    }

    print("Pages after setup: $_pages");
  }

  bool _isSamePermissionSet(List<String>? oldList, List<String> newList) {
    if (oldList == null || oldList.length != newList.length) return false;
    final oldSet = Set<String>.from(oldList);
    final newSet = Set<String>.from(newList);
    return oldSet.containsAll(newSet) && newSet.containsAll(oldSet);
  }

  void _handlePermissionChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupPages();
      setState(() {
        _selectedIndex = 0;
        _isLoading = false;
      });
    });
  }

  void _showNoPermissionDialog() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder:
            (_) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Text(
                'Access Denied 🚫',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: const Text(
                'You do not have any permissions assigned. Please contact your administrator.',
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const MyPhone()),
                      (route) => false,
                    );
                  },
                  child: Text('OK', style: TextStyle(color: primaryColor)),
                ),
              ],
            ),
      );
    });
  }

  void _showOfflineModeDialog() {
    showDialog(
      context: context,
      builder:
          (_) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: const Text(
              'Offline Mode 📶',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            content: const Text(
              'No internet connection. Using default permissions. Some features may be limited.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('OK', style: TextStyle(color: primaryColor)),
              ),
            ],
          ),
    );
  }

  Future<void> signOut() async {
    try {
      await authService.signOut();
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const MyPhone()),
          (route) => false,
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
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              Icon(Icons.logout, color: Color(0xFF0A683A)),
              const SizedBox(width: 8),
              Text(
                'Confirm Logout',
                style: GoogleFonts.poppins(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Text.rich(
            TextSpan(
              text: 'Are you sure you want to ',
              children: [
                TextSpan(
                  text: 'logout',
                  style: GoogleFonts.poppins(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: '?'),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: Color(0xFF0A683A)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text('Cancel', style: TextStyle(color: Color(0xFF0A683A))),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(dialogContext);
                await signOut();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Color(0xFF0A683A),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text('Logout'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    String appBarTitle = _getAppBarTitle();

    // Show loading until both _isLoading is false and _pages is not empty
    if (_isLoading || _pages.isEmpty) {
      return Container(
        decoration: BoxDecoration(color: Colors.greenAccent),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: Duration(milliseconds: 1000),
                child: Lottie.asset(
                  "assets/anims/Animation - 1744483275523.json",
                  repeat: true,
                  width: 200,
                  height: 200,
                ),
              ),
              SizedBox(height: 24),
              AnimatedTextKit(
                animatedTexts: [
                  TypewriterAnimatedText(
                    'Loading and processing user data...',
                    textStyle: GoogleFonts.poppins(
                      color: Colors.white,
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
        ),
      );
    }

    // Show main screen when loading is done and pages are ready
    return SafeArea(
      child: Scaffold(
        backgroundColor: backgroundColor,
        appBar: AppBar(
          title: Text(
            appBarTitle,
            style: GoogleFonts.poppins(
              fontWeight: FontWeight.bold,
              color: textColor,
            ),
          ),
          centerTitle: true,
          backgroundColor: cardColor,
          elevation: 0,
          iconTheme: IconThemeData(color: primaryColor),
        ),
        drawer: _buildDrawer(),
        body: Column(
          children: [
            Expanded(child: _pages[_selectedIndex]),
          ],
        ),
        bottomNavigationBar: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Container(
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: SalomonBottomBar(
              currentIndex: _selectedIndex,
              onTap: _onItemTapped,
              items: _navItems,
              selectedItemColor: Color(0xFF0A683A),
              unselectedItemColor: subtitleColor,
              itemShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _getAppBarTitle() {
    if (_pages.isEmpty) return 'Employee Attendance';
    switch (_pages[_selectedIndex].runtimeType) {
      case EnrollmentScreen:
        return 'Enrollment';
      case EmployeeData:
        return 'Employees List';
      case MyHomePage:
        return 'Attendance';
      case LeavePage:
        return 'Leave Management';
      default:
        return 'Employee Attendance';
    }
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: Colors.white,
      child: Container(
        child: Column(
          children: [
            SizedBox(height: 30),
            // Top Logo Section
            Container(
              padding: EdgeInsets.all(16.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(
                    'assets/images/Mdjks.jpeg', // Replace with the actual logo path from the image
                    height: 80,
                    width: 80,
                  ),
                  SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        "Powered by",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey[600],
                        ),
                      ),
                      SizedBox(width: 8),
                      Image.asset(
                        'assets/images/mindrops_logo.png', // Replace with the actual logo path from the image
                        height: 80,
                        width: 80,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Spacer to push content to the bottom
            Expanded(child: SizedBox()),

            // User Profile Section
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Card(
                color: Colors.white.withOpacity(0.95),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 2,
                child: ListTile(
                  leading: CircleAvatar(
                    radius: 30,
                    backgroundColor: Colors.white,
                    child:
                        _user != null && _user!.faceJpg != null
                            ? ClipOval(
                              child: Image.memory(
                                _user!.faceJpg!,
                                width: 72,
                                height: 72,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) {
                                  return const Icon(
                                    Icons.person,
                                    size: 36,
                                    color: Colors.grey,
                                  );
                                },
                              ),
                            )
                            : Icon(
                              Icons.person,
                              size: 36,
                              color: secondaryColor,
                            ),
                  ),
                  title: Text(
                    _userName ?? 'Loading...',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: Colors.black87,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _userPhone ?? 'Loading...',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                      Text(
                        'site: ${_userSiteName}',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                      Text(
                        'role: ${_userRole}',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Logout Button
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: ElevatedButton(
                onPressed: () {
                  _showLogoutDialog();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Color(0xFF0A683A),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  minimumSize: Size(double.infinity, 50),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.logout, color: Colors.white),
                    SizedBox(width: 8),
                    Text(
                      'Logout',
                      style: TextStyle(
                        fontSize: 16,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerHeader() {
    return DrawerHeader(
      decoration: BoxDecoration(color: Colors.white),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            radius: 36,
            backgroundColor: Colors.white,
            child:
                _user != null && _user!.faceJpg != null
                    ? ClipOval(
                      child: Image.memory(
                        _user!.faceJpg!,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) {
                          return const Icon(
                            Icons.person,
                            size: 36,
                            color: Colors.grey,
                          );
                        },
                      ),
                    )
                    : Icon(Icons.person, size: 36, color: secondaryColor),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _userName ?? 'Loading...',
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    shadows: [
                      Shadow(
                        blurRadius: 4,
                        color: Colors.black26,
                        offset: Offset(1, 1),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  _userPhone ?? 'Loading...',
                  style: GoogleFonts.poppins(
                    color: Colors.white70,
                    fontSize: 14,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                if (_user != null && _userSiteName != null)
                  Text(
                    'Site: ${_userSiteName}',
                    style: GoogleFonts.poppins(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (_user != null && _userRole != null)
                  Text(
                    'Role: ${_userRole}',
                    style: GoogleFonts.poppins(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawerListTile({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: Color(0xFF13C16A), size: 28),
      title: Text(
        title,
        style: GoogleFonts.poppins(
          color: Colors.white,
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      hoverColor: secondaryColor.withOpacity(0.1),
      splashColor: secondaryColor.withOpacity(0.2),
      tileColor: Color(0xFF0A683A),
    );
  }
}
