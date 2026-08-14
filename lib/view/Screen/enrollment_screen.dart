import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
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
      _showSnackBar('Only JPG/PNG allowed.');
      return;
    }
    setState(() => _employeePhoto = File(image.path));
  }

  void _showSnackBar(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  InputDecoration _buildDecoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon),
      filled: true,
      fillColor: Theme.of(context).colorScheme.surfaceVariant,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    );
  }

  Future<void> _submitForm() async {
    if (!_formKey.currentState!.validate() || _employeePhoto == null) {
      if (_employeePhoto == null) {
        _showSnackBar('Select a photo');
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
          msg:             'Form submitted successfully!',
          toastLength:     Toast.LENGTH_SHORT,
          gravity:         ToastGravity.BOTTOM,
          backgroundColor: Colors.green,
          textColor:       Colors.white,
          fontSize:        16.0,
        );

        // Extract created user ID from server response
        final createdUserId = response['user']?['id']?.toString() ??
                              response['user']?['_id']?.toString() ??
                              response['id']?.toString() ??
                              response['data']?['id']?.toString() ??
                              _phoneNumber.text.trim();

        // Enroll face in local gallery under the user's permanent server ID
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

        // Reset the form regardless of enrollment outcome.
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
        _showSnackBar(err.toString());
      }
    } catch (e) {
      _showSnackBar(userFriendlyApiError(e));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  /// Shows a dialog when face enrollment fails, with a Retry option.
  void _showEnrollmentRetryDialog({
    required String    faceId,
    required List<int> imageBytes,
    required String    message,
  }) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title:   const Text('Face Enrollment Warning'),
        content: Text(
          '$message\n\nThe employee was created on the server but face data '
          'could not be enrolled locally. They may need to re-upload their photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Dismiss'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0A683A),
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
                  backgroundColor: retry.success ? Colors.green : Colors.red,
                  textColor: Colors.white,
                  gravity: ToastGravity.BOTTOM,
                );
              }
            },
            child: const Text('Retry', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Card(
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  // Photo Picker
                  GestureDetector(
                    onTap: _openCamera,
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        CircleAvatar(
                          radius: 60,
                          backgroundColor:
                              Theme.of(context).colorScheme.surfaceVariant,
                          backgroundImage:
                              _employeePhoto != null
                                  ? FileImage(_employeePhoto!)
                                  : null,
                          child:
                              _employeePhoto == null
                                  ? Icon(
                                    Icons.person,
                                    size: 32,
                                    color:
                                        Theme.of(context).colorScheme.onSurface,
                                  )
                                  : null,
                        ),
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: Color(0xFF0A683A),
                          child: const Icon(
                            Icons.edit,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Form Fields
                  Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        TextFormField(
                          controller: _employeeName,
                          decoration: _buildDecoration(
                            'Employee Name',
                            Icons.person,
                          ),
                          validator:
                              (v) =>
                                  (v == null || v.trim().isEmpty)
                                      ? 'Enter name'
                                      : null,
                        ),
                        const SizedBox(height: 16),
                        // Site Selector
                        DropdownButtonFormField2<String>(
                          value: _selectedSiteId,
                          decoration: _buildDecoration(
                            'Select Site',
                            Icons.location_city,
                          ),
                          isExpanded: true,
                          items:
                              _sites
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s['id'].toString(),
                                      child: Text(s['name']),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (v) {
                            setState(() {
                              _selectedSiteId = v;
                            });
                          },
                          validator: (v) => v == null ? 'Select a site' : null,
                        ),
                        const SizedBox(height: 16),
                        // Role Selector
                        DropdownButtonFormField2<String>(
                          value: _selectedRole,
                          decoration: _buildDecoration(
                            'Role',
                            Icons.work_outline,
                          ),
                          isExpanded: true,
                          items:
                              ['EMPLOYEE']
                                  .map(
                                    (r) => DropdownMenuItem(
                                      value: r,
                                      child: Text(r),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (v) => setState(() => _selectedRole = v),
                          validator: (v) => v == null ? 'Select a role' : null,
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _phoneNumber,
                          decoration: _buildDecoration(
                            'Phone Number',
                            Icons.phone,
                          ),
                          keyboardType: TextInputType.phone,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(10),
                          ],
                          validator:
                              (v) =>
                                  (v == null || v.length != 10)
                                      ? 'Enter 10-digit number'
                                      : null,
                        ),
                        const SizedBox(height: 24),
                        // Submit Button
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton(
                            onPressed: _isLoading ? null : () => _submitForm(),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Color(0xFF0A683A),
                            ),
                            child:
                                _isLoading
                                    ? const CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    )
                                    : const Text(
                                      'Submit',
                                      style: TextStyle(color: Colors.white),
                                    ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
