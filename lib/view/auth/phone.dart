import 'dart:async';

import 'package:attendance_app/service/auth_service.dart';
import 'package:attendance_app/view/auth/verify.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:attendance_app/service/update_resume_checker.dart';

class MyPhone extends StatefulWidget {
  const MyPhone({super.key});

  @override
  State<MyPhone> createState() => _MyPhoneState();
}

class _MyPhoneState extends State<MyPhone> with WidgetsBindingObserver {
  TextEditingController phoneController = TextEditingController();
  final authService = AuthService();
  bool isLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    phoneController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(checkPendingInstallOnResume(context));
    }
  }

  Future<void> sendOtp() async {
    String phoneNumber = phoneController.text.trim();

    // Validate phone number: must be 10 digits
    if (phoneNumber.length != 10 ||
        !RegExp(r'^\d{10}$').hasMatch(phoneNumber)) {
      _showSnackBar("❌ Please enter a valid 10-digit phone number");
      return;
    }

    setState(() {
      isLoading = true;
    });
    try {
      String responseMessage = await authService.sendPhoneNumber(phoneNumber);
      _showSnackBar("✅ $responseMessage");

      // Navigate to OTP verification screen
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => MyVerify(phoneNumber: phoneNumber)),
      );
    } catch (e) {
      String errorMessage = "Failed to send OTP";
      String errorString = e.toString();

      // Check if the error contains JSON
      if (errorString.contains("{\"message\":")) {
        // Extract just the message text from JSON
        try {
          // Find the text between "message":"" and the closing quote
          int startIndex = errorString.indexOf("\"message\":\"") + 11;
          int endIndex = errorString.indexOf("\"}", startIndex);
          if (endIndex > startIndex) {
            errorMessage = errorString.substring(startIndex, endIndex);
          }
        } catch (_) {
          // If parsing fails, use the default message
        }
      }

      _showSnackBar("❌ $errorMessage");
    } finally {
      setState(() {
        isLoading = false;
      });
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: message.contains("❌") ? Colors.red : Colors.green,
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        margin: EdgeInsets.only(left: 25, right: 25),
        alignment: Alignment.center,
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset('assets/images/Mdjks.jpeg', width: 250, height: 150),
              SizedBox(height: 25),
              Text(
                "Phone Verification",
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 10),
              Text(
                "Enter your phone number to log in",
                style: TextStyle(fontSize: 16),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 30),
              Container(
                height: 55,
                decoration: BoxDecoration(
                  border: Border.all(width: 1, color: Colors.grey),
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                child: TextField(
                  controller: phoneController, // Bind the controller
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: "Enter 10-digit phone number",
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                ),
              ),
              SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 45,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Color(0xFF0A683A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isLoading ? null : sendOtp,
                  child:
                      isLoading
                          ? SpinKitWave(color: Color(0xFF0A683A))
                          : Text("Login"),
                ),
              ),
              SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }
}
