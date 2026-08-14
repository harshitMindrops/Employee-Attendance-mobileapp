import 'dart:async';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/service/app_version_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:google_fonts/google_fonts.dart';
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
  bool _isResendEnabled = true;
  int _resendCountdown = 0;

  @override
  void dispose() {
    _pinController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.poppins(fontSize: 13, color: Colors.white),
              ),
            ),
          ],
        ),
        backgroundColor: isError ? const Color(0xFFD32F2F) : const Color(0xFF0A683A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _resendOtp() async {
    if (!_isResendEnabled) return;

    setState(() {
      _isResendEnabled = false;
      _resendCountdown = 30;
    });

    Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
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

    try {
      await authService.sendPhoneNumber(widget.phoneNumber);
      _showSnackBar('OTP resent successfully', isError: false);
    } catch (e) {
      _showSnackBar('Failed to resend OTP: $e', isError: true);
    }
  }

  Future<void> verifyOtp() async {
    if (_isVerifying) return;
    _isVerifying = true;

    String otp = _pinController.text.trim();
    if (otp.length != 6) {
      _showSnackBar('Please enter a 6-digit OTP', isError: true);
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

      if (success && mounted) {
        _showSnackBar('OTP verified successfully!', isError: false);
        unawaited(_syncAppVersion());
        await Future.delayed(const Duration(milliseconds: 150));
        if (mounted) {
          Navigator.pushReplacement(
            context,
            PageRouteBuilder(
              pageBuilder: (_, __, ___) => const bottomNavBar(),
              transitionsBuilder: (_, animation, __, child) {
                return FadeTransition(opacity: animation, child: child);
              },
              transitionDuration: const Duration(milliseconds: 400),
            ),
          );
        }
      }
    } catch (e) {
      _showSnackBar('Verification failed: $e', isError: true);
    } finally {
      if (mounted) {
        _isVerifying = false;
        setState(() {
          _isLoading = false;
        });
      }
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
    // Custom styled PinTheme for Pinput
    final defaultPinTheme = PinTheme(
      width: 48,
      height: 54,
      textStyle: GoogleFonts.poppins(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: const Color(0xFF1B2E23),
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F8F5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDDECE3), width: 1.2),
      ),
    );

    final focusedPinTheme = defaultPinTheme.copyWith(
      decoration: defaultPinTheme.decoration!.copyWith(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF0A683A), width: 2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0A683A).withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
    );

    final submittedPinTheme = defaultPinTheme.copyWith(
      decoration: defaultPinTheme.decoration!.copyWith(
        color: const Color(0xFFE8F5E9),
        border: Border.all(color: const Color(0xFF0A683A), width: 1.2),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF6FAF7),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFEAF5EE),
              Color(0xFFF6FAF7),
              Colors.white,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Shield Icon badge
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A683A).withValues(alpha: 0.1),
                        border: Border.all(
                          color: const Color(0xFF0A683A).withValues(alpha: 0.2),
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        Icons.mark_email_read_outlined,
                        size: 38,
                        color: Color(0xFF0A683A),
                      ),
                    ),

                    const SizedBox(height: 20),

                    Text(
                      "Verification Code",
                      style: GoogleFonts.poppins(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1B2E23),
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      "We have sent a 6-digit OTP code to",
                      style: GoogleFonts.poppins(
                        fontSize: 13,
                        color: const Color(0xFF6B7F74),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Phone chip with edit action
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => const MyPhone()),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A683A).withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFF0A683A).withValues(alpha: 0.25),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "+91 ${widget.phoneNumber}",
                              style: GoogleFonts.poppins(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF0A683A),
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.edit_outlined,
                              size: 14,
                              color: Color(0xFF0A683A),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 32),

                    // OTP Input Card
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
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Pinput(
                            length: 6,
                            controller: _pinController,
                            focusNode: _focusNode,
                            keyboardType: TextInputType.number,
                            defaultPinTheme: defaultPinTheme,
                            focusedPinTheme: focusedPinTheme,
                            submittedPinTheme: submittedPinTheme,
                            separatorBuilder: (index) => const SizedBox(width: 6),
                            validator: (value) {
                              if (value == null || value.length != 6) {
                                return 'Please enter a 6-digit OTP';
                              }
                              return null;
                            },
                            onCompleted: (value) => verifyOtp(),
                            showCursor: true,
                          ),

                          const SizedBox(height: 24),

                          // Verify Button
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0A683A),
                                foregroundColor: Colors.white,
                                elevation: 2,
                                shadowColor: const Color(0xFF0A683A).withValues(alpha: 0.4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              onPressed: _isLoading
                                  ? null
                                  : () {
                                      if (_formKey.currentState!.validate()) {
                                        verifyOtp();
                                      }
                                    },
                              child: _isLoading
                                  ? const SpinKitThreeBounce(
                                      color: Colors.white,
                                      size: 20,
                                    )
                                  : Text(
                                      "Verify & Proceed",
                                      style: GoogleFonts.poppins(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                            ),
                          ),

                          const SizedBox(height: 16),

                          // Resend Row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                "Didn't receive code? ",
                                style: GoogleFonts.poppins(
                                  fontSize: 13,
                                  color: const Color(0xFF6B7F74),
                                ),
                              ),
                              TextButton(
                                onPressed: _isResendEnabled ? _resendOtp : null,
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  _isResendEnabled
                                      ? "Resend OTP"
                                      : "Resend in ${_resendCountdown}s",
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: _isResendEnabled
                                        ? const Color(0xFF0A683A)
                                        : Colors.grey.shade500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 36),

                    // Bottom Branding
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          "Powered by ",
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            color: const Color(0xFF8A9E93),
                          ),
                        ),
                        Text(
                          "Mindrops",
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF0A683A),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
