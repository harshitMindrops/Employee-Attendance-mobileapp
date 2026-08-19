import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:attendance_app/config/env_config.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as path;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/api_error_helper.dart';
import 'db_service.dart';

class ApiService {
  // static const String _baseUrl = "https://faceapp-api.mindrops.com/api/v1/hr";
  Future<Map<String, dynamic>> submitHRForm({
    required String name,
    required String phone,
    required File photo,
    required String createdBy,
    required String authToken,
    // required String shiftTiming,
    required String role,
    required String siteId,
    String? faceId,
  }) async {
    try {
      print('Submitting HR Form with:');
      print('Name: $name');
      print('Phone: $phone');
      print('CreatedBy: $createdBy');
      // print('Shift Timing: $shiftTiming');
      print('Rank: $role');
      print('Site Name: $siteId');
      print("Image: $photo");
      print('Face ID: $faceId');

      var request =
          http.MultipartRequest(
              'POST',
              Uri.parse(EnvConfig.buildApiUrl("register")),
            )
            ..fields['name'] = name
            ..fields['phone'] = phone
            // ..fields['shift_timing'] = shiftTiming
            ..fields['role'] = role
            ..fields['site_id'] = siteId;

      if (faceId != null && faceId.isNotEmpty) {
        request.fields['face_id'] = faceId;
      }

      request.headers['Content-Type'] = 'multipart/form-data';
      request.headers['Authorization'] = 'Bearer $authToken';

      String? mimeType = lookupMimeType(photo.path);
      var fileStream = http.ByteStream(photo.openRead());
      var length = await photo.length();

      request.files.add(
        http.MultipartFile(
          'photo',
          fileStream,
          length,
          filename: path.basename(photo.path),
          contentType: mimeType != null ? MediaType.parse(mimeType) : null,
        ),
      );

      print('Sending request to API...');
      var response = await request.send().timeout(kUploadTimeout);
      var responseBody = await response.stream.bytesToString();

      print('Response Code: ${response.statusCode}');
      print('Response Body: $responseBody');

      if (response.statusCode == 200 || response.statusCode == 201) {
        return json.decode(responseBody);
      } else {
        Map<String, dynamic> errorResponse = json.decode(responseBody);
        print("Submit Error: $errorResponse");
        return {
          'success': false,
          'message':
              errorResponse['error'] ?? 'API Error: ${response.statusCode}',
        };
      }
    } on TimeoutException {
      return {
        'success': false,
        'message':
            'Upload timed out. Please check your internet connection and try again.',
      };
    } on SocketException {
      return {
        'success': false,
        'message': 'No internet connection. Please check your network.',
      };
    } catch (e) {
      print('Error during submission: $e');
      return {'success': false, 'message': userFriendlyApiError(e)};
    }
  }

  Future<List<dynamic>> fetchData() async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token') ?? '';
    try {
      final response = await http.get(
        Uri.parse(
          "${EnvConfig.apiBaseUrl}/users?limit=100&offset=0&order_by=created_at&order_direction=desc",
        ),
        headers: {
          'Authorization': 'Bearer $authToken',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);

        if (data is Map<String, dynamic> && data.containsKey('data')) {
          return data['data'] as List<dynamic>;
        } else {
          throw Exception("Unexpected response format: Missing 'data' key");
        }
      } else {
        throw Exception(
          "Failed to fetch data. Status Code: ${response.statusCode}",
        );
      }
    } catch (e) {
      throw Exception("Error: $e");
    }
  }

  Future<List<Map<String, dynamic>>> getSite() async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token') ?? '';

    if (authToken.isEmpty) {
      throw Exception('Authentication token missing');
    }

    try {
      // Make the HTTP GET request to the API
      final response = await http.get(
        Uri.parse(
          '${EnvConfig.apiBaseUrl}/sites?showOnlyActive=true',
        ),
        headers: {
          'Authorization': 'Bearer $authToken',
          'Content-Type': 'application/json',
        },
      );

      // Log the response for debugging
      print('getSite Response Status: ${response.statusCode}');
      print('getSite Response Body: ${response.body}');

      // Check if the request was successful
      if (response.statusCode == 200) {
        // Parse the JSON response
        final data = jsonDecode(response.body);

        // Handle response structure with "sites" key
        List<dynamic> siteList;
        if (data is Map<String, dynamic> && data['sites'] is List) {
          siteList = data['sites'];
        } else {
          throw Exception('Response does not contain a "sites" list');
        }

        // Map the list to extract id and name for each site
        return siteList
            .map((site) => {'id': site['id'], 'name': site['name']})
            .toList()
            .cast<Map<String, dynamic>>();
      } else if (response.statusCode == 401) {
        throw Exception('Unauthorized: Invalid or expired token');
      } else {
        throw Exception('Failed to fetch sites: ${response.statusCode}');
      }
    } catch (e) {
      print('getSite Error: $e');
      throw Exception('Error fetching site data: $e');
    }
  }

  Future<Map<String, dynamic>> getUserDetails(String authToken) async {
    try {
      final response = await http
          .get(
            Uri.parse(EnvConfig.buildApiUrl("user/validate")),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(seconds: 10));

      print('getUserDetails HTTP Status: ${response.statusCode}');
      print('getUserDetails Response Body: ${response.body}');

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        return {
          'success': false,
          'message': 'Unauthorized. Please log in again.',
        };
      } else {
        return {
          'success': false,
          'message': 'Failed to fetch user details: ${response.statusCode}',
        };
      }
    } on TimeoutException {
      return {
        'success': false,
        'message': 'Network timeout. Please check your connection.',
      };
    } on SocketException {
      return {'success': false, 'message': 'No internet connection.'};
    } catch (e) {
      print('getUserDetails Error: $e');
      return {'success': false, 'message': 'Error fetching user details: $e'};
    }
  }

  Future<http.Response> postTravelLog({
    required List<File> photos,
    required String latitude,
    required String longitude,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final authToken = prefs.getString('auth_token');

    var request = http.MultipartRequest(
      'POST',
      Uri.parse(EnvConfig.buildApiUrl("travel-logs")),
    );

    request.fields['latitude'] = latitude;
    request.fields['longitude'] = longitude;
    request.headers['Authorization'] = 'Bearer $authToken';

    for (File photo in photos) {
      String ext = path.extension(photo.path).toLowerCase();
      MediaType? mimeType;

      if (ext == '.png') {
        mimeType = MediaType('image', 'png');
      } else if (ext == '.jpg' || ext == '.jpeg') {
        mimeType = MediaType('image', 'jpeg');
      } else if (ext == '.pdf') {
        mimeType = MediaType('application', 'pdf');
      } else if (ext == '.doc' || ext == '.docx') {
        mimeType = MediaType('application', 'msword');
      } else {
        throw Exception('Unsupported file type: $ext');
      }

      var photoFile = await http.MultipartFile.fromPath(
        'photos', // 👈 field name, backend should treat as array
        photo.path,
        filename: path.basename(photo.path),
        contentType: mimeType,
      );

      request.files.add(photoFile);
    }

    // 🔹 Debug BEFORE sending
    print("===== TRAVEL LOG REQUEST =====");
    print("URL: ${request.url}");
    print("Headers: ${request.headers}");
    print("Fields: ${request.fields}");
    print("Files being uploaded:");
    for (var f in request.files) {
      print(
        "  → ${f.filename} (${f.contentType.mimeType}), length: ${f.length}",
      );
    }
    print("================================");

    // Send request
    var streamedResponse = await request.send();

    // 🔹 Debug RESPONSE
    print("===== TRAVEL LOG RESPONSE =====");
    print("Status Code: ${streamedResponse.statusCode}");
    var response = await http.Response.fromStream(streamedResponse);
    print("Body: ${response.body}");
    print("================================");

    return response;
  }

  Future<Map<String, dynamic>> getLoginStatus() async {
    try {
      // Retrieve userId and authToken from shared preferences
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? userId = prefs.getString('user_id');
      final String? authToken = prefs.getString('auth_token');

      if (userId == null) {
        return {
          'success': false,
          'response': false,
          'id': null,
          'message': 'User ID not found in shared preferences',
        };
      }

      if (authToken == null) {
        return {
          'success': false,
          'response': false,
          'id': null,
          'message': 'Auth token not found in shared preferences',
        };
      }

      print("THE uSER Id : $userId");

      final response = await http.get(
        Uri.parse(
          '${EnvConfig.apiBaseUrl}/attendence/$userId/is-logged-in-today',
        ),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $authToken',
        },
      );

      if (response.statusCode == 200) {
        final result = jsonDecode(response.body);
        print("Login Status Response: $result");
        return {
          'success': result['success'],
          'response': result['data']['response'],
          'id': result['data']['attendance']['id'],
          'message': result['message'],
          'attendance': result['data']['attendance'],
        };
      } else {
        return {
          'success': false,
          'response': false,
          'id': null,
          'message': 'HTTP error! status: ${response.statusCode}',
        };
      }
    } catch (error) {
      return {
        'success': false,
        'response': false,
        'id': null,
        'message': 'Failed to fetch login status: $error',
      };
    }
  }

  Future<bool> syncPendingAttendance() async {
    try {
      final db = DbService();
      await db.init();
      final prefs = await SharedPreferences.getInstance();
      final authToken = prefs.getString('auth_token') ?? '';
      if (authToken.isEmpty) {
        print('[SYNC] Auth token is missing, skipping sync');
        return false;
      }

      final unsyncedRecords = await db.getUnsyncedAttendance();
      if (unsyncedRecords.isEmpty) {
        print('[SYNC] No unsynced attendance records.');
        return true;
      }

      print('[SYNC] Syncing ${unsyncedRecords.length} unsynced attendance records');

      for (var record in unsyncedRecords) {
        try {
          final recordId = record['id'] as int;
          String userId = record['employeeId']?.toString() ?? '';
          if (userId.isEmpty || userId == 'unknown' || userId == 'null') {
            userId = prefs.getString('user_id') ?? '';
          }
          final name =
              record['name']?.toString() ??
              prefs.getString('user_name') ??
              '';
          final date = record['date']?.toString() ?? '';
          final createdById = prefs.getString('user_id') ?? userId;
          final clockInStr = record['clockIn'] as String?;
          final clockOutStr = record['clockOut'] as String?;

          print(
            '[SYNC] Record: id=$recordId, userId=$userId, date=$date, clockIn=$clockInStr, clockOut=$clockOutStr',
          );

          bool clockInDone = (clockInStr == null);
          bool clockOutDone = (clockOutStr == null);

          // 1. Sync clockIn if present
          if (clockInStr != null) {
            final clockInPayload = {
              'attendance': true,
              'userId': userId,
              'name': name,
              'clockIn': DateTime.parse(clockInStr).toUtc().toIso8601String(),
              'Date': date,
              'clockInCreatedById': createdById,
            };

            try {
              final response = await http
                  .post(
                    Uri.parse(EnvConfig.buildApiUrl('attendence')),
                    headers: {
                      'Content-Type': 'application/json',
                      'Authorization': 'Bearer $authToken',
                    },
                    body: jsonEncode(clockInPayload),
                  )
                  .timeout(const Duration(seconds: 30));

              print(
                '[SYNC] ClockIn response: ${response.statusCode} - ${response.body}',
              );

              if (response.statusCode == 200 || response.statusCode == 201) {
                clockInDone = true;
                final responseData = jsonDecode(response.body);
                final attId = responseData['data']?['id']?.toString();
                if (attId != null) {
                  await prefs.setString('attendance_id', attId);
                }
              } else {
                final bodyLower = response.body.toLowerCase();
                if (response.statusCode == 400 &&
                    (bodyLower.contains('already') ||
                        bodyLower.contains('exists') ||
                        bodyLower.contains('duplicate') ||
                        bodyLower.contains('clocked in'))) {
                  clockInDone = true;
                  print('[SYNC] ClockIn already on server.');
                } else {
                  clockInDone = false;
                  await db.updateSyncError(
                    recordId,
                    'Failed clock-in: ${response.statusCode} ${response.body}',
                  );
                }
              }
            } catch (netErr) {
              print('[SYNC] Network error syncing clockIn: $netErr');
              clockInDone = false;
            }
          }

          // 2. Sync clockOut if present (never blocked by clock-in)
          if (clockOutStr != null) {
            final clockOutPayload = {
              'attendance': false,
              'userId': userId,
              'name': name,
              'clockOut':
                  DateTime.parse(clockOutStr).toUtc().toIso8601String(),
              'Date': date,
              'clockOutCreatedById': createdById,
            };

            try {
              final response = await http
                  .post(
                    Uri.parse(EnvConfig.buildApiUrl('attendence')),
                    headers: {
                      'Content-Type': 'application/json',
                      'Authorization': 'Bearer $authToken',
                    },
                    body: jsonEncode(clockOutPayload),
                  )
                  .timeout(const Duration(seconds: 30));

              print(
                '[SYNC] ClockOut response: ${response.statusCode} - ${response.body}',
              );

              if (response.statusCode == 200 || response.statusCode == 201) {
                clockOutDone = true;
                await prefs.setBool('isClockedIn', false);
                await prefs.remove('attendance_id');
                await prefs.remove('clock_in_date');
              } else {
                final bodyLower = response.body.toLowerCase();
                if (response.statusCode == 400 &&
                    (bodyLower.contains('already') ||
                        bodyLower.contains('clocked out') ||
                        bodyLower.contains('completed'))) {
                  clockOutDone = true;
                  await prefs.setBool('isClockedIn', false);
                  await prefs.remove('attendance_id');
                  await prefs.remove('clock_in_date');
                  print('[SYNC] ClockOut already on server.');
                } else {
                  clockOutDone = false;
                  await db.updateSyncError(
                    recordId,
                    'Failed clock-out: ${response.statusCode} ${response.body}',
                  );
                }
              }
            } catch (netErr) {
              print('[SYNC] Network error syncing clockOut: $netErr');
              clockOutDone = false;
            }
          }

          // 3. Mark record as synced if both parts succeeded
          if (clockInDone && clockOutDone) {
            await db.markAttendanceAsSynced(recordId);
            print('[SYNC] Record id=$recordId marked as synced.');
          }
        } catch (e) {
          print('[SYNC] Error syncing record: $e');
          await db.updateSyncError(record['id'] as int, e.toString());
        }
      }
      return true;
    } catch (e) {
      print('[SYNC] Top-level sync error: $e');
      return false;
    }
  }
}
