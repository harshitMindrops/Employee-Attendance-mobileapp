# Environment Configuration Setup

## Overview
This app now uses environment variables from a `.env` file for configuration, specifically for the API base URL. This allows you to easily switch between different environments (development, staging, production) without modifying code.

## Setup Instructions

### 1. Create `.env` File
Copy the example file and create your `.env` file:

```bash
# From the project root
cp assets/.env.example assets/.env
```

### 2. Configure BASE_URL
Edit `assets/.env` and set your API base URL:

```env
BASE_URL=https://attendance-api.mindrops.com
```

**Important Notes:**
- Do NOT include trailing slashes in the BASE_URL
- The API base URL will automatically append `/api/v1` to your BASE_URL
- Example: If BASE_URL is `https://attendance-api.mindrops.com`, the API calls will go to `https://attendance-api.mindrops.com/api/v1/...`

### 3. Environment-Specific Configuration

For different environments, you can create different `.env` files:

- **Development**: `assets/.env.development`
- **Staging**: `assets/.env.staging`
- **Production**: `assets/.env` or `assets/.env.production`

Then update `lib/main.dart` to load the appropriate file:

```dart
await dotenv.load(fileName: "assets/.env.staging"); // for staging
// or
await dotenv.load(fileName: "assets/.env.development"); // for development
```

## How It Works

### EnvConfig Class
The `lib/config/env_config.dart` file provides:

- `EnvConfig.baseUrl` - Returns the base URL from `.env` file
- `EnvConfig.apiBaseUrl` - Returns base URL + `/api/v1`
- `EnvConfig.buildApiUrl(endpoint)` - Builds a complete API URL

### Usage in Services
All services use `EnvConfig` for API calls:

```dart
// Example from api_service.dart
Uri.parse(EnvConfig.buildApiUrl("register"))
Uri.parse(EnvConfig.buildApiUrl("user/validate"))

// Example from auth_service.dart
Uri.parse(EnvConfig.buildApiUrl("verify-otp"))
```

## Fallback Behavior

If the `.env` file is missing or `BASE_URL` is not set:
- The app will log a warning
- It will use a fallback URL: `https://attendance-api.mindrops.com`
- The app will continue to function, but you should configure the `.env` file properly

## Security

- `.env` files are gitignored and should NOT be committed to version control
- `.env.example` is committed as a template
- Always use HTTPS URLs in production
- Never commit sensitive credentials to the repository

## Troubleshooting

### App not connecting to API
1. Check that `assets/.env` exists
2. Verify `BASE_URL` is set correctly in `.env`
3. Check console logs for warnings about missing BASE_URL
4. Ensure the URL doesn't have trailing slashes

### Environment variables not loading
1. Verify `assets/.env` is listed in `pubspec.yaml` under `assets:`
2. Run `flutter clean` and `flutter pub get`
3. Restart the app completely

## Files Modified

- `lib/main.dart` - Updated to load `assets/.env`
- `lib/config/env_config.dart` - Enhanced with better error handling and warnings
- `assets/.env.example` - Template file for environment configuration
- `.gitignore` - Added `.env` to ignore list

