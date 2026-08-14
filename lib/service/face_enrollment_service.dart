import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_face_liveness/flutter_face_liveness.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import '../model/employee_model.dart';
import 'db_service.dart';

/// Result of an enrollment attempt.
class EnrollmentResult {
  const EnrollmentResult._({
    required this.success,
    this.faceId,
    this.errorMessage,
  });

  /// Enrollment succeeded — [faceId] is now in the local gallery.
  factory EnrollmentResult.ok(String faceId) =>
      EnrollmentResult._(success: true, faceId: faceId);

  /// Enrollment failed — [errorMessage] describes why.
  factory EnrollmentResult.fail(String message) =>
      EnrollmentResult._(success: false, errorMessage: message);

  final bool success;

  /// The faceId that was enrolled. Non-null when [success] is true.
  final String? faceId;

  /// Human-readable failure reason. Non-null when [success] is false.
  final String? errorMessage;
}

/// Handles enrolling employee faces into the local Liveness SDK gallery.
///
/// Maintains a singleton [FaceIdentityService] that is shared between this
/// service and the liveness widget (both read from the same SharedPreferences
/// key `ffl_known_faces_v4`).
///
/// Typical usage:
/// ```dart
/// final result = await FaceEnrollmentService.enrollFromBytes(
///   imageBytes: await imageFile.readAsBytes(),
///   faceId: 'FID-...',
/// );
/// if (!result.success) showError(result.errorMessage!);
/// ```
class FaceEnrollmentService {
  FaceEnrollmentService._();

  // ── Singleton FaceIdentityService ─────────────────────────────────────────

  static FaceIdentityService? _identityService;

  /// Returns an initialised [FaceIdentityService], creating one on first call.
  ///
  /// Uses [FaceIdMode.verificationOnly] so the service never auto-registers
  /// unknown faces — only explicit [FaceIdentityService.registerEmbedding]
  /// calls add entries to the gallery.
  static Future<FaceIdentityService> getIdentityService() async {
    if (_identityService == null || !_identityService!.isReady) {
      _identityService = FaceIdentityService(
        mode: FaceIdMode.verificationOnly,
        similarityThreshold: 0.82,
      );
      await _identityService!.initialize();
      debugPrint('[FaceEnrollmentService] FaceIdentityService initialised. '
          'Gallery size: ${_identityService!.registeredFaceIds.length}');
    }
    return _identityService!;
  }

  // ── ML Kit face detector (reused across calls) ────────────────────────────

  static FaceDetector? _detector;

  static FaceDetector _getDetector() {
    _detector ??= FaceDetector(
      options: FaceDetectorOptions(
        enableLandmarks: true,
        enableClassification: false,
        enableTracking: false,
        minFaceSize: 0.1,
        performanceMode: FaceDetectorMode.accurate,
      ),
    );
    return _detector!;
  }

  // ── Public API ────────────────────────────────────────────────────────────

  /// Enroll a face from a server photo URL.
  ///
  /// Downloads the photo, saves bytes to local SQLite for offline records,
  /// detects the face with ML Kit, computes an embedding, and registers it
  /// in the gallery under [faceId].
  static Future<EnrollmentResult> enrollFromUrl({
    required String photoUrl,
    required String faceId,
  }) async {
    debugPrint('[FaceEnrollmentService] enrollFromUrl faceId=$faceId url=$photoUrl');
    try {
      final response = await http
          .get(Uri.parse(photoUrl))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        return EnrollmentResult.fail(
          'Photo download failed (HTTP ${response.statusCode})',
        );
      }
      final imageBytes = response.bodyBytes;

      // Save faceJpg bytes to SQLite for on-record display and offline use
      try {
        final db = DbService();
        await db.init();
        final person = await db.getPersonById(faceId);
        if (person != null) {
          final updated = EmployeeModel(
            name: person.name,
            faceJpg: imageBytes,
            templates: person.templates ?? Uint8List(0),
            employeeId: person.employeeId,
            id: person.id,
            phone: person.phone,
            photo: person.photo ?? photoUrl,
            shiftTime: person.shiftTime,
            faceId: person.faceId ?? faceId,
          );
          await db.updatePerson(updated);
          debugPrint('[FaceEnrollmentService] Saved faceJpg to SQLite for $faceId');
        }
      } catch (dbErr) {
        debugPrint('[FaceEnrollmentService] SQLite faceJpg save error: $dbErr');
      }

      return enrollFromBytes(
        imageBytes: imageBytes,
        faceId: faceId,
      );
    } on Exception catch (e) {
      debugPrint('[FaceEnrollmentService] enrollFromUrl error: $e');
      return EnrollmentResult.fail('Could not download photo: $e');
    }
  }

  /// Enroll a face from JPEG/PNG bytes (e.g. from a local [File.readAsBytes]).
  ///
  /// Steps:
  /// 1. Decode JPEG/PNG → raw BGRA bytes (via `image` package)
  /// 2. ML Kit face detection on the image via a temporary file
  /// 3. [FaceIdentityService.computeEmbeddingFromBgra]
  /// 4. [FaceIdentityService.registerEmbedding]
  ///
  /// Returns [EnrollmentResult.fail] with a descriptive message when any step
  /// fails so the caller can show a retry / re-upload prompt.
  static Future<EnrollmentResult> enrollFromBytes({
    required Uint8List imageBytes,
    required String faceId,
  }) async {
    debugPrint('[FaceEnrollmentService] enrollFromBytes faceId=$faceId  '
        'bytes=${imageBytes.length}');
    File? tempFile;
    try {
      // ── 1. Decode JPEG/PNG ─────────────────────────────────────────────────
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null) {
        return EnrollmentResult.fail('Could not decode image file.');
      }

      final int width  = decoded.width;
      final int height = decoded.height;

      // ── 2. Convert to BGRA8888 bytes ───────────────────────────────────────
      final bgraBytes = _imageToBgra(decoded);

      // ── 3. ML Kit face detection using temp file ───────────────────────────
      // On Android, InputImage.fromBytes does not support BGRA8888.
      // Writing to a temp file and using InputImage.fromFile works natively
      // on both Android and iOS without any platform format mismatch.
      final tempDir = Directory.systemTemp;
      tempFile = File('${tempDir.path}/face_enroll_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await tempFile.writeAsBytes(imageBytes, flush: true);

      final inputImage = InputImage.fromFile(tempFile);
      final detector   = _getDetector();
      final faces      = await detector.processImage(inputImage);

      if (faces.isEmpty) {
        debugPrint('[FaceEnrollmentService] No face detected for faceId=$faceId');
        return EnrollmentResult.fail(
          'No face detected in the photo. '
          'Please upload a clear, front-facing photo.',
        );
      }

      final face = faces.first;
      final bbox = face.boundingBox;

      // Eye landmarks (improves embedding alignment when present)
      final leftEye  = face.landmarks[FaceLandmarkType.leftEye];
      final rightEye = face.landmarks[FaceLandmarkType.rightEye];

      debugPrint('[FaceEnrollmentService] Face detected  bbox=$bbox  '
          'leftEye=${leftEye?.position}  rightEye=${rightEye?.position}');

      // ── 4. Compute embedding ───────────────────────────────────────────────
      final service = await getIdentityService();
      final embedding = await service.computeEmbeddingFromBgra(
        bgraBytes:       bgraBytes,
        imageWidth:      width,
        imageHeight:     height,
        faceBoundingBox: bbox,
        leftEyeX:  leftEye?.position.x.toDouble(),
        leftEyeY:  leftEye?.position.y.toDouble(),
        rightEyeX: rightEye?.position.x.toDouble(),
        rightEyeY: rightEye?.position.y.toDouble(),
      );

      if (embedding == null) {
        return EnrollmentResult.fail(
          'Could not compute face embedding. '
          'Please try with a better-lit, front-facing photo.',
        );
      }

      // ── 5. Register in gallery ─────────────────────────────────────────────
      final registered = await service.registerEmbedding(faceId, embedding);
      if (!registered) {
        return EnrollmentResult.fail(
          'Face quality too low for enrollment. '
          'Please use a clear, well-lit photo.',
        );
      }

      debugPrint('[FaceEnrollmentService] ✓ Enrolled faceId=$faceId');
      return EnrollmentResult.ok(faceId);
    } catch (e, st) {
      debugPrint('[FaceEnrollmentService] enrollFromBytes error: $e\n$st');
      return EnrollmentResult.fail('Enrollment error: $e');
    } finally {
      if (tempFile != null && await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  // ── Internal helpers ──────────────────────────────────────────────────────

  /// Convert an [img.Image] to a flat BGRA8888 byte buffer.
  ///
  /// ML Kit's [InputImage.fromBytes] with [InputImageFormat.bgra8888] expects
  /// 4 bytes per pixel in B-G-R-A order.
  static Uint8List _imageToBgra(img.Image image) {
    // Convert to 8-bit RGBA first for a uniform channel layout.
    final rgba   = image.convert(numChannels: 4);
    final pixels = rgba.getBytes(order: img.ChannelOrder.rgba);
    final bgra   = Uint8List(pixels.length);
    for (int i = 0; i < pixels.length; i += 4) {
      bgra[i]     = pixels[i + 2]; // B ← R
      bgra[i + 1] = pixels[i + 1]; // G ← G
      bgra[i + 2] = pixels[i];     // R ← B
      bgra[i + 3] = pixels[i + 3]; // A ← A
    }
    return bgra;
  }
}
