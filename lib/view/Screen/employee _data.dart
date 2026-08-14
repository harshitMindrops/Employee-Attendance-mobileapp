import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:attendance_app/config/env_config.dart';
import 'package:attendance_app/utils/api_error_helper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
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
  bool _isUploading = false;
  String _searchQuery = ''; // For search functionality
  final DbService _dbService = DbService();

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  // Fetch employee data from API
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
      return 'No employee found';
    }
    return 'All employees have photos uploaded';
  }

  Widget _buildEmployeeAvatar(Map<String, dynamic> item) {
    final photoUrl = item['photo']?.toString();
    if (_hasPhoto(item) && photoUrl != null) {
      return CircleAvatar(
        radius: 30,
        backgroundColor: Colors.grey[300],
        child: ClipOval(
          child: CachedNetworkImage(
            imageUrl: photoUrl,
            width: 60,
            height: 60,
            fit: BoxFit.cover,
            placeholder:
                (context, url) => const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            errorWidget:
                (context, url, error) =>
                    const Icon(Icons.person, size: 30, color: Colors.white),
          ),
        ),
      );
    }

    return CircleAvatar(
      radius: 30,
      backgroundColor: Colors.grey[300],
      child: const Icon(Icons.person, size: 30, color: Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Scaffold(
        body: Column(
          children: [
            // Search bar for advanced UI
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Search by name or phone...',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  filled: true,
                  fillColor: Colors.grey[200],
                ),
                onChanged: (value) {
                  setState(() {
                    _searchQuery = value.toLowerCase();
                  });
                },
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _fetchData,
                child: FutureBuilder<List<dynamic>>(
                  future: _futureData,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return _buildShimmerList();
                    } else if (snapshot.hasError) {
                      return _buildErrorWidget(snapshot.error);
                    } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.search_off,
                              size: 64,
                              color: Colors.grey,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _emptyListMessage(),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      );
                    } else {
                      final employeesNeedingSetup = _filterEmployeesNeedingSetup(
                        snapshot.data!,
                      );

                      if (employeesNeedingSetup.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(height: 16),
                              Text(
                                _emptyListMessage(),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        );
                      }

                      return ListView.builder(
                        padding: const EdgeInsets.all(10),
                        itemCount: employeesNeedingSetup.length,
                        itemBuilder: (context, index) {
                          var item = employeesNeedingSetup[index];
                          return Card(
                            elevation: 4,
                            margin: const EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(12),
                              leading: _buildEmployeeAvatar(item),
                              title: Text(
                                item['name'] ?? 'No Name',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(item['phone'] ?? 'No phone number'),
                                  if (item['role'] != null)
                                    Text(
                                      'Role: ${item['role']}',
                                      style: TextStyle(color: Colors.grey[600]),
                                    ),
                                  const Padding(
                                    padding: EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Photo missing',
                                      style: TextStyle(
                                        color: Colors.redAccent,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              trailing: const Icon(
                                Icons.camera_alt,
                                color: Colors.blue,
                                size: 28,
                              ),
                              onTap:
                                  _isUploading
                                      ? null
                                      : () => _openCameraForEmployee(item),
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

  // Build shimmer effect for loading state
  Widget _buildShimmerList() {
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Card(
          elevation: 2,
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.all(12),
            leading: Shimmer.fromColors(
              baseColor: Colors.grey[300]!,
              highlightColor: Colors.grey[100]!,
              child: CircleAvatar(radius: 30, backgroundColor: Colors.white),
            ),
            title: Shimmer.fromColors(
              baseColor: Colors.grey[300]!,
              highlightColor: Colors.grey[100]!,
              child: Container(width: 150, height: 14, color: Colors.white),
            ),
            subtitle: Shimmer.fromColors(
              baseColor: Colors.grey[300]!,
              highlightColor: Colors.grey[100]!,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(width: 100, height: 10, color: Colors.white),
                  const SizedBox(height: 4),
                  Container(width: 80, height: 10, color: Colors.white),
                ],
              ),
            ),
            trailing: Shimmer.fromColors(
              baseColor: Colors.grey[300]!,
              highlightColor: Colors.grey[100]!,
              child: const Icon(Icons.camera_alt, size: 28),
            ),
          ),
        );
      },
    );
  }

  // Build error widget for different error types
  Widget _buildErrorWidget(Object? error) {
    String errorMessage = 'Something went wrong. Please try again.';
    IconData errorIcon = Icons.error_outline;
    Color iconColor = Colors.red;

    if (error.toString().contains('SocketException') ||
        error.toString().contains('Failed host lookup')) {
      errorMessage = 'No Internet Connection';
      errorIcon = Icons.signal_wifi_off;
      iconColor = Colors.grey;
    }

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(errorIcon, size: 64, color: iconColor),
          const SizedBox(height: 16),
          Text(
            errorMessage,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          if (errorMessage == 'No Internet Connection') ...[
            const SizedBox(height: 8),
            const Text('Please check your connection and try again.'),
          ],
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: _fetchData,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Open camera to capture employee photo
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          SnackBar(content: Text(userFriendlyApiError(e))),
        );
      }
    }
  }

  // Show dialog to preview captured image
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
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text('Preview Image'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  imageFile,
                  height: 200,
                  fit: BoxFit.cover,
                  errorBuilder:
                      (context, error, stackTrace) =>
                          const Text('Error loading image'),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Upload this photo for ${employee['name'] ?? 'Employee'}?',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed:
                  _isUploading
                      ? null
                      : () async {
                        Navigator.of(context).pop();
                        await _uploadImage(employee, imageFile);
                      },
              child: const Text('Upload'),
            ),
          ],
        );
      },
    );
  }

  // Upload image to server and process face features
  Future<void> _uploadImage(
    Map<String, dynamic> employee,
    File imageFile,
  ) async {
    if (!mounted) return;

    // Show loading dialog
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Expanded(child: Text('Uploading photo and saving face data...')),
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

      debugPrint('Starting image upload for employee ID: ${employee['id']}');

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

      debugPrint('Sending multipart request with face_id: $employeeId...');
      final response = await request.send().timeout(kUploadTimeout);
      final responseBody = await response.stream.bytesToString();

      debugPrint('Response status: ${response.statusCode}');
      debugPrint('Response body: $responseBody');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(responseBody);
        String? photoUrl = responseData['user']?['photo'];
        String faceId = employeeId;
        finalFaceId = faceId;

        if (photoUrl != null) {
          uploadedImageBytes = await imageFile.readAsBytes();

          // Save to SQLite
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

          // Enroll in gallery
          enrollResult = await FaceEnrollmentService.enrollFromBytes(
            imageBytes: uploadedImageBytes,
            faceId:     faceId,
          );

          Fluttertoast.showToast(
            msg: 'Photo and face ID saved successfully!',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green,
            textColor: Colors.white,
          );

          // Refresh data in background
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
      debugPrint('Upload error: $e');
      debugPrint('Stack trace: $stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          SnackBar(content: Text(userFriendlyApiError(e))),
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop(); // Dismiss loading dialog
        setState(() {
          _isUploading = false;
        });

        // If enrollment had an issue, show warning dialog now that loading dialog is dismissed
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

  /// Shows a dialog when face enrollment fails, with a Retry option.
  void _showEnrollmentRetryDialog({
    required String     faceId,
    required Uint8List  imageBytes,
    required String     message,
  }) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title:   const Text('Face Enrollment Warning'),
        content: Text(
          '$message\n\nPhoto was saved but face could not be enrolled locally. '
          'The employee may need to re-upload their photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Dismiss'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green[700],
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
}