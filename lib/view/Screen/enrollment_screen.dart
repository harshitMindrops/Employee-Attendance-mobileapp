import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../service/api_service.dart';
import '../../service/face_enrollment_service.dart';
import '../../utils/api_error_helper.dart';

class EnrollmentScreen extends StatefulWidget {
  const EnrollmentScreen({Key? key}) : super(key: key);

  @override
  State<EnrollmentScreen> createState() => _EnrollmentScreenState();
}

class _EnrollmentScreenState extends State<EnrollmentScreen> {
  final _formKey = GlobalKey<FormState>();
  final _employeeName = TextEditingController();
  final _phoneNumber = TextEditingController();
  final ApiService _apiService = ApiService();
  final ImagePicker _picker = ImagePicker();

  File? _employeePhoto;
  bool _isLoading = false;
  bool _isSitesLoading = false;
  String? _selectedRole;
  String? _selectedSiteId;
  String? _selectedSiteError;
  List<Map<String, dynamic>> _sites = [];

  @override
  void initState() {
    super.initState();
    _loadSitesForDropdown();
  }

  @override
  void dispose() {
    _employeeName.dispose();
    _phoneNumber.dispose();
    super.dispose();
  }

  Future<void> _loadSitesForDropdown() async {
    if (!mounted) return;
    setState(() {
      _isSitesLoading = true;
      _selectedSiteError = null;
    });
    final token = await SharedPreferences.getInstance().then(
      (p) => p.getString('auth_token') ?? '',
    );
    if (!mounted) return;
    if (token.isEmpty) {
      setState(() {
        _selectedSiteError = 'Authentication token missing.';
        _isSitesLoading = false;
      });
      return;
    }
    try {
      final sites = await _apiService.getSite();
      if (!mounted) return;
      setState(() {
        _sites = List<Map<String, dynamic>>.from(sites);
        _isSitesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _selectedSiteError = 'Failed to load sites.';
        _isSitesLoading = false;
      });
    }
  }

  Future<void> _openCamera() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) return;
    final XFile? image = await _picker.pickImage(source: ImageSource.camera);
    if (image == null) return;
    final ext = image.path.split('.').last.toLowerCase();
    if (!['jpg', 'jpeg', 'png'].contains(ext)) {
      _showSnackBar('Only JPG/PNG allowed.', isError: true);
      return;
    }
    setState(() => _employeePhoto = File(image.path));
  }

  void _showSnackBar(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: GoogleFonts.poppins(fontSize: 13, color: Colors.white),
        ),
        backgroundColor: isError ? const Color(0xFFD32F2F) : const Color(0xFF0A683A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  InputDecoration _buildDecoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      labelStyle: GoogleFonts.poppins(
        fontSize: 14,
        color: const Color(0xFF6B7F74),
      ),
      prefixIcon: Icon(icon, color: const Color(0xFF0A683A), size: 20),
      filled: true,
      fillColor: const Color(0xFFF3F8F5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFDDECE3), width: 1.2),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFDDECE3), width: 1.2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF0A683A), width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFD32F2F), width: 1.2),
      ),
    );
  }

  Future<void> _submitForm() async {
    if (!_formKey.currentState!.validate() || _employeePhoto == null) {
      if (_employeePhoto == null) {
        _showSnackBar('Please capture employee photo for face recognition', isError: true);
      }
      return;
    }

    setState(() => _isLoading = true);
    final prefs  = await SharedPreferences.getInstance();
    final token  = prefs.getString('auth_token') ?? '';
    final userId = prefs.getString('user_id') ?? '';

    try {
      final response = await _apiService.submitHRForm(
        name:      _employeeName.text.trim(),
        phone:     _phoneNumber.text.trim(),
        photo:     _employeePhoto!,
        role:      _selectedRole!,
        siteId:    _selectedSiteId!,
        authToken: token,
        createdBy: userId,
      );

      final success = response['message'] == 'User created successfully' ||
                      response['success'] == true;

      if (success) {
        Fluttertoast.showToast(
          msg:             'Employee registered successfully!',
          toastLength:     Toast.LENGTH_SHORT,
          gravity:         ToastGravity.BOTTOM,
          backgroundColor: const Color(0xFF0A683A),
          textColor:       Colors.white,
          fontSize:        15.0,
        );

        final createdUserId = response['user']?['id']?.toString() ??
                              response['user']?['_id']?.toString() ??
                              response['id']?.toString() ??
                              response['data']?['id']?.toString() ??
                              _phoneNumber.text.trim();

        final imageBytes = await _employeePhoto!.readAsBytes();
        final enrollResult = await FaceEnrollmentService.enrollFromBytes(
          imageBytes: imageBytes,
          faceId:     createdUserId,
        );

        if (!enrollResult.success && mounted) {
          _showEnrollmentRetryDialog(
            faceId:     createdUserId,
            imageBytes: imageBytes,
            message:    enrollResult.errorMessage ?? 'Face enrollment failed.',
          );
        }

        _formKey.currentState!.reset();
        _employeeName.clear();
        _phoneNumber.clear();
        setState(() {
          _employeePhoto  = null;
          _selectedRole   = null;
          _selectedSiteId = null;
        });
      } else {
        final err =
            response['error']?['message'] ??
            response['message'] ??
            'Submission failed';
        _showSnackBar(err.toString(), isError: true);
      }
    } catch (e) {
      _showSnackBar(userFriendlyApiError(e), isError: true);
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showEnrollmentRetryDialog({
    required String    faceId,
    required List<int> imageBytes,
    required String    message,
  }) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 24),
            const SizedBox(width: 8),
            Text(
              'Face Setup Notice',
              style: GoogleFonts.poppins(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ],
        ),
        content: Text(
          '$message\n\nThe employee was created on the server, but face data could not be saved to this device.',
          style: GoogleFonts.poppins(fontSize: 13, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Dismiss', style: GoogleFonts.poppins(color: Colors.grey.shade700)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0A683A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final retry = await FaceEnrollmentService.enrollFromBytes(
                imageBytes: Uint8List.fromList(imageBytes),
                faceId: faceId,
              );
              if (mounted) {
                Fluttertoast.showToast(
                  msg: retry.success
                      ? 'Face enrolled successfully!'
                      : retry.errorMessage ?? 'Retry failed.',
                  backgroundColor: retry.success ? const Color(0xFF0A683A) : Colors.red,
                  textColor: Colors.white,
                  gravity: ToastGravity.BOTTOM,
                );
              }
            },
            child: Text('Retry', style: GoogleFonts.poppins(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6FAF7),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header description
              Text(
                "Register New Employee",
                style: GoogleFonts.poppins(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1B2E23),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "Capture photo and enter details to enroll employee into the system",
                style: GoogleFonts.poppins(
                  fontSize: 13,
                  color: const Color(0xFF6B7F74),
                ),
              ),
              const SizedBox(height: 20),

              // Form Card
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
                    // Photo Picker Section
                    Center(
                      child: GestureDetector(
                        onTap: _openCamera,
                        child: Column(
                          children: [
                            Stack(
                              alignment: Alignment.bottomRight,
                              children: [
                                Container(
                                  width: 120,
                                  height: 120,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xFFF3F8F5),
                                    border: Border.all(
                                      color: _employeePhoto != null
                                          ? const Color(0xFF0A683A)
                                          : const Color(0xFFDDECE3),
                                      width: 2,
                                    ),
                                    image: _employeePhoto != null
                                        ? DecorationImage(
                                            image: FileImage(_employeePhoto!),
                                            fit: BoxFit.cover,
                                          )
                                        : null,
                                  ),
                                  child: _employeePhoto == null
                                      ? const Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.camera_alt_outlined,
                                              size: 36,
                                              color: Color(0xFF0A683A),
                                            ),
                                            SizedBox(height: 4),
                                            Text(
                                              "Add Photo",
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF0A683A),
                                              ),
                                            ),
                                          ],
                                        )
                                      : null,
                                ),
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xFF0A683A),
                                    border: Border.all(color: Colors.white, width: 2),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.15),
                                        blurRadius: 6,
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.photo_camera_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _employeePhoto == null
                                  ? "Tap to take front-facing photo"
                                  : "Tap to change photo",
                              style: GoogleFonts.poppins(
                                fontSize: 12,
                                color: const Color(0xFF6B7F74),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),
                    Divider(height: 1, color: Colors.grey.shade200),
                    const SizedBox(height: 24),

                    // Form Fields
                    Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Employee Name
                          TextFormField(
                            controller: _employeeName,
                            style: GoogleFonts.poppins(fontSize: 14, color: const Color(0xFF1B2E23)),
                            decoration: _buildDecoration(
                              'Full Name',
                              Icons.person_outline_rounded,
                            ),
                            validator: (v) =>
                                (v == null || v.trim().isEmpty) ? 'Please enter employee name' : null,
                          ),
                          const SizedBox(height: 16),

                          // Phone Number
                          TextFormField(
                            controller: _phoneNumber,
                            style: GoogleFonts.poppins(fontSize: 14, color: const Color(0xFF1B2E23)),
                            decoration: _buildDecoration(
                              'Phone Number',
                              Icons.phone_outlined,
                            ),
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(10),
                            ],
                            validator: (v) =>
                                (v == null || v.length != 10) ? 'Enter valid 10-digit number' : null,
                          ),
                          const SizedBox(height: 16),

                          // Site Selector
                          DropdownButtonFormField2<String>(
                            value: _selectedSiteId,
                            decoration: _buildDecoration(
                              'Assigned Site',
                              Icons.location_on_outlined,
                            ),
                            isExpanded: true,
                            items: _sites
                                .map(
                                  (s) => DropdownMenuItem(
                                    value: s['id'].toString(),
                                    child: Text(
                                      s['name'],
                                      style: GoogleFonts.poppins(fontSize: 14),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => setState(() => _selectedSiteId = v),
                            validator: (v) => v == null ? 'Please select a site' : null,
                          ),
                          const SizedBox(height: 16),

                          // Role Selector
                          DropdownButtonFormField2<String>(
                            value: _selectedRole,
                            decoration: _buildDecoration(
                              'Role',
                              Icons.badge_outlined,
                            ),
                            isExpanded: true,
                            items: ['EMPLOYEE']
                                .map(
                                  (r) => DropdownMenuItem(
                                    value: r,
                                    child: Text(
                                      r,
                                      style: GoogleFonts.poppins(fontSize: 14),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => setState(() => _selectedRole = v),
                            validator: (v) => v == null ? 'Please select a role' : null,
                          ),

                          const SizedBox(height: 28),

                          // Submit Button
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton(
                              onPressed: _isLoading ? null : _submitForm,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0A683A),
                                foregroundColor: Colors.white,
                                elevation: 2,
                                shadowColor: const Color(0xFF0A683A).withValues(alpha: 0.4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: _isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2.5,
                                      ),
                                    )
                                  : Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(Icons.person_add_alt_1_rounded, size: 20),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Enroll Employee',
                                          style: GoogleFonts.poppins(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
