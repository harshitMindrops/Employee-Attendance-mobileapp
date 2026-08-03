# 🚀 Quick Start: Deploying App Updates

## For DevOps Team

### 1️⃣ Upload APK File
```bash
# Location to upload APK:
https://attendance-api.mindrops.com/api/files/version/

# Recommended filename format:
app-release-v{VERSION}.apk
# Example: app-release-v1.0.2.apk
```

### 2️⃣ Create/Update version.json
Create a file named `version.json` at:
```
https://attendance-api.mindrops.com/api/files/version/version.json
```

**Copy this template and update values:**
```json
{
  "versionName": "1.0.2",
  "versionCode": 3,
  "apkUrl": "https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk",
  "forceUpdate": false,
  "message": "A new version is available. Please update."
}
```

### 3️⃣ Update These Values:
- ✅ **versionName**: New version number (must be higher than current app version)
- ✅ **apkUrl**: Full HTTPS URL to the uploaded APK file
- ✅ **forceUpdate**: `true` for critical updates, `false` for regular updates
- ✅ **message**: User-friendly update message

### 4️⃣ Verify
```bash
# Test version.json
curl https://attendance-api.mindrops.com/api/files/version/version.json

# Test APK accessibility
curl -I https://attendance-api.mindrops.com/api/files/version/app-release-v1.0.2.apk
```

## 📋 Requirements Checklist
- [ ] APK file uploaded and accessible
- [ ] version.json created with correct structure
- [ ] versionName is higher than current app version
- [ ] apkUrl points to correct APK location
- [ ] Both files accessible via HTTPS
- [ ] JSON is valid (no syntax errors)

## 📖 Full Documentation
See `APP_UPDATE_DEPLOYMENT.md` for detailed instructions.

