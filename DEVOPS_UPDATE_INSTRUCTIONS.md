# 📱 App Update Deployment Instructions

## 🎯 Overview
This app automatically checks for updates on startup. DevOps needs to:
1. Upload the new APK file
2. Update the `version.json` file with new version information

## 📍 File Locations & URLs

### Server Base URL
```
https://attendance-api.mindrops.com
```

### Version Check Endpoint (READ-ONLY)
```
GET https://attendance-api.mindrops.com/api/files/version/version.json
```

### APK File Location (UPLOAD HERE)
```
https://attendance-api.mindrops.com/api/files/version/app-release-v{VERSION}.apk
```

### version.json Location (UPDATE HERE)
```
https://attendance-api.mindrops.com/api/files/version/version.json
```

## 📄 version.json File Format

**Current app version:** `1.0.1` (from pubspec.yaml)

**Required JSON structure:**
```json
{
  "versionName": "1.0.2",
  "versionCode": 3,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk",
  "forceUpdate": false,
  "message": "A new version is available with bug fixes and performance improvements."
}
```

### Field Requirements:
- **versionName**: Must be higher than current version (`1.0.1`)
  - Format: `X.Y.Z` (e.g., `1.0.2`, `1.1.0`, `2.0.0`)
  - Use semantic versioning
- **versionCode**: Increment from last version (currently `2`)
- **apkUrl**: Full HTTPS URL to the uploaded APK file
- **forceUpdate**: 
  - `false` = User can skip update
  - `true` = User MUST update (blocks app usage)
- **message**: User-friendly text shown in update dialog

## 🔄 Deployment Steps

### Step 1: Build & Get APK
From development team:
- Receive `app-release.apk` file
- Note the version number (e.g., `1.0.2`)

### Step 2: Upload APK
```bash
# Upload file to:
/api/files/version/app-release-v1.0.2.apk

# OR keep same name every time:
/api/files/version/app-release.apk
```

**Important:**
- ✅ File must be publicly accessible via HTTPS
- ✅ No authentication required
- ✅ Verify file is downloadable via browser

### Step 3: Update version.json
Replace or update the file at `/api/files/version/version.json`:

**Example for version 1.0.2:**
```json
{
  "versionName": "1.0.2",
  "versionCode": 3,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk",
  "forceUpdate": false,
  "message": "A new version (1.0.2) is available with improvements. We recommend updating."
}
```

**For Critical Update:**
```json
{
  "versionName": "1.0.3",
  "versionCode": 4,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.3.apk",
  "forceUpdate": true,
  "message": "Critical security update required. Please update now to continue using the app."
}
```

### Step 4: Verify Deployment
```bash
# 1. Test version.json is accessible
curl https://attendance-api.mindrops.com/api/files/version/version.json

# 2. Verify JSON is valid (should return valid JSON, not error)
# 3. Check APK URL is accessible
curl -I https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk
# Should return 200 OK with Content-Type: application/vnd.android.package-archive

# 4. Verify in browser
# Open version.json URL in browser - should show JSON
# Open APK URL - should download the file
```

## ✅ Pre-Deployment Checklist

Before deploying, ensure:

- [ ] APK file is signed and ready
- [ ] APK uploaded to `/api/files/version/` directory
- [ ] APK is publicly accessible (no auth required)
- [ ] `version.json` updated with correct structure
- [ ] `versionName` is higher than `1.0.1`
- [ ] `apkUrl` matches actual APK file location
- [ ] `apkUrl` uses HTTPS (not HTTP)
- [ ] JSON is valid (no syntax errors, trailing commas, etc.)
- [ ] Both files accessible via HTTPS
- [ ] Tested with curl/browser before marking as deployed

## 🔒 Security & Access Requirements

1. **HTTPS Only**: All URLs must use HTTPS
2. **Public Access**: APK download must not require authentication
3. **CORS**: If API is on different domain, ensure CORS headers allow access
4. **File Permissions**: Ensure web server can read and serve files

## 📊 Version Number Guidelines

When incrementing version:
- **Patch** (1.0.1 → 1.0.2): Bug fixes, small improvements
- **Minor** (1.0.2 → 1.1.0): New features, enhancements
- **Major** (1.1.0 → 2.0.0): Breaking changes, major features

**Important**: `versionName` must always be higher than current app version for update to trigger.

## 🐛 Common Issues & Solutions

### Issue: App not showing update
**Solution:**
- Verify `versionName` in JSON is higher than app's current version (1.0.1)
- Check version.json is accessible and returns 200 OK
- Ensure JSON structure matches exactly (no extra fields missing)

### Issue: APK download fails
**Solution:**
- Verify APK URL is publicly accessible
- Check HTTPS certificate is valid
- Ensure file size matches uploaded file (not truncated)
- Verify server allows direct file downloads

### Issue: Installation fails
**Solution:**
- Verify APK is properly signed by development team
- Check Android package name matches existing app
- Ensure user grants "Install from Unknown Sources" permission

## 📞 Support

If issues occur:
1. Check server logs for access attempts
2. Verify file permissions on server
3. Test endpoints manually with curl/Postman
4. Contact development team with specific error messages

## 📝 Example Files

### Template: version.json
See `docs/version.json.template` for a copy-paste template.

### Current App Info
- **Package Name**: `com.kbyai.facerecognition_flutter` (Android)
- **Current Version**: `1.0.1` (versionName), `2` (versionCode)
- **Update Check**: Automatic on app startup
- **Update URL**: `https://attendance-api.mindrops.com/api/files/version/version.json`

---

**Quick Reference:**
- Version JSON: `{BASE_URL}/api/files/version/version.json`
- APK Upload: `{BASE_URL}/api/files/version/`
- Current App Version: `1.0.1`

