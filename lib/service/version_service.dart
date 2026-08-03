import 'dart:convert';
import 'package:http/http.dart' as http;
import '../model/version_response.dart';


class VersionService {
  static Future<VersionResponse?> checkForUpdate(String jsonUrl) async {
    try {
      final client = http.Client();
      final request = http.Request('GET', Uri.parse(jsonUrl))
        ..followRedirects = true
        ..maxRedirects = 5
        ..headers.addAll({
          'Accept': 'application/json',
          'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36',
          'Accept-Encoding': 'gzip, deflate, br',
          'Cache-Control': 'no-cache',
          'Referer': 'https://mindrops-my.sharepoint.com/',
          'Origin': 'https://mindrops-my.sharepoint.com',
        });

      final response = await client.send(request).then((streamedResponse) => http.Response.fromStream(streamedResponse));
      client.close();

      print('Response status: ${response.statusCode}');
      print('Response headers: ${response.headers}');
      print('Response body: ${response.body.substring(0, response.body.length > 100 ? 100 : response.body.length)}...');

      if (response.statusCode == 200) {
        final jsonData = jsonDecode(response.body);
        return VersionResponse.fromJson(jsonData);
      } else {
        print('Failed to fetch JSON: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error fetching JSON: $e');
      return null;
    }
  }
}