# Employee Attendance App — Upgrade & Migration Specification Document

**Project:** Employee Attendance Mobile App  
**Subject:** Migration from Legacy `facesdk_plugin` to `flutter_face_liveness` SDK  
**Status:** ✅ Fully Implemented — No backend changes required

---

## 1. Executive Summary

The mobile attendance application has been upgraded to replace the legacy native `facesdk_plugin` library with the modern, AI-powered `flutter_face_liveness` SDK.

### Final Architecture Decisions

| Decision | Detail |
|---|---|
| **Face ID Strategy** | `user.id` (server's permanent user ID) is used directly as the SDK gallery `faceId`. No new `face_id` field or DB column needed on the backend. |
| **Backend Changes** | ❌ **None required.** Backend does not need to accept, store, or return any `face_id` field. |
| **Enrollment Triggers** | (1) HR registration, (2) HR photo upload, (3) Employee OTP login, (4) **Every app open** (checks gallery; re-enrolls if missing) |
| **SDK Mode** | `FaceIdMode.verificationOnly` — SDK never auto-registers unknown faces |
| **Similarity Algorithm** | Cosine similarity on 192-dim MobileFaceNet embeddings. Match threshold: `0.82` (≈ 82%) |

---

## 2. Complete Current App Flow

### A. HR Enrolls a New Employee (`enrollment_screen.dart`)
1. HR fills name, phone, role, site, uploads photo
2. App calls `POST /api/v1/hr/register` — standard fields only
3. Server returns `{ user: { id: "123", photo: "...", ... } }`
4. App uses **`user.id = "123"` as the gallery `faceId`**
5. `FaceEnrollmentService.enrollFromUrl(photoUrl, faceId: "123")`:
   - Downloads photo from server
   - ML Kit detects face + landmarks
   - Computes MobileFaceNet embedding
   - Registers embedding in local encrypted gallery under key `"123"`
   - Saves JPEG bytes to SQLite `person.faceJpg` for offline display

### B. HR Uploads / Updates Employee Photo (`employee_data.dart`)
1. HR picks photo from gallery/camera for a specific employee
2. App calls `PATCH /api/v1/hr/user/:id` — sends `photo` file
3. On success, `FaceEnrollmentService.enrollFromUrl(photoUrl, faceId: employee['id'])` re-enrolls
4. Employee list only shows employees with missing **photo** (`!hasPhoto`)

### C. Employee Logs In via OTP (`auth_service.dart`)
1. Employee enters phone + OTP
2. Server returns `{ user: { id, name, phone, photo, role, ... }, token }`
3. App saves `user.id` to SharedPreferences + SQLite
4. `_lastLoginFaceId = user.id`, `_lastLoginPhotoUrl = user.photo` are queued
5. `init_screen.dart` calls `AuthService.enrollUserFace(context)` — shows "Loading face data..." dialog, then success/fail toast

### D. Every App Open — Gallery Check (`init_screen.dart`)
Runs **every time** `bottomNavBar` initializes:

```
App Open → bottomNavBar.initState → postFrameCallback
    ↓
AuthService.ensureUserFaceEnrolled(context)
    ↓
  userId = SharedPreferences['user_id']
    ↓
  Already in SDK gallery? → YES: silent no-op (fast, no network) ✅
                          → NO:  SQLite → person.photo URL
                                   ↓
                                 No URL? → skip silently
                                   ↓
                                 "Loading face data..." dialog
                                   ↓
                                 enrollFromUrl(photoUrl, faceId: userId)
                                   ↓
                                 Dismiss dialog → Toast ✅ / ❌
    ↓
AuthService.enrollUserFace(context) ← consumes login-time queue if any
```

**This covers:** first open after install, app data cleared, new device, SDK gallery wiped.

### E. Clock-In / Clock-Out Face Verification
- `face_recognition_ClockIn.dart` / `face_recognition_ClockOut.dart`
- Loads `faceId` from SQLite: `person.faceId ?? person.id ?? prefs['user_id']`
- SDK runs `verificationOnly` — compares live scan against gallery entry for `faceId`
- **"On Record" photo**: tries `person.faceJpg` (local bytes) → falls back to `CachedNetworkImage(person.photo)`
- Match result shows `XX.X% matched` (cosine similarity × 100)
- No face in gallery → blocks attendance: `"Face not registered. Please contact HR."`

### F. App Startup — Blank Screen Prevention
- `main.dart`: `VersionService.checkForUpdate()` has **3-second timeout** — network lag never freezes app
- `SplashScreen.dart`: `while (!isUpdateCheckComplete)` loop has **2-second safety timeout**
- Splash stays for max 1.5s then navigates to `bottomNavBar` or `MyPhone`

---

## 3. Backend APIs — Current Usage (No Changes Needed)

All APIs are used exactly as-is. The app maps `user.id` to `faceId` internally.

### Response Fields the App Reads

**`POST /verify-otp` — Response (fields the app uses):**
```json
{
  "token": "eyJhbGci...",
  "user": {
    "id": "123",
    "name": "John Doe",
    "phone": "9876543210",
    "photo": "https://server.com/uploads/photo.jpg",
    "role": "EMPLOYEE",
    "permissions": { "app": ["Attendance"] },
    "shift_time": "09:00",
    "siteName": "Main Site",
    "allow_login": true
  }
}
```

**`POST /api/v1/hr/register` — Response (fields the app uses):**
```json
{
  "user": {
    "id": "123",
    "photo": "https://..."
  }
}
```

**`GET /api/v1/hr/users` — Each item in list (fields the app uses):**
```json
{
  "id": "123",
  "name": "John Doe",
  "photo": "https://...",
  "phone": "...",
  "role": "EMPLOYEE"
}
```

---

## 4. Local Data Layer (SQLite — `person` table)

| Column | Type | Purpose |
|---|---|---|
| `id` | TEXT PK | Server `user.id` — **also used as SDK gallery `faceId`** |
| `name` | TEXT | Display name |
| `phone` | TEXT | Phone number |
| `photo` | TEXT | Server photo URL (used for enrollment + display fallback) |
| `faceId` | TEXT | Stored as `user.id` (consistent with SDK gallery key) |
| `faceJpg` | BLOB | Downloaded photo bytes (offline "On Record" display) |
| `employeeId` | TEXT | Optional employee number |
| `shiftTime` | TEXT | Shift time string |

---

## 5. Files Changed in This Migration

| File | Change Summary |
|---|---|
| `packages/flutter_face_liveness/.../face_identity_service.dart` | Added `registerEmbedding`, `generateFaceId`, `computeEmbeddingFromBgra` |
| `lib/service/face_enrollment_service.dart` | **NEW** — full pipeline: download → ML Kit → embedding → gallery + SQLite |
| `lib/service/auth_service.dart` | `verifyOtp` uses `user.id` as faceId; added `enrollUserFace` + `ensureUserFaceEnrolled` |
| `lib/view/Screen/enrollment_screen.dart` | Enrolls under `createdUserId` from server response |
| `lib/view/Screen/employee_data.dart` | Enrolls under `employee['id']`; list filters on `!hasPhoto` only |
| `lib/view/Screen/face_recognition_ClockIn.dart` | faceId fallback chain; on-record photo from bytes with URL fallback |
| `lib/view/Screen/face_recognition_ClockOut.dart` | Same as ClockIn |
| `lib/view/init_screen.dart` | Calls `ensureUserFaceEnrolled` + `enrollUserFace` on every app open |
| `lib/view/Screen/SplashScreen.dart` | 2-second safety timeout on version-check polling loop |
| `lib/main.dart` | 3-second timeout on `VersionService.checkForUpdate()` |

---

## 6. Sign-Off & Status

| Area | Status |
|---|---|
| Mobile App Migration | ✅ Complete |
| Backend Changes Required | ✅ None — `user.id` used as `faceId` locally |
| Gallery Enrollment on Login | ✅ Done |
| Gallery Check on Every App Open | ✅ Done |
| On-Record Photo Display | ✅ Done (bytes → URL fallback) |
| Blank Screen on App Open Fix | ✅ Done |
| Unused Legacy Files Purged | ✅ Done |


