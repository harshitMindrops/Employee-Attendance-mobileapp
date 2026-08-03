import 'package:flutter_dotenv/flutter_dotenv.dart';

class EnvConfig {
  // Get base URL from environment variables
  static String get baseUrl {
    // Guard against dotenv not being initialized (e.g., failed load or invalid file)
    if (dotenv.isInitialized && dotenv.env['BASE_URL'] != null) {
      final url = dotenv.env['BASE_URL']!.trim();
      if (url.isNotEmpty) {
        return url;
      }
    }
    
    // Log warning if BASE_URL is not found
    print('WARNING: BASE_URL not found in .env file. Using fallback URL.');
    print('Please ensure assets/.env exists and contains BASE_URL=https://your-api-url.com');
    
    // Fallback to default (should be replaced by .env in production)
    return 'https://attendance-api.mindrops.com';
  }

  // Get API base URL (baseUrl + /api/v1)
  static String get apiBaseUrl {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return '$base/api/v1';
  }

  // Helper method to build full API URL
  static String buildApiUrl(String endpoint) {
    // Remove leading slash if present to avoid double slashes
    final cleanEndpoint = endpoint.startsWith('/') ? endpoint.substring(1) : endpoint;
    final base = apiBaseUrl.endsWith('/') ? apiBaseUrl : apiBaseUrl;
    return '$base/$cleanEndpoint';
  }
}


