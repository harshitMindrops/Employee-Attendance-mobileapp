import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:fluttertoast/fluttertoast.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:google_fonts/google_fonts.dart'; // For custom fonts
import 'package:salomon_bottom_bar/salomon_bottom_bar.dart'; // For a modern bottom nav bar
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
  bool _isLoading = true;
  String? _userName;
  String? _userPhone;
  String? _userRole;
  String? _userSiteName;
  EmployeeModel? _user;
  bool _isServiceInitialized = false;
  final TrackingService _trackingService = TrackingService();
  final AppVersionService _appVersionService = AppVersionService();
  // _faceExtractTimer removed: face verification now handled by flutter_face_liveness via face_id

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
    _setupPages(); // Immediately populate default pages so screen transitions seamlessly
    _initialize();
    _selectedIndex = widget.selectedIndex ?? 0;
    _user = widget.user;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_isServiceInitialized) {
        _isServiceInitialized = await _trackingService.initializeService(
          context: context,
        );
      }
      await _trackingService.reconcileTrackingState(context: context);
      await _checkAndResumeTracking();
      // On every app open: check if user face is already in the local SDK gallery.
      // If not (first open, app cleared, new device), download photo from server
      // and enroll. If already enrolled, this is a fast no-op.
      if (mounted) {
        await AuthService.ensureUserFaceEnrolled(context);
        // Also consume any pending login-time enrollment (e.g. OTP just completed).
        await AuthService.enrollUserFace(context);
      }
      unawaited(ApiService().syncPendingAttendance());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ApiService().syncPendingAttendance());
      unawaited(_trackingService.reconcileTrackingState(context: context));
      unawaited(checkPendingInstallOnResume(context));
      unawaited(_syncAppVersionOnResume());
    }
  }

  Future<void> _checkAndResumeTracking() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id') ?? _user?.id ?? '';
      if (userId.isEmpty) return;

      final db = DbService();
      await db.init();
      final localToday = await db.getTodayAttendance(userId);

      bool isTracking = false;

      if (localToday != null && localToday['clockOut'] != null) {
        // Local clock out exists for today -> definitely not tracking!
        isTracking = false;
        await prefs.setBool('isClockedIn', false);
      } else if (localToday != null &&
          localToday['synced'] == 0 &&
          localToday['clockIn'] != null &&
          localToday['clockOut'] == null) {
        // Unsynced offline clock in -> definitely tracking!
        isTracking = true;
        await prefs.setBool('isClockedIn', true);
      } else {
        // Otherwise check online API
        final result = await ApiService().getLoginStatus();
        if (result['success'] == true) {
          isTracking = result['response'] ?? false;
          await prefs.setBool('isClockedIn', isTracking);
        } else {
          if (localToday != null) {
            final hasIn = localToday['clockIn'] != null;
            final hasOut = localToday['clockOut'] != null;
            isTracking = hasIn && !hasOut;
          } else {
            isTracking = prefs.getBool('isClockedIn') ?? false;
          }
        }
      }

      print('Tracking status resolved: $isTracking');

      if (isTracking && userId.isNotEmpty) {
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

  int get _safeIndex {
    if (_pages.isEmpty) return 0;
    if (_selectedIndex >= 0 && _selectedIndex < _pages.length) {
      return _selectedIndex;
    }
    final homeIndex = _pages.indexWhere((p) => p is MyHomePage);
    return (homeIndex >= 0 && homeIndex < _pages.length) ? homeIndex : 0;
  }

  int get _safeNavIndex {
    if (_navItems.isEmpty) return 0;
    if (_selectedIndex >= 0 && _selectedIndex < _navItems.length) {
      return _selectedIndex;
    }
    return 0;
  }

  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final localPermissions = prefs.getStringList('user_app_permissions');
      final localRole = prefs.getString('role');
      if (localPermissions != null && localPermissions.isNotEmpty) {
        _permissions = localPermissions;
        _userRole = localRole;
        if (mounted) {
          setState(() {
            _setupPages();
          });
        }
      }

      await dbService.init();
      await _loadUserInfo();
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
    _userRole = prefs.getString('role') ?? _userRole;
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
        final homeIdx = _pages.indexWhere((page) => page is MyHomePage);
        _selectedIndex = homeIdx >= 0 ? homeIdx : 0;
      } else {
        if (widget.selectedIndex! >= 0 && widget.selectedIndex! < _pages.length) {
          _selectedIndex = widget.selectedIndex!;
        } else {
          final homeIdx = _pages.indexWhere((page) => page is MyHomePage);
          _selectedIndex = homeIdx >= 0 ? homeIdx : 0;
        }
      }
    }

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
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
            selectedColor: Color(0xFF5097C9),
          ),
        );
      } else {
        _pages.add(const EnrollmentScreen());
        _navItems.add(
          SalomonBottomBarItem(
            icon: const Icon(Icons.person_add_alt_1_outlined),
            title: const Text('Enrollment'),
            selectedColor: Color(0xFF5097C9),
          ),
        );
        _pages.add(const EmployeeData());
        _navItems.add(
          SalomonBottomBarItem(
            icon: const Icon(Icons.group_outlined),
            title: const Text('Employees'),
            selectedColor: Color(0xFF5097C9),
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
          selectedColor: Color(0xFF5097C9),
        ),
      );
      _pages.add(const LeavePage());
      _navItems.add(
        SalomonBottomBarItem(
          icon: const Icon(Icons.calendar_today_outlined),
          title: const Text('Leaves'),
          selectedColor: Color(0xFF5097C9),
        ),
      );
    }

    if (_pages.isEmpty) {
      _pages.add(MyHomePage());
      _navItems.add(
        SalomonBottomBarItem(
          icon: const Icon(Icons.face_retouching_natural),
          title: const Text('Attendance'),
          selectedColor: const Color(0xFF5097C9),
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
              Icon(Icons.logout, color: Color(0xFF5097C9)),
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
                side: BorderSide(color: Color(0xFF5097C9)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text('Cancel', style: TextStyle(color: Color(0xFF5097C9))),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(dialogContext);
                await signOut();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Color(0xFF5097C9),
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
    final safeIndex = _safeIndex;
    final safeNavIndex = _safeNavIndex;
    final appBarTitle = _getAppBarTitle();

    if (_pages.isEmpty) {
      return const Scaffold(
        backgroundColor: Color(0xFFF4F8FB),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF5097C9)),
        ),
      );
    }

    // Show main screen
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
        body: Column(children: [Expanded(child: _pages[safeIndex])]),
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
              currentIndex: safeNavIndex,
              onTap: _onItemTapped,
              items: _navItems,
              selectedItemColor: const Color(0xFF5097C9),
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
    final safeIndex = _safeIndex;
    switch (_pages[safeIndex].runtimeType) {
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

  // Drawer avatar: prefer the locally-captured face scan (faceJpg), then
  // fall back to the server-provided profile photo URL, then a placeholder.
  //
  // Previously this only ever checked faceJpg — but the legacy pipeline that
  // used to populate faceJpg was removed when the app switched to the
  // persistent face_id system, so faceJpg stayed null for every existing
  // user and the drawer avatar never rendered. faceJpg does get populated
  // now on first face enrollment (see face_recognition_ClockIn/ClockOut),
  // but existing users won't have it until then — hence the photo fallback.
  Widget _avatarImage(double size) {
    final faceJpg = _user?.faceJpg;
    if (faceJpg != null) {
      return ClipOval(
        child: Image.memory(
          faceJpg,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder:
              (context, error, stackTrace) =>
                  Icon(Icons.person, size: size / 2, color: Colors.grey),
        ),
      );
    }
    final photoUrl = _user?.photo;
    if (photoUrl != null && photoUrl.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: photoUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          placeholder:
              (context, url) => SizedBox(
                width: size / 3,
                height: size / 3,
                child: const CircularProgressIndicator(strokeWidth: 2),
              ),
          errorWidget:
              (context, url, error) =>
                  Icon(Icons.person, size: size / 2, color: Colors.grey),
        ),
      );
    }
    return Icon(Icons.person, size: size / 2, color: secondaryColor);
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: Colors.white,
      child: Column(
        children: [
          // Modern Gradient Header
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: 48, bottom: 24, left: 20, right: 20),
            decoration: const BoxDecoration(
              color: Color(0xFF5097C9),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                      ),
                      child: CircleAvatar(
                        radius: 28,
                        backgroundColor: const Color(0xFFE5F1FA),
                        child: _avatarImage(56),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _userName ?? 'Employee',
                            style: GoogleFonts.poppins(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _userPhone ?? '',
                            style: GoogleFonts.poppins(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Chips for Role & Site
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.badge_outlined, size: 13, color: Colors.white),
                          const SizedBox(width: 5),
                          Text(
                            _userRole ?? 'Employee',
                            style: GoogleFonts.poppins(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_userSiteName != null && _userSiteName!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_outlined, size: 13, color: Colors.white),
                            const SizedBox(width: 5),
                            Text(
                              _userSiteName!,
                              style: GoogleFonts.poppins(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const Spacer(),

          // App Logo Section (Bottom, just above Logout)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF4F8FB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFDCE8F1)),
              ),
              child: Image.asset(
                'assets/images/mindrops_logo.png',
                height: 46,
                fit: BoxFit.contain,
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Logout Button
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(context); // Close drawer first
                  _showLogoutDialog();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFFF0F0),
                  foregroundColor: const Color(0xFFD32F2F),
                  elevation: 0,
                  side: const BorderSide(color: Color(0xFFFFCDD2), width: 1),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 20, color: Color(0xFFD32F2F)),
                label: Text(
                  'Logout',
                  style: GoogleFonts.poppins(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFD32F2F),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
