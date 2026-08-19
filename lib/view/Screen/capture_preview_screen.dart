import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../config/env_config.dart';
import '../../service/db_service.dart';

class CapturePreviewScreen extends StatefulWidget {
  final File imageFile;
  final Position position;

  const CapturePreviewScreen({
    super.key,
    required this.imageFile,
    required this.position,
  });

  @override
  State<CapturePreviewScreen> createState() => _CapturePreviewScreenState();
}

class _CapturePreviewScreenState extends State<CapturePreviewScreen> {
  bool _isSubmitting = false;
  late File _currentImage;
  late Position _currentPosition;
  String _lastAttemptedEndpoint = '';
  String _lastErrorDetails = '';

  @override
  void initState() {
    super.initState();
    _currentImage = widget.imageFile;
    _currentPosition = widget.position;
  }

  String _getAccuracyLabel(double accuracy) {
    if (accuracy <= 10) return 'High';
    if (accuracy <= 50) return 'Medium';
    return 'Low';
  }

  Color _getAccuracyColor(double accuracy) {
    if (accuracy <= 10) return const Color(0xFF3F85B5);
    if (accuracy <= 50) return Colors.orange;
    return Colors.red;
  }

  String _formatCoordinate(double value, bool isLatitude) {
    String direction;
    if (isLatitude) {
      direction = value >= 0 ? 'N' : 'S';
    } else {
      direction = value >= 0 ? 'E' : 'W';
    }
    return '${value.abs().toStringAsFixed(4)}° $direction';
  }

  Future<void> _retry() async {
    try {
      final picker = ImagePicker();
      final XFile? pickedFile = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (pickedFile == null) return;

      // Get fresh location
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      setState(() {
        _currentImage = File(pickedFile.path);
        _currentPosition = position;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _submitToApi() async {
    setState(() => _isSubmitting = true);

    try {
      // Keep a natural "image upload" experience without sending the photo.
      await Future<void>.delayed(const Duration(milliseconds: 650));

      final response = await _sendLocationOnlyLog(
        latitude: _currentPosition.latitude,
        longitude: _currentPosition.longitude,
        accuracy: _currentPosition.accuracy,
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location submitted successfully!'),
              backgroundColor: Color(0xFF3F85B5),
              duration: Duration(seconds: 2),
            ),
          );
          Navigator.pop(context, true);
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Location submission failed: ${response.statusCode} (${_lastAttemptedEndpoint.split('/').last})',
              ),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 2),
            ),
          );
          _showDebugFailureDialog(response);
        }
      }
    } catch (e) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final userId = prefs.getString('user_id') ?? '';
        if (userId.isNotEmpty) {
          final db = DbService();
          await db.init();
          await db.insertLocationLog(
            userId: userId,
            attendanceId: prefs.getString('attendance_id'),
            latitude: _currentPosition.latitude,
            longitude: _currentPosition.longitude,
            accuracy: _currentPosition.accuracy,
            speed: _currentPosition.speed,
            heading: _currentPosition.heading,
            altitude: _currentPosition.altitude,
            capturedAt: DateTime.now().toIso8601String(),
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Location saved locally (offline mode).'),
                backgroundColor: Color(0xFF3F85B5),
                duration: Duration(seconds: 2),
              ),
            );
            Navigator.pop(context, true);
            return;
          }
        }
      } catch (dbError) {
        print('Error saving location log offline: $dbError');
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Location submission error: $e'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<http.Response> _sendLocationOnlyLog({
    required double latitude,
    required double longitude,
    required double accuracy,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token') ?? '';
    final userId = prefs.getString('user_id') ?? '';

    final payload = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'userId': userId,
      'loggedAt': _formatLoggedAtWithOffset(DateTime.now()),
      // Dummy metadata for UI parity: image is intentionally not uploaded.
      'captureSource': 'manual_capture',
      'hasPhoto': true,
      'photoUploadMode': 'dummy',
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $authToken',
    };

    final candidateEndpoints = <String>[
      'location-log',
      'location-logs',
    ];

    http.Response? lastResponse;
    for (final endpoint in candidateEndpoints) {
      final url = EnvConfig.buildApiUrl(endpoint);
      _lastAttemptedEndpoint = url;
      debugPrint('Location submit: POST $url');
      final response = await http
          .post(
            Uri.parse(url),
            headers: headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));
      debugPrint(
        'Location submit response: endpoint=$endpoint status=${response.statusCode} body=${response.body}',
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        _lastErrorDetails = '';
        return response;
      }

      lastResponse = response;
      _lastErrorDetails = response.body;
      // If endpoint not found, try next candidate.
      if (response.statusCode == 404) {
        continue;
      }
      return response;
    }

    return lastResponse ??
        http.Response(
          'Location endpoint not reachable',
          500,
          request: http.Request(
            'POST',
            Uri.parse(EnvConfig.buildApiUrl(candidateEndpoints.first)),
          ),
        );
  }

  String _formatLoggedAtWithOffset(DateTime value) {
    final local = value.toLocal();
    final offset = local.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final totalMinutes = offset.inMinutes.abs();
    final offsetHours = (totalMinutes ~/ 60).toString().padLeft(2, '0');
    final offsetMinutes = (totalMinutes % 60).toString().padLeft(2, '0');

    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');

    return '$year-$month-$day'
        'T$hour:$minute:$second'
        '$sign$offsetHours:$offsetMinutes';
  }

  void _showDebugFailureDialog(http.Response response) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Submission Debug Info'),
            content: SingleChildScrollView(
              child: Text(
                'Status: ${response.statusCode}\n'
                'Endpoint: $_lastAttemptedEndpoint\n'
                'Response: ${_lastErrorDetails.isEmpty ? response.body : _lastErrorDetails}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accuracyLabel = _getAccuracyLabel(_currentPosition.accuracy);
    final accuracyColor = _getAccuracyColor(_currentPosition.accuracy);

    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black87),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Manual Location\nPreview & Submit',
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(
            color: Colors.black87,
            fontSize: 18,
            fontWeight: FontWeight.bold,
            height: 1.3,
          ),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Captured Image Preview
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  _currentImage,
                  height: 240,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Location Info Card
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Map Placeholder with pin icon
                  Container(
                    width: 100,
                    height: 100,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: const Color(0xFFE5F1FA),
                      border: Border.all(
                        color: const Color(0xFF3F85B5).withOpacity(0.3),
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Grid lines to mimic map
                        CustomPaint(
                          size: const Size(100, 100),
                          painter: _MapGridPainter(),
                        ),
                        Icon(
                          Icons.location_on,
                          size: 36,
                          color: const Color(0xFF1565C0),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  // GPS Details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GPS Coordinates:',
                          style: GoogleFonts.poppins(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_formatCoordinate(_currentPosition.latitude, true)}, ${_formatCoordinate(_currentPosition.longitude, false)}',
                          style: GoogleFonts.poppins(
                            fontSize: 13,
                            color: Colors.black54,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Accuracy: ${_currentPosition.accuracy.toStringAsFixed(1)}m',
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            color: Colors.black45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Accuracy Indicator
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.03),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(Icons.satellite_alt, color: accuracyColor, size: 24),
                  const SizedBox(width: 10),
                  Text(
                    'Location Accuracy: ',
                    style: GoogleFonts.poppins(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Colors.black87,
                    ),
                  ),
                  Text(
                    accuracyLabel,
                    style: GoogleFonts.poppins(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: accuracyColor,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 32),

            // Retry Button
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton(
                  onPressed: _isSubmitting ? null : _retry,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.grey.shade400, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Retry',
                    style: GoogleFonts.poppins(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: Colors.black87,
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Submit to API Button
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _submitToApi,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3F85B5),
                    disabledBackgroundColor: Colors.grey.shade300,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 2,
                  ),
                  child:
                      _isSubmitting
                          ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            ),
                          )
                          : Text(
                            'Submit',
                            style: GoogleFonts.poppins(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                ),
              ),
            ),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

// Custom painter to draw a subtle map grid pattern
class _MapGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = const Color(0xFF3F85B5).withOpacity(0.15)
          ..strokeWidth = 0.5;

    // Horizontal lines
    for (double y = 0; y <= size.height; y += 20) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    // Vertical lines
    for (double x = 0; x <= size.width; x += 20) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
