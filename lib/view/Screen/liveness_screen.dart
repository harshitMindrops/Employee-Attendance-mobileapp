import 'dart:io';
import 'package:flutter/material.dart';

class LivenessCheckResult {
  final bool success;
  final File? capturedImage;
  final String message;

  const LivenessCheckResult({
    required this.success,
    this.capturedImage,
    required this.message,
  });
}

class LivenessScreen extends StatelessWidget {
  const LivenessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Text('Liveness detection is now integrated directly in Clock In/Out screens.'),
      ),
    );
  }
}
