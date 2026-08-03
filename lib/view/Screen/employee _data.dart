import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:attendance_app/config/env_config.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';
import 'package:http_parser/http_parser.dart';
import 'package:facesdk_plugin/facesdk_plugin.dart';
import 'package:flutter_exif_rotation/flutter_exif_rotation.dart';
import 'package:path_provider/path_provider.dart';
import '../../service/api_service.dart';
import '../../service/auth_service.dart';
import '../../service/db_service.dart';
import '../../model/employee_model.dart';
import '../auth/phone.dart';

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
  final _facesdkPlugin = FacesdkPlugin();
  final DbService _dbService = DbService();

  @override
  void initState() {
    super.initState();
    _fetchData();
    _initializeFaceSDK();
  }

  // Fetch employee data from API
  Future<void> _fetchData() async {
    setState(() {
      _futureData = ApiService().fetchData();
    });
  }

  // Initialize FaceSDK
  Future<void> _initializeFaceSDK() async {
    try {
      int facepluginState = -1;

      if (Platform.isAndroid) {
        facepluginState =
            await _facesdkPlugin.setActivation(
              "PjnUMBHfBhtT/oa8ySF6mwinqAj2oBls4vSsDmsdrpL/xHwPLtq9Dll/4IIe2KIkXQEh81/21yQhK"
                  "AUQOmCvuuNcaZX+DS/EBhinprH+Y+XBzdGz2KWKEZjeDnhoSo8ql1CDDmMiCdRleZ7PbcPv10/dkdI"
                  "mwGLFerErQxL/qKIz+8CQqOryw/7RjpNgkbpufY+Nd635HN3dbG4Z+AKdpsl2hB+hl/16O1IhQiGia"
                  "4V2+1q9PsFfj6HFST+CQD17kXfsXkoQzMsFwQn4BSuyiiPUdHfJ+EFYMoeF96Jhqfe1CH3af41l0wK"
                  "LNqXthBE24m96v06lDFPXkxDOCZCzug==",
            ) ??
            -1;
      } else {
        facepluginState =
            await _facesdkPlugin.setActivation(
              "LvqLS/kUqek3yNzQYaskd7H2oQZeZ/9msTJ16au/DAz0ZcDtnJUqlY6Du5YffkGKZ2oWlCrE8JBJfb"
                  "rVcPvchPnZv6ZDOSZ9R1JCg+KlmyCQ2s6Xre6nhcjoAjvKbVhY3wFpwWOeKuvsCzv6hmKf5YBUMa6I"
                  "yTwcqsoCKbcVq5mJDWbWpQXwKOiFXwhmyXHBruWzI1Jd6i6cNzYRixgqLWi1sS3Kak5EiHhc91TKPd"
                  "LmZkLQQwWxr2OFSS8s3MRhrooAxxRU7XVglU+cg7tpqjvMcUSfbcLE8OYCV8DDIZfbBpEp5y1YN/gg"
                  "OpX04tojhkSIhX9l5MRTiZfMdovaZg==",
            ) ??
            -1;
      }

      if (facepluginState == 0) {
        facepluginState = await _facesdkPlugin.init() ?? -1;
      }

      if (facepluginState != 0) {
        // FaceSDK Error Codes:
        // 0 = SDK_SUCCESS
        // -1 = SDK_LICENSE_KEY_ERROR (Invalid license key)
        // -2 = SDK_LICENSE_APPID_ERROR (License doesn't match app ID/bundle ID)
        // -3 = SDK_LICENSE_EXPIRED (License expired)
        // -4 = SDK_NO_ACTIVATED (Not activated)
        // -5 = SDK_INIT_ERROR (Initialization error)
        
        String errorMessage = 'Unknown error';
        if (facepluginState == -1) {
          errorMessage = 'Invalid license key';
        } else if (facepluginState == -2) {
          errorMessage = 'License App ID mismatch';
        } else if (facepluginState == -3) {
          errorMessage = 'License expired';
        } else if (facepluginState == -4) {
          errorMessage = 'Not activated';
        } else if (facepluginState == -5) {
          errorMessage = 'Initialization error';
        }
        
        debugPrint(
          'FaceSDK initialization failed with state: $facepluginState ($errorMessage)',
        );
        debugPrint('Android Package: com.kbyai.facerecognition_flutter');
        debugPrint('iOS Bundle ID: com.example.employeeTrackingAndAttendanceApp');
        
        if (mounted) {
          Fluttertoast.showToast(
            msg: 'FaceSDK Error: $errorMessage (Code: $facepluginState)',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red,
            textColor: Colors.white,
          );
        }
      } else {
        debugPrint('FaceSDK initialized successfully');
      }
    } catch (e) {
      debugPrint('Error initializing FaceSDK: $e');
      if (mounted) {
        Fluttertoast.showToast(
          msg: 'Error initializing FaceSDK: $e',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
      }
    }
  }

  // Download image from URL
  Future<Uint8List?> _downloadImage(String imageUrl) async {
    try {
      debugPrint('Downloading image from URL: $imageUrl');
      final response = await http.get(Uri.parse(imageUrl));
      if (response.statusCode == 200) {
        debugPrint('Downloaded image: ${response.bodyBytes.length} bytes');
        return response.bodyBytes;
      } else {
        debugPrint('Failed to download image: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      debugPrint('Error downloading image: $e');
      return null;
    }
  }

  // Extract face features from image
  Future<Map<String, Uint8List>?> _extractFaceFeatures(
    Uint8List imageBytes,
  ) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/temp_image.jpg');
      await tempFile.writeAsBytes(imageBytes);

      var rotatedImage = await FlutterExifRotation.rotateImage(
        path: tempFile.path,
      );

      final result = await _facesdkPlugin.extractFaces(rotatedImage.path);

      if (result != null && result.isNotEmpty) {
        final faceData = result[0];
        debugPrint(
          'Extracted face data: faceJpg=${faceData['faceJpg']?.length ?? 0} bytes, templates=${faceData['templates']?.length ?? 0} bytes',
        );
        return {
          'faceJpg': faceData['faceJpg'] as Uint8List,
          'templates': faceData['templates'] as Uint8List,
        };
      } else {
        debugPrint('No faces detected in the image');
        return null;
      }
    } catch (e) {
      debugPrint('Error extracting face features: $e');
      return null;
    }
  }

  // Handle sign-out process
  Future<void> _signOut() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear(); // Clear all preferences for a clean logout

      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => MyPhone()),
        );
        Fluttertoast.showToast(
          msg: 'Logged out successfully',
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.green,
        );
      }
    } catch (e) {
      debugPrint('Sign-out error: $e');
      if (mounted) {
        Fluttertoast.showToast(
          msg: 'Error logging out: $e',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
        );
      }
    }
  }

  // Show logout confirmation dialog
  void _showLogoutDialog() {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Confirm Logout'),
            content: const Text('Are you sure you want to log out?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _signOut();
                },
                child: const Text(
                  'Logout',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            ],
          ),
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
                              _searchQuery.isNotEmpty
                                  ? 'All employees have photos'
                                  : 'No employee found',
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
                      var employeesWithoutPhoto =
                          snapshot.data!
                              .where(
                                (item) =>
                                    item['photo'] == null ||
                                    item['photo'].isEmpty,
                              )
                              .toList();

                      // Sort by name for better UX
                      employeesWithoutPhoto.sort(
                        (a, b) => (a['name'] ?? '').compareTo(b['name'] ?? ''),
                      );

                      // Apply search filter
                      if (_searchQuery.isNotEmpty) {
                        employeesWithoutPhoto =
                            employeesWithoutPhoto
                                .where(
                                  (item) =>
                                      (item['name'] ?? '')
                                          .toLowerCase()
                                          .contains(_searchQuery) ||
                                      (item['phone'] ?? '')
                                          .toLowerCase()
                                          .contains(_searchQuery),
                                )
                                .toList();
                      }

                      if (employeesWithoutPhoto.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(height: 16),
                              Text(
                                _searchQuery.isEmpty
                                    ? 'All employees have photos'
                                    : 'No employee found',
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
                        itemCount: employeesWithoutPhoto.length,
                        itemBuilder: (context, index) {
                          var item = employeesWithoutPhoto[index];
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
                              leading: CircleAvatar(
                                radius: 30,
                                backgroundColor: Colors.grey[300],
                                child: const Icon(
                                  Icons.person,
                                  size: 30,
                                  color: Colors.white,
                                ),
                              ),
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
                                  const SizedBox(height: 4),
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
        ).showSnackBar(SnackBar(content: Text('Error accessing camera: $e')));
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
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    setState(() {
      _isUploading = true;
    });

    try {
      // Validate employee data
      if (employee['id'] == null) {
        throw Exception('Employee ID is missing');
      }

      // Check if image file exists
      if (!await imageFile.exists()) {
        throw Exception('Image file does not exist');
      }

      debugPrint('Starting image upload for employee ID: ${employee['id']}');
      debugPrint('Image path: ${imageFile.path}');
      debugPrint('Image size: ${(await imageFile.length()) / 1024} KB');

      final uri = Uri.parse(
        '${EnvConfig.apiBaseUrl}/user/${employee['id']}',
      );
      final request = http.MultipartRequest('PATCH', uri);

      // Retrieve auth token
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token');

      if (authToken == null) {
        throw Exception('No auth token found. Please log in again.');
      }

      // Add headers
      request.headers['Authorization'] = 'Bearer $authToken';
      request.headers['Accept'] = 'application/json';

      // Determine image MIME type
      String mimeType = 'image/jpeg';
      if (imageFile.path.toLowerCase().endsWith('.png')) {
        mimeType = 'image/png';
      }

      debugPrint('Request headers: ${request.headers}');
      debugPrint('Request URL: $uri');

      request.fields['role'] = employee['role'] ?? '';

      // Add image file
      request.files.add(
        await http.MultipartFile.fromPath(
          'photo',
          imageFile.path,
          contentType: MediaType.parse(mimeType),
        ),
      );

      debugPrint('Sending multipart request...');
      final response = await request.send();
      final responseBody = await response.stream.bytesToString();

      debugPrint('Response status: ${response.statusCode}');
      debugPrint('Response body: $responseBody');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(responseBody);
        String? photoUrl = responseData['user']['photo'];

        if (photoUrl != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Image uploaded successfully')),
          );

          // Download the uploaded image and extract face features
          await _processFaceData(employee, photoUrl);

          // Refresh data
          _fetchData();
          await AuthService().fetchAppPermission();

          // Check if all employees now have photos
          final updatedData = await _futureData;
          final employeesWithoutPhoto =
              updatedData
                  .where(
                    (item) => item['photo'] == null || item['photo'].isEmpty,
                  )
                  .toList();
          if (employeesWithoutPhoto.isEmpty && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('All employees have photos')),
            );
          }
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
        ).showSnackBar(SnackBar(content: Text('Image upload failed: $e')));
      }
    } finally {
      if (mounted) {
        Navigator.of(context).pop(); // Dismiss loading dialog
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  // Process face data after upload
  Future<void> _processFaceData(
    Map<String, dynamic> employee,
    String photoUrl,
  ) async {
    try {
      // Show processing dialog
      showDialog(
        context: context,
        barrierDismissible: false,
        builder:
            (context) => AlertDialog(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Processing face data...'),
                ],
              ),
            ),
      );

      // Download the image
      final imageBytes = await _downloadImage(photoUrl);
      if (imageBytes == null) {
        throw Exception('Failed to download uploaded image');
      }

      // Extract face features
      final extractionResult = await _extractFaceFeatures(imageBytes);
      if (extractionResult != null &&
          extractionResult['faceJpg'] != null &&
          extractionResult['templates'] != null) {
        // Update local database with face data
        final person = EmployeeModel(
          name: employee['name']?.toString() ?? 'Unknown',
          faceJpg: extractionResult['faceJpg'],
          templates: extractionResult['templates'],
          employeeId: null,
          id: employee['id']?.toString(),
          phone: employee['phone']?.toString(),
          photo: photoUrl,
          shiftTime: employee['shift_time']?.toString(),
        );

        await _dbService.updatePerson(person);
        debugPrint(
          'Successfully saved face data for employee: ${employee['name']}',
        );

        if (mounted) {
          Navigator.of(context).pop(); // Dismiss processing dialog
          Fluttertoast.showToast(
            msg:
                'Face data processed successfully! Employee is ready for clock-in/out.',
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green,
            textColor: Colors.white,
          );
        }
      } else {
        throw Exception('Failed to extract face features');
      }
    } catch (e) {
      debugPrint('Error processing face data: $e');
      if (mounted) {
        Navigator.of(context).pop(); // Dismiss processing dialog
        Fluttertoast.showToast(
          msg: 'Failed to process face data: $e',
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red,
          textColor: Colors.white,
        );
      }
    }
  }
}
