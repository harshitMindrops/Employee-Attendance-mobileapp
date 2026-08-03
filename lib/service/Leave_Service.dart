import 'package:attendance_app/config/env_config.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LeaveService {
  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: EnvConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );

  Future<String?> _getAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('auth_token');
  }

  Future<Response> applyLeave({
    required String startDate,
    required String endDate,
    required String reason,
  }) async {
    final token = await _getAuthToken();
    if (token == null || token.isEmpty) {
      throw Exception('Auth token not found');
    }

    try {
      final response = await _dio.post(
        '/leaves',
        data: {"startDate": startDate, "endDate": endDate, "reason": reason},
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        ),
      );
      return response;
    } on DioException catch (e) {
      throw Exception(e.response?.data ?? e.message);
    }
  }

  Future<Response> getMyLeaves() async {
    final token = await _getAuthToken();
    if (token == null || token.isEmpty) {
      throw Exception('Auth token not found');
    }

    try {
      final response = await _dio.get(
        '/me/leaves',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return response;
    } on DioException catch (e) {
      throw Exception(e.response?.data ?? e.message);
    }
  }
}
