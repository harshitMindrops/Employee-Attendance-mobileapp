import 'dart:async';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/service/app_version_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../service/auth_service.dart';
import '../init_screen.dart';
import 'phone.dart';
import 'package:pinput/pinput.dart';

class MyVerify extends StatefulWidget {
  final String phoneNumber;
  const MyVerify({required this.phoneNumber, super.key});

  @override
  State<MyVerify> createState() => _MyVerifyState();
}

class _MyVerifyState extends State<MyVerify> {
  final _pinController = TextEditingController();
  final _focusNode = FocusNode();
  final _formKey = GlobalKey<FormState>();
  final authService = AuthService();
  final AppVersionService _appVersionService = AppVersionService();
  bool _isLoading = false;
  bool _isVerifying = false;
  int _attemptCount = 0;
  bool _isResendEnabled = true; // New flag for resend button
  int _resendCountdown = 0; // New countdown timer variable

  @override
  void dispose() {
    _pinController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  void _resendOtp() async {
    if (!_isResendEnabled) return;

    setState(() {
      _isResendEnabled = false;
      _resendCountdown = 10;
    });

    // Start countdown timer
    Timer.periodic(Duration(seconds: 1), (timer) {
      if (_resendCountdown <= 0) {
        setState(() {
          _isResendEnabled = true;
          timer.cancel();
        });
      } else {
        setState(() {
          _resendCountdown--;
        });
      }
    });

    await authService.sendPhoneNumber(widget.phoneNumber);
    _showSnackBar('OTP resent successfully', Colors.green);
  }

  Future<void> verifyOtp() async {
    if (_isVerifying) return;
    _isVerifying = true;
    _attemptCount++;
    print('OTP Attempt: $_attemptCount');

    String otp = _pinController.text.trim();
    if (otp.length != 6) {
      _showSnackBar('Please enter a 6-digit OTP', Colors.red);
      _isVerifying = false;
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      String phoneNumber = widget.phoneNumber;

      bool success = await authService.verifyOtp(
        phoneNumber,
        otp,
        baseUrl: EnvConfig.baseUrl.endsWith('/') 
            ? EnvConfig.baseUrl 
            : '${EnvConfig.baseUrl}/',
      );

      if (success) {
        print('OTP verification successful, navigating to bottomNavBar');
        _showSnackBar('OTP verified successfully!', Colors.green);
        unawaited(_syncAppVersion());
        await Future.delayed(Duration(milliseconds: 100));
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => bottomNavBar()),
        );
      } else {
        print('OTP verification failed');
        // _showSnackBar('Invalid OTP, please try again', Colors.red);
      }
    } catch (e) {
      print('Verification error: $e');
      _showSnackBar('Verification failed: $e', Colors.red);
    } finally {
      _isVerifying = false;
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _syncAppVersion() async {
    try {
      await _appVersionService.syncLoggedInAppVersion();
    } catch (e) {
      debugPrint('App version sync failed after login: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: Container(
        margin: EdgeInsets.symmetric(horizontal: 25),
        alignment: Alignment.center,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Image.asset(
                  'assets/images/Mdjks.jpeg',
                  width: 250,
                  height: 150,
                ),
                SizedBox(height: 25),
                Text(
                  "Phone Verification",
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 10),
                Text(
                  "Verify your phone number: Enter the OTP",
                  style: TextStyle(fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 10),
                Text(
                  "OTP sent to: ${widget.phoneNumber}",
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
                SizedBox(height: 30),
                Pinput(
                  length: 6,
                  controller: _pinController,
                  focusNode: _focusNode,
                  keyboardType: TextInputType.number,
                  defaultPinTheme: PinTheme(
                    width: 100,
                    height: 55,
                    textStyle: TextStyle(fontSize: 18),
                    decoration: BoxDecoration(
                      border: Border.all(),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.length != 6) {
                      return 'Please enter a 6-digit OTP';
                    }
                    return null;
                  },
                  onCompleted: (value) {
                    verifyOtp();
                  },
                  showCursor: true,
                ),
                SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Color(0xFF0A683A),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed:
                        _isLoading
                            ? null
                            : () {
                              if (_formKey.currentState!.validate()) {
                                verifyOtp();
                              }
                            },
                    child:
                        _isLoading
                            ? SpinKitWave(color: Colors.black, size: 20)
                            : Text("Verify Phone Number"),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _isResendEnabled ? _resendOtp : null,
                      child: Text(
                        _isResendEnabled
                            ? "Resend OTP"
                            : "Resend OTP ($_resendCountdown)",
                        style: TextStyle(
                          color: _isResendEnabled ? Colors.black : Colors.grey,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => const MyPhone()),
                        );
                      },
                      child: Text(
                        "Edit Phone Number?",
                        style: TextStyle(color: Colors.black),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
