import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/utils/api_error_helper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';
import 'package:http_parser/http_parser.dart';
import '../../service/api_service.dart';
import '../../service/auth_service.dart';
import '../../service/db_service.dart';
import '../../service/face_enrollment_service.dart';
import '../../model/employee_model.dart';

class EmployeeData extends StatefulWidget {
  const EmployeeData({super.key});

  @override
  State<EmployeeData> createState() => _EmployeeDataState();
}

class _EmployeeDataState extends State<EmployeeData> {
  late Future<List<dynamic>> _futureData;
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _searchController = TextEditingController();
  bool _isUploading = false;
  String _searchQuery = '';
  final DbService _dbService = DbService();

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchData() async {
    setState(() {
      _futureData = ApiService().fetchData();
    });
  }

  bool _hasPhoto(Map<String, dynamic> item) {
    final photo = item['photo'];
    return photo != null && photo.toString().isNotEmpty;
  }

  bool _needsFaceSetup(Map<String, dynamic> item) {
    return !_hasPhoto(item);
  }

  List<dynamic> _filterEmployeesNeedingSetup(List<dynamic> employees) {
    var filtered =
        employees.where((item) => _needsFaceSetup(item)).toList()
          ..sort((a, b) => (a['name'] ?? '').compareTo(b['name'] ?? ''));

    if (_searchQuery.isNotEmpty) {
      filtered =
          filtered
              .where(
                (item) =>
                    (item['name'] ?? '').toLowerCase().contains(_searchQuery) ||
                    (item['phone'] ?? '').toLowerCase().contains(_searchQuery),
              )
              .toList();
    }

    return filtered;
  }

  String _emptyListMessage() {
    if (_searchQuery.isNotEmpty) {
      return 'No employee matching "$_searchQuery"';
    }
    return 'All employees have photos uploaded!';
  }

  Widget _buildEmployeeAvatar(Map<String, dynamic> item) {
    final photoUrl = item['photo']?.toString();
    final name = (item['name']?.toString() ?? 'E').trim();
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';

    if (_hasPhoto(item) && photoUrl != null) {
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF5097C9), width: 1.5),
        ),
        child: ClipOval(
          child: CachedNetworkImage(
            imageUrl: photoUrl,
            width: 52,
            height: 52,
            fit: BoxFit.cover,
            placeholder: (context, url) => Container(
              color: const Color(0xFFE5F1FA),
              child: const Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF5097C9)),
                ),
              ),
            ),
            errorWidget: (context, url, error) => _buildInitialsAvatar(initial),
          ),
        ),
      );
    }

    return _buildInitialsAvatar(initial);
  }

  Widget _buildInitialsAvatar(String initial) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFFE5F1FA),
        border: Border.all(color: const Color(0xFFDDECE3), width: 1.5),
      ),
      child: Center(
        child: Text(
          initial,
          style: GoogleFonts.poppins(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF5097C9),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F8FB),
      body: SafeArea(
        child: Column(
          children: [
            // Search & Filter Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: TextField(
                  controller: _searchController,
                  style: GoogleFonts.poppins(fontSize: 14, color: const Color(0xFF182D3B)),
                  decoration: InputDecoration(
                    hintText: 'Search by employee name or phone...',
                    hintStyle: GoogleFonts.poppins(fontSize: 13, color: const Color(0xFF9EAEA5)),
                    prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF5097C9), size: 22),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18, color: Colors.grey),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  ),
                  onChanged: (value) {
                    setState(() {
                      _searchQuery = value.toLowerCase().trim();
                    });
                  },
                ),
              ),
            ),

            // Employee List Content
            Expanded(
              child: RefreshIndicator(
                color: const Color(0xFF5097C9),
                onRefresh: _fetchData,
                child: FutureBuilder<List<dynamic>>(
                  future: _futureData,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return _buildShimmerList();
                    } else if (snapshot.hasError) {
                      return _buildErrorWidget(snapshot.error);
                    } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                      return _buildEmptyState(
                        icon: Icons.people_outline_rounded,
                        title: "No Employees Found",
                        subtitle: "No employee records exist yet on this site.",
                      );
                    } else {
                      final employeesNeedingSetup = _filterEmployeesNeedingSetup(
                        snapshot.data!,
                      );

                      if (employeesNeedingSetup.isEmpty) {
                        return _buildEmptyState(
                          icon: Icons.check_circle_outline_rounded,
                          title: _searchQuery.isNotEmpty ? "No Results" : "All Faces Enrolled! 🎉",
                          subtitle: _emptyListMessage(),
                        );
                      }

                      return ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        itemCount: employeesNeedingSetup.length,
                        itemBuilder: (context, index) {
                          var item = employeesNeedingSetup[index];
                          final name = item['name'] ?? 'Unknown Name';
                          final phone = item['phone'] ?? 'No phone number';
                          final role = item['role'] ?? 'EMPLOYEE';

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                              border: Border.all(
                                color: const Color(0xFFE8F2EC),
                                width: 1,
                              ),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: _isUploading ? null : () => _openCameraForEmployee(item),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    children: [
                                      _buildEmployeeAvatar(item),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name,
                                              style: GoogleFonts.poppins(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                                color: const Color(0xFF182D3B),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2),
                                            Row(
                                              children: [
                                                const Icon(
                                                  Icons.phone_outlined,
                                                  size: 13,
                                                  color: Color(0xFF8A9E93),
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  phone,
                                                  style: GoogleFonts.poppins(
                                                    fontSize: 12,
                                                    color: const Color(0xFF6B7F74),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            // Badges row
                                            Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFFFF3E0),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(
                                                      color: const Color(0xFFFFE0B2),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    'Photo Missing',
                                                    style: GoogleFonts.poppins(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w600,
                                                      color: const Color(0xFFE65100),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF3F8F5),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: Text(
                                                    role,
                                                    style: GoogleFonts.poppins(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w500,
                                                      color: const Color(0xFF4A6356),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      // Action button
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF5097C9).withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: const Icon(
                                          Icons.add_a_photo_rounded,
                                          color: Color(0xFF5097C9),
                                          size: 20,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF5097C9).withValues(alpha: 0.08),
              ),
              child: Icon(icon, size: 40, color: const Color(0xFF5097C9)),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: GoogleFonts.poppins(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF182D3B),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: GoogleFonts.poppins(
                fontSize: 13,
                color: const Color(0xFF6B7F74),
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // Modern Shimmer Skeleton Loading
  Widget _buildShimmerList() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8F2EC)),
          ),
          child: Shimmer.fromColors(
            baseColor: Colors.grey.shade200,
            highlightColor: Colors.grey.shade50,
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 140,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 90,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 75,
                        height: 16,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorWidget(Object? error) {
    String errorMessage = 'Something went wrong. Please try again.';
    IconData errorIcon = Icons.error_outline_rounded;

    if (error.toString().contains('SocketException') ||
        error.toString().contains('Failed host lookup')) {
      errorMessage = 'No Internet Connection';
      errorIcon = Icons.wifi_off_rounded;
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFFEBEE),
              ),
              child: Icon(errorIcon, size: 38, color: const Color(0xFFD32F2F)),
            ),
            const SizedBox(height: 16),
            Text(
              errorMessage,
              style: GoogleFonts.poppins(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF182D3B),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _fetchData,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text('Retry', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5097C9),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCameraForEmployee(Map<String, dynamic> employee) async {
    try {
      final XFile? imageFile = await _picker.pickImage(
        source: ImageSource.camera,
        maxHeight: 1024,
        maxWidth: 1024,
        imageQuality: 85,
      );

      if (imageFile != null && mounted) {
        _showImagePreviewDialog(employee, File(imageFile.path));
      }
    } catch (e) {
      debugPrint('Camera error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userFriendlyApiError(e),
              style: GoogleFonts.poppins(fontSize: 13),
            ),
            backgroundColor: const Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    }
  }

  Future<void> _showImagePreviewDialog(
    Map<String, dynamic> employee,
    File imageFile,
  ) async {
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Confirm Photo',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w700, fontSize: 17),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.file(
                  imageFile,
                  height: 220,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const Text('Error loading preview'),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Enroll this face for ${employee['name'] ?? 'Employee'}?',
                style: GoogleFonts.poppins(fontSize: 14, color: Colors.black87),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Cancel',
                style: GoogleFonts.poppins(color: Colors.grey.shade700),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5097C9),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isUploading
                  ? null
                  : () async {
                      Navigator.of(context).pop();
                      await _uploadImage(employee, imageFile);
                    },
              child: Text('Upload & Enroll', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
            ),
          ],
        );
      },
    );
  }

  Future<void> _uploadImage(
    Map<String, dynamic> employee,
    File imageFile,
  ) async {
    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: Row(
          children: [
            const CircularProgressIndicator(color: Color(0xFF5097C9)),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                'Uploading photo & syncing face data...',
                style: GoogleFonts.poppins(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );

    setState(() {
      _isUploading = true;
    });

    EnrollmentResult? enrollResult;
    Uint8List? uploadedImageBytes;
    String? finalFaceId;

    try {
      if (employee['id'] == null) {
        throw Exception('Employee ID is missing');
      }

      if (!await imageFile.exists()) {
        throw Exception('Image file does not exist');
      }

      final uri = Uri.parse(
        '${EnvConfig.apiBaseUrl}/user/${employee['id']}',
      );
      final request = http.MultipartRequest('PATCH', uri);

      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token');

      if (authToken == null) {
        throw Exception('No auth token found. Please log in again.');
      }

      request.headers['Authorization'] = 'Bearer $authToken';
      request.headers['Accept'] = 'application/json';

      String mimeType = 'image/jpeg';
      if (imageFile.path.toLowerCase().endsWith('.png')) {
        mimeType = 'image/png';
      }

      request.fields['role'] = employee['role'] ?? '';
      final employeeId = employee['id']?.toString() ?? '';
      request.fields['face_id'] = employeeId;

      request.files.add(
        await http.MultipartFile.fromPath(
          'photo',
          imageFile.path,
          contentType: MediaType.parse(mimeType),
        ),
      );

      final response = await request.send().timeout(kUploadTimeout);
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200) {
        final responseData = jsonDecode(responseBody);
        String? photoUrl = responseData['user']?['photo'];
        String faceId = employeeId;
        finalFaceId = faceId;

        if (photoUrl != null) {
          uploadedImageBytes = await imageFile.readAsBytes();

          final person = EmployeeModel(
            name: employee['name']?.toString() ?? 'Unknown',
            faceJpg: uploadedImageBytes,
            templates: Uint8List(0),
            employeeId: null,
            id: employeeId,
            phone: employee['phone']?.toString(),
            photo: photoUrl,
            shiftTime: employee['shift_time']?.toString(),
            faceId: faceId,
          );

          final existingPerson = await _dbService.getPersonById(
            employee['id']?.toString() ?? '',
          );
          if (existingPerson != null) {
            await _dbService.updatePerson(person);
          } else {
            await _dbService.insertPerson(person, isSynced: true);
          }

          enrollResult = await FaceEnrollmentService.enrollFromBytes(
            imageBytes: uploadedImageBytes,
            faceId:     faceId,
          );

          Fluttertoast.showToast(
            msg: 'Photo and face data saved successfully!',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: const Color(0xFF5097C9),
            textColor: Colors.white,
          );

          _fetchData();
          await AuthService().fetchAppPermission();
        } else {
          throw Exception('Photo URL not found in response');
        }
      } else {
        throw Exception(
          'Upload failed: Status ${response.statusCode}, Response: $responseBody',
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Upload error: $e\n$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userFriendlyApiError(e), style: GoogleFonts.poppins(fontSize: 13)),
            backgroundColor: const Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() {
          _isUploading = false;
        });

        if (enrollResult != null && !enrollResult.success && uploadedImageBytes != null && finalFaceId != null) {
          _showEnrollmentRetryDialog(
            faceId:     finalFaceId,
            imageBytes: uploadedImageBytes,
            message:    enrollResult.errorMessage ?? 'Face enrollment failed.',
          );
        }
      }
    }
  }

  void _showEnrollmentRetryDialog({
    required String     faceId,
    required Uint8List  imageBytes,
    required String     message,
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
          '$message\n\nPhoto was uploaded to the server but face data could not be saved to this device.',
          style: GoogleFonts.poppins(fontSize: 13, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Dismiss', style: GoogleFonts.poppins(color: Colors.grey.shade700)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF5097C9),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final retry = await FaceEnrollmentService.enrollFromBytes(
                imageBytes: imageBytes,
                faceId:     faceId,
              );
              if (mounted) {
                Fluttertoast.showToast(
                  msg: retry.success
                      ? 'Face enrolled successfully!'
                      : retry.errorMessage ?? 'Retry failed.',
                  backgroundColor: retry.success ? const Color(0xFF5097C9) : Colors.red,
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
}