# 📦 App Update Deployment Guide for DevOps

This document provides instructions for DevOps team to deploy app updates (APK and version.json file).

## 📍 File Locations

### Version JSON Endpoint
The app checks for updates at:
```
{BASE_URL}/api/files/version/version.json
```

**Example:** `https://attendance-api.mindrops.com/api/files/version/version.json`

### APK Storage Location
The APK file should be hosted at a publicly accessible URL. The URL must be specified in the `version.json` file.

**Recommended location:** `https://attendance-api.mindrops.com/api/files/version/app-release.apk`

## 📄 Version JSON File Structure

The `version.json` file must follow this exact structure:

```json
{
  "versionName": "1.0.2",
  "versionCode": 3,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk",
  "forceUpdate": false,
  "message": "A new version is available with bug fixes and performance improvements."
}
```

### Field Descriptions

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `versionName` | string | ✅ Yes | Version in semantic format (e.g., "1.0.2"). Must be higher than current app version. |
| `versionCode` | number | ✅ Yes | Build number (incremental). Currently not used for comparison but recommended. |
| `apkUrl` | string | ✅ Yes | Full HTTPS URL to the APK file. Must be publicly accessible. |
| `forceUpdate` | boolean | ✅ Yes | If `true`, user cannot dismiss update dialog. Use for critical updates. |
| `message` | string | ✅ Yes | User-friendly message displayed in update dialog. |

## 🔄 Deployment Process

### Step 1: Build the APK
1. Build the release APK using Flutter:
   ```bash
   flutter build apk --release
   ```
2. The APK will be located at: `build/app/outputs/flutter-apk/app-release.apk`

### Step 2: Upload APK to Server
1. Rename APK with version number (recommended):
   - Example: `app-release-v1.0.2.apk`
2. Upload to server at: `/api/files/version/`
3. Ensure the file is publicly accessible via HTTPS
4. Verify the URL is accessible in a browser

### Step 3: Create/Update version.json
1. Create or update `version.json` file with new version information
2. Place at: `/api/files/version/version.json`
3. Ensure proper JSON formatting (no trailing commas, valid syntax)
4. Verify the file is accessible via HTTPS

### Step 4: Verify Deployment
1. Test the version.json endpoint:
   ```bash
   curl https://attendance-api.mindrops.com/api/files/version/version.json
   ```
2. Verify APK URL is accessible:
   ```bash
   curl -I https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk
   ```
3. Check JSON validity using online JSON validator
4. Test update flow in the app (ensure app version is lower than version.json)

## ✅ Checklist Before Deployment

- [ ] APK file is built and signed correctly
- [ ] APK is uploaded to accessible location
- [ ] `version.json` is created/updated with correct structure
- [ ] `versionName` in JSON is higher than current app version
- [ ] `apkUrl` in JSON points to correct APK location
- [ ] `apkUrl` is publicly accessible (no authentication required)
- [ ] Both files are accessible via HTTPS
- [ ] JSON file is valid (no syntax errors)
- [ ] `forceUpdate` is set appropriately (false for regular updates, true for critical)
- [ ] `message` field is user-friendly and descriptive

## 🔒 Security Considerations

1. **HTTPS Only**: APK and JSON must be served over HTTPS
2. **No Authentication**: APK download should not require authentication (app cannot handle auth)
3. **File Integrity**: Consider adding file hash verification in future updates
4. **CORS Headers**: Ensure server allows cross-origin requests if needed

## 📝 Example version.json Files

### Regular Update (Optional)
```json
{
  "versionName": "1.0.2",
  "versionCode": 3,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk",
  "forceUpdate": false,
  "message": "New version available with bug fixes and performance improvements. We recommend updating for the best experience."
}
```

### Critical Update (Forced)
```json
{
  "versionName": "1.0.3",
  "versionCode": 4,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.3.apk",
  "forceUpdate": true,
  "message": "Critical security update required. Please update now to continue using the app."
}
```

## 🐛 Troubleshooting

### App Not Detecting Update
- Check `versionName` is higher than current app version (format: X.Y.Z)
- Verify version.json is accessible at correct URL
- Check app logs for version check errors
- Ensure BASE_URL in app matches server URL

### APK Download Fails
- Verify APK URL is publicly accessible
- Check HTTPS certificate is valid
- Ensure file size is correct (not truncated)
- Check server allows direct file downloads

### Installation Fails
- Verify APK is properly signed
- Check Android package name matches existing app
- Ensure user has "Install from Unknown Sources" enabled
- Verify APK file integrity (not corrupted during upload)

## 📞 Support

For issues or questions:
- Check app logs for specific error messages
- Verify JSON structure using online validator
- Test endpoints with curl or Postman
- Contact development team if issues persist

---
**Last Updated:** $(date)
**Document Version:** 1.0

