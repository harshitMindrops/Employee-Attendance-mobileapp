import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../service/app_version_service.dart';
import '../auth/phone.dart';
import '../init_screen.dart'; // Assuming bottomNavBar is defined here

class SplashScreen extends StatefulWidget {
  final bool isUpdateCheckComplete;

  const SplashScreen({super.key, required this.isUpdateCheckComplete});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool? isLoggedIn;
  final AppVersionService _appVersionService = AppVersionService();

  @override
  void initState() {
    super.initState();
    checkLoginStatus();
  }

  Future<void> checkLoginStatus() async {
    // Wait for update check to complete
    while (!widget.isUpdateCheckComplete) {
      await Future.delayed(const Duration(milliseconds: 100));
    }

    SharedPreferences prefs = await SharedPreferences.getInstance();
    bool loggedIn = prefs.getString('auth_token') != null;

    if (loggedIn) {
      unawaited(_syncAppVersion());
    }

    await Future.delayed(const Duration(seconds: 3)); // Simulating loading time

    if (mounted) {
      setState(() {
        isLoggedIn = loggedIn;
      });

      // Navigate to the appropriate screen after checking
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => isLoggedIn == true ? bottomNavBar() : MyPhone(),
        ),
      );
    }
  }

  Future<void> _syncAppVersion() async {
    try {
      await _appVersionService.syncLoggedInAppVersion();
    } catch (e) {
      debugPrint('App version sync failed on launch: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        alignment: Alignment.center,
        children: [
          Center(
            child: Lottie.asset(
              "assets/anims/Animation - 1744483275523.json",
              repeat: true,
            ),
          ),
          // Optionally re-enable the loading indicator
          // Positioned(
          //   bottom: 50,
          //   child: Column(
          //     children: [
          //       Text(
          //         "Loading...",
          //         style: TextStyle(fontSize: 14, color: Colors.grey),
          //       ),
          //       SizedBox(height: 8),
          //       SpinKitWave(color: Color(0xFF0A683A)),
          //     ],
          //   ),
          // ),
        ],
      ),
    );
  }
}
