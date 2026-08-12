# Employee Attendance App — Upgrade & Migration Specification Document

**Project:** Employee Attendance Mobile App  
**Subject:** Migration from Legacy `facesdk_plugin` to `flutter_face_liveness` SDK & Backend API Requirements

---

## 1. Executive Summary

The mobile attendance application has been upgraded to replace the legacy native `facesdk_plugin` library (which relied on static local embedding bytes and manual similarity calculations) with the modern, AI-powered `flutter_face_liveness` SDK.

Key architecture:
- **Centralized HR-Only Face Registration**: Employees cannot auto-register their own face during clock-in. Face registration is strictly handled by HR/Admin during onboarding or photo capture.
- **Server-Synced Face Identity (`face_id`)**: A unique string-based `face_id` (`FID-xxxx`) is generated during HR enrollment and persisted to both the server and local SQLite storage.
- **Strict Verification Mode**: Clock-In and Clock-Out screens operate strictly in `.verificationOnly` mode, matching the scanned face against the HR-registered `face_id`.
- **Enhanced Offline Capability**: Offline attendance records and local DB face entries remain fully operational, with offline clock-out session cleanup bugs resolved.

---

## 2. Mobile App Updates Completed (Old vs. New)

### A. Face Liveness & Identity Engine
- **Old Version**: Used `facesdk_plugin` with manual byte-level template comparison (`similarityCalculation`). Face data was unmanaged and tied to local device storage.
- **New Version**: Uses `flutter_face_liveness` SDK with ML Kit + TFLite anti-spoofing. Identifies faces via string-based `face_id` tags.

### B. HR Enrollment & Photo Upload Flow
- **`lib/view/Screen/enrollment_screen.dart`**:
  - Automatically generates a unique `faceId` (`FID-${timestamp}`) upon employee registration by HR.
  - Sends `face_id` in the multipart registration payload (`POST /register`).
- **`lib/view/Screen/employee _data.dart`**:
  - When HR captures/uploads an employee's photo, `face_id` is passed to `PATCH /user/:id`.
  - On successful upload response, the `faceId`, photo URL, and photo bytes are immediately stored in the local SQLite `person` table for offline resilience.

### C. Clock-In & Clock-Out Security Enforcement
- **`lib/view/Screen/face_recognition_ClockIn.dart`**:
  - Configured with `faceIdMode: FaceIdMode.verificationOnly`.
  - If no `face_id` is registered by HR, attendance is blocked with message: `"Face not registered. Please contact HR to register your face."`
- **`lib/view/Screen/face_recognition_ClockOut.dart`**:
  - Configured with `faceIdMode: FaceIdMode.verificationOnly`.
  - Fixed offline clock-out issue where `isClockedIn` and `attendance_id` remained in `SharedPreferences` when offline. Now cleanly removes `attendance_id` on offline clock-out.

### D. Authentication & Local Sync
- **`lib/service/auth_service.dart`**:
  - `verifyOtp()`: Captures `face_id` from server login response and stores it in SQLite.
  - `fetchAppPermission()`: Keeps `face_id` synced from server to SQLite whenever app permissions/user profiles are validated.

### E. Codebase Cleanup
- **Deleted Legacy Files & Folders**:
  - `facesdk_plugin/` directory deleted.
  - `lib/view/Screen/facedetectionview.dart` deleted.
  - `lib/view/Screen/liveness_screen.dart` deleted.
  - `lib/service/face_service.dart` deleted.
  - `FACESDK_LICENSE_ERROR_ANALYSIS.md` removed.

---

## 3. Required Backend API Changes (Specification for Backend Team)

To complete the end-to-end integration, the backend API needs to support storing and returning the string field `face_id`.

### 1. Database Schema Update
Add an optional column to the **User / Employee** table

### 2. Update Employee Registration API (`POST /register`)
**Endpoint:** `POST /api/v1/hr/register`  
**Content-Type:** `multipart/form-data`

**Request Fields:**
- `name` (string)
- `phone` (string)
- `role` (string)
- `site_id` (string)
- `photo` (file)
- **`face_id`** (string, **NEW**) — e.g. `"FID-1723456789000"`

**Action:** Store the received `face_id` in the database record for this user.

---

### 3. Update User Photo Upload / Update API (`PATCH /user/:id`)
**Endpoint:** `PATCH /api/v1/hr/user/:id`  
**Content-Type:** `multipart/form-data`

**Request Fields:**
- `photo` (file, optional)
- `role` (string, optional)
- **`face_id`** (string, **NEW**) — e.g. `"FID-1723456789000"`

**Response Schema:**
```json
{
  "success": true,
  "user": {
    "id": "123",
    "name": "John Doe",
    "photo": "https://server.com/uploads/photo.jpg",
    "face_id": "FID-1723456789000"
  }
}
```

---

### 4. Update OTP Verification API (`POST /verify-otp`)
**Endpoint:** `POST /api/v1/verify-otp`  

**Response Schema:** Ensure `user` object includes `face_id`:
```json
{
  "token": "eyJhbGci...",
  "user": {
    "id": "123",
    "name": "John Doe",
    "phone": "9876543210",
    "photo": "https://server.com/uploads/photo.jpg",
    "role": "EMPLOYEE",
    "face_id": "FID-1723456789000"
  }
}
```

---

### 5. Update User Validation / Permissions API (`GET /user/validate`)
**Endpoint:** `GET /api/v1/user/validate`  

**Response Schema:** Include `face_id` in the user object:
```json
{
  "user": {
    "id": "123",
    "name": "John Doe",
    "photo": "https://server.com/uploads/photo.jpg",
    "allow_login": true,
    "face_id": "FID-1723456789000"
  },
  "permissions": {
    "app": ["Attendance", "Enrollment"]
  }
}
```

---

### 6. Update Employee Listing API (`GET /users`)
**Endpoint:** `GET /api/v1/hr/users`  

**Response Schema:** Ensure each item in `data` list includes `face_id`:
```json
{
  "data": [
    {
      "id": "123",
      "name": "John Doe",
      "phone": "9876543210",
      "photo": "https://server.com/uploads/photo.jpg",
      "face_id": "FID-1723456789000"
    }
  ]
}
```

---

## 4. Sign-Off & Status

- **Mobile App**: Upgraded & Verified.
- **Unused Files & Folders**: Purged (`facesdk_plugin` removed).
- **Next Step**: Backend team to apply schema & API field additions.
