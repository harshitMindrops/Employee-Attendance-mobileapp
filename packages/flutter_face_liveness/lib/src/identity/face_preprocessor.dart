import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Crops a face region from a raw camera frame and converts it to a
/// square Float32 RGB tensor (values in [-1, 1]) suitable as embedding-model
/// input.
///
/// [targetSize] must match [FaceEmbeddingModel.inputSize] of whichever model
/// is actually loaded (MobileFaceNet and FaceNet expect different input
/// resolutions) — passing a mismatched size here is what causes the
/// embedding model's internal RESHAPE nodes to fail at inference time, since
/// a wrong-size input changes every downstream feature-map dimension.
///
/// When eye positions are supplied, an eye-aligned similarity transform is
/// applied so that both eyes land at fixed target coordinates in every output
/// image. This dramatically reduces intra-person embedding variance and
/// separates same-person and different-person similarity distributions.
class FacePreprocessor {
  /// Default used only when no explicit [prepare.targetSize] is supplied.
  static const int defaultTargetSize = 160;

  // Target eye layout as fractions of targetSize, tuned at 160×160
  // (left eye at (48,60), right eye at (112,60) — standard FaceNet
  // alignment) and scaled proportionally for other input sizes.
  static const double _tgtMidXFrac = 80.0 / 160.0;
  static const double _tgtMidYFrac = 60.0 / 160.0;
  static const double _tgtEyeDistFrac = 64.0 / 160.0;

  /// Returns a [Float32List] of length `targetSize * targetSize * 3`, or
  /// `null` on error.
  ///
  /// [imageBytes]       — NV21 bytes (Android) or BGRA8888 bytes (iOS).
  /// [imageWidth]       — original frame width (before any ML Kit rotation).
  /// [imageHeight]      — original frame height.
  /// [bbox]             — face bounding box in ML Kit output space.
  /// [sensorOrientation]— degrees (0, 90, 180, 270) as reported by the camera.
  /// [leftEyeX/Y]       — left-eye landmark in ML Kit output space (optional).
  /// [rightEyeX/Y]      — right-eye landmark in ML Kit output space (optional).
  /// [targetSize]       — output square side length; must match the
  ///                      embedding model's expected input size.
  ///
  /// When eye positions are provided, an eye-aligned crop is used (preferred).
  /// Falls back to padded-bbox crop when eye positions are absent.
  static Float32List? prepare({
    required Uint8List imageBytes,
    required int imageWidth,
    required int imageHeight,
    required Rect bbox,
    required int sensorOrientation,
    double? leftEyeX,
    double? leftEyeY,
    double? rightEyeX,
    double? rightEyeY,
    int targetSize = defaultTargetSize,
  }) {
    try {
      final hasEyes = leftEyeX != null &&
          leftEyeY != null &&
          rightEyeX != null &&
          rightEyeY != null;

      if (Platform.isIOS) {
        // iOS: BGRA8888, all coordinates are already in display (frame) space.
        if (hasEyes) {
          final aligned = _alignedCropBgra(
            imageBytes,
            imageWidth,
            imageHeight,
            leftEyeX,
            leftEyeY,
            rightEyeX,
            rightEyeY,
            targetSize,
          );
          if (aligned != null) return aligned;
        }
        return _fromBgra(imageBytes, imageWidth, imageHeight, bbox, targetSize);
      }

      // Android: NV21, ML Kit landmarks are in rotated display space.
      if (hasEyes) {
        final le = _landmarkToSensor(
            leftEyeX, leftEyeY, imageWidth, imageHeight, sensorOrientation);
        final re = _landmarkToSensor(
            rightEyeX, rightEyeY, imageWidth, imageHeight, sensorOrientation);
        final aligned = _alignedCropNv21(
          imageBytes,
          imageWidth,
          imageHeight,
          le.$1,
          le.$2,
          re.$1,
          re.$2,
          targetSize,
        );
        if (aligned != null) return aligned;
      }
      return _fromNv21(imageBytes, imageWidth, imageHeight, bbox,
          sensorOrientation, targetSize);
    } catch (e) {
      debugPrint('[FacePreprocessor] $e');
      return null;
    }
  }

  /// Prepare model input from a static image encoded as BGRA bytes.
  ///
  /// Used for enrollment from JPEG/PNG files on both Android and iOS.
  static Float32List? prepareFromBgra({
    required Uint8List bgraBytes,
    required int imageWidth,
    required int imageHeight,
    required Rect bbox,
    double? leftEyeX,
    double? leftEyeY,
    double? rightEyeX,
    double? rightEyeY,
    int targetSize = defaultTargetSize,
  }) {
    try {
      final hasEyes = leftEyeX != null &&
          leftEyeY != null &&
          rightEyeX != null &&
          rightEyeY != null;

      if (hasEyes) {
        final aligned = _alignedCropBgra(
          bgraBytes,
          imageWidth,
          imageHeight,
          leftEyeX,
          leftEyeY,
          rightEyeX,
          rightEyeY,
          targetSize,
        );
        if (aligned != null) return aligned;
      }

      return _fromBgra(
        bgraBytes,
        imageWidth,
        imageHeight,
        bbox,
        targetSize,
      );
    } catch (e) {
      debugPrint('[FacePreprocessor] prepareFromBgra: $e');
      return null;
    }
  }

  // ── Eye-aligned crop (iOS / BGRA) ─────────────────────────────────────────

  static Float32List? _alignedCropBgra(
    Uint8List bytes,
    int w,
    int h,
    double lex,
    double ley,
    double rex,
    double rey,
    int targetSize,
  ) {
    return _alignedCrop(
      bytes,
      w,
      h,
      lex,
      ley,
      rex,
      rey,
      targetSize,
      (sx, sy) {
        final p = (sy * w + sx) * 4;
        return [bytes[p + 2] & 0xFF, bytes[p + 1] & 0xFF, bytes[p] & 0xFF];
      },
    );
  }

  // ── Eye-aligned crop (Android / NV21) ────────────────────────────────────

  static Float32List? _alignedCropNv21(
    Uint8List nv21,
    int w,
    int h,
    double lex,
    double ley,
    double rex,
    double rey,
    int targetSize,
  ) {
    return _alignedCrop(
      nv21,
      w,
      h,
      lex,
      ley,
      rex,
      rey,
      targetSize,
      (sx, sy) => _yuv2rgb(nv21, sx, sy, w, h),
    );
  }

  // ── Core aligned-crop logic (platform-agnostic) ───────────────────────────
  //
  // Applies a similarity transform (rotate + scale + translate) so that:
  //   left eye  → (48, 60)
  //   right eye → (112, 60)
  // in the 160×160 output, making every embedding orientation-invariant.
  //
  // Bilinear interpolation: each output pixel is a weighted average of the
  // 4 nearest source pixels. This eliminates nearest-neighbor aliasing, which
  // caused the same face crop to differ slightly between sessions.

  static Float32List? _alignedCrop(
    Uint8List bytes,
    int w,
    int h,
    double lex,
    double ley,
    double rex,
    double rey,
    int targetSize,
    List<int> Function(int sx, int sy) samplePixel,
  ) {
    final tgtMidX = _tgtMidXFrac * targetSize;
    final tgtMidY = _tgtMidYFrac * targetSize;
    final tgtEyeDist = _tgtEyeDistFrac * targetSize;

    final dx = rex - lex, dy = rey - ley;
    final srcDist = math.sqrt(dx * dx + dy * dy);
    if (srcDist < 8) return null; // eye landmarks too close — unreliable

    final srcAngle = math.atan2(dy, dx);
    final scale = tgtEyeDist / srcDist;
    final srcMx = (lex + rex) / 2;
    final srcMy = (ley + rey) / 2;
    // Inverse similarity transform: rotate by +srcAngle to undo the forward -srcAngle rotation.
    // Using R(srcAngle) = [[cos, -sin], [sin, cos]] applied to the scaled output offset.
    final cosA = math.cos(srcAngle);
    final sinA = math.sin(srcAngle);

    final out = Float32List(targetSize * targetSize * 3);
    int i = 0;

    for (int oy = 0; oy < targetSize; oy++) {
      for (int ox = 0; ox < targetSize; ox++) {
        // Inverse similarity transform: output pixel → fractional source coords
        final ddx = (ox - tgtMidX) / scale;
        final ddy = (oy - tgtMidY) / scale;
        final sxf = srcMx + ddx * cosA - ddy * sinA;
        final syf = srcMy + ddx * sinA + ddy * cosA;

        // Bilinear interpolation — 4 corner pixels + fractional weights
        final x0 = sxf.floor().clamp(0, w - 1);
        final y0 = syf.floor().clamp(0, h - 1);
        final x1 = (x0 + 1).clamp(0, w - 1);
        final y1 = (y0 + 1).clamp(0, h - 1);
        final fx = sxf - x0; // horizontal fractional weight (0.0–1.0)
        final fy = syf - y0; // vertical   fractional weight (0.0–1.0)

        final p00 = samplePixel(x0, y0);
        final p10 = samplePixel(x1, y0);
        final p01 = samplePixel(x0, y1);
        final p11 = samplePixel(x1, y1);

        final r = (1 - fx) * (1 - fy) * p00[0] +
            fx * (1 - fy) * p10[0] +
            (1 - fx) * fy * p01[0] +
            fx * fy * p11[0];
        final g = (1 - fx) * (1 - fy) * p00[1] +
            fx * (1 - fy) * p10[1] +
            (1 - fx) * fy * p01[1] +
            fx * fy * p11[1];
        final b = (1 - fx) * (1 - fy) * p00[2] +
            fx * (1 - fy) * p10[2] +
            (1 - fx) * fy * p01[2] +
            fx * fy * p11[2];

        out[i++] = (r / 128.0) - 1.0;
        out[i++] = (g / 128.0) - 1.0;
        out[i++] = (b / 128.0) - 1.0;
      }
    }
    return out;
  }

  // ── Coordinate transform: ML Kit display space → NV21 sensor space ────────

  static (double, double) _landmarkToSensor(
    double px,
    double py,
    int origW,
    int origH,
    int degrees,
  ) {
    // NOTE: cases 90/270 were swapped here (verified against the standard
    // CW90/CCW90 sampling formulas — src=(y,H-1-x) for CW90, src=(W-1-y,x)
    // for CW270). For a roughly-centred face this only nudged the eye
    // landmarks slightly off their true sensor position rather than
    // sampling a completely different region (a 90°-vs-270° mixup is a
    // 180° point-reflection about the frame centre, which stays close to
    // centre for a centred face) — enough to shave a bit off embedding
    // quality/consistency without an obviously "broken" symptom, which
    // fits the intermittent (not total) match-failure pattern.
    switch (degrees) {
      case 90:
        return (py, origH - 1 - px);
      case 270:
        return (origW - 1 - py, px);
      case 180:
        return (origW - 1 - px, origH - 1 - py);
      default:
        return (px, py);
    }
  }

  // ── Fallback: bbox-padded crop (no eye positions) ─────────────────────────

  static Float32List _fromBgra(
      Uint8List bytes, int w, int h, Rect bbox, int targetSize) {
    final r = _padBbox(bbox, w.toDouble(), h.toDouble());
    return _resampleBgra(bytes, w, h, r, targetSize);
  }

  static Float32List _resampleBgra(
      Uint8List bytes, int w, int h, Rect crop, int targetSize) {
    final out = Float32List(targetSize * targetSize * 3);
    int i = 0;
    final x0 = crop.left.toInt().clamp(0, w - 1);
    final y0 = crop.top.toInt().clamp(0, h - 1);
    final cw = crop.width.toInt().clamp(1, w - x0);
    final ch = crop.height.toInt().clamp(1, h - y0);
    for (int dy = 0; dy < targetSize; dy++) {
      for (int dx = 0; dx < targetSize; dx++) {
        final sx = (x0 + dx * cw ~/ targetSize).clamp(0, w - 1);
        final sy = (y0 + dy * ch ~/ targetSize).clamp(0, h - 1);
        final p = (sy * w + sx) * 4;
        out[i++] = (bytes[p + 2] / 128.0) - 1.0;
        out[i++] = (bytes[p + 1] / 128.0) - 1.0;
        out[i++] = (bytes[p] / 128.0) - 1.0;
      }
    }
    return out;
  }

  // Fallback (no eye landmarks) NV21 crop. Previously this mapped only the
  // bbox *corners* into sensor space via [_bboxToOriginal] and then did a
  // straight axis-aligned resize inside that box — which crops the right
  // region but never actually undoes the sensor rotation, so on any device
  // where the camera buffer isn't already upright (90/270, the common case)
  // every output pixel came out rotated relative to the eye-aligned path.
  // That mismatch between "rotated" and "upright" embeddings for the same
  // face is exactly what caused otherwise-genuine matches to intermittently
  // fall below the similarity threshold (this fallback only kicks in when
  // ML Kit didn't return eye landmarks for a frame — blinks, extreme
  // angles, etc. — which is why the failures looked random).
  //
  // Fix: sample per output pixel, mapping each point from the *rotated*
  // (display/ML-Kit) space into sensor space via [_landmarkToSensor] — the
  // same point transform already proven correct for eye landmarks — instead
  // of resizing inside an axis-aligned bounding box.
  static Float32List _fromNv21(
    Uint8List nv21,
    int origW,
    int origH,
    Rect rotBbox,
    int sensorOri,
    int targetSize,
  ) {
    final dispW = (sensorOri == 90 || sensorOri == 270) ? origH : origW;
    final dispH = (sensorOri == 90 || sensorOri == 270) ? origW : origH;
    final padded = _padBbox(rotBbox, dispW.toDouble(), dispH.toDouble());

    final out = Float32List(targetSize * targetSize * 3);
    int i = 0;
    for (int dy = 0; dy < targetSize; dy++) {
      for (int dx = 0; dx < targetSize; dx++) {
        final rx = padded.left + dx * padded.width / targetSize;
        final ry = padded.top + dy * padded.height / targetSize;
        final sp = _landmarkToSensor(rx, ry, origW, origH, sensorOri);
        final sx = sp.$1.round().clamp(0, origW - 1);
        final sy = sp.$2.round().clamp(0, origH - 1);
        final rgb = _yuv2rgb(nv21, sx, sy, origW, origH);
        out[i++] = (rgb[0] / 128.0) - 1.0;
        out[i++] = (rgb[1] / 128.0) - 1.0;
        out[i++] = (rgb[2] / 128.0) - 1.0;
      }
    }
    return out;
  }

  static Rect _padBbox(Rect box, double maxW, double maxH) {
    final px = box.width * 0.20;
    final py = box.height * 0.20;
    return Rect.fromLTRB(
      math.max(0, box.left - px),
      math.max(0, box.top - py),
      math.min(maxW, box.right + px),
      math.min(maxH, box.bottom + py),
    );
  }

  static List<int> _yuv2rgb(Uint8List nv21, int x, int y, int w, int h) {
    final yVal = nv21[y * w + x] & 0xFF;
    final uvBase = w * h + (y >> 1) * w + (x & ~1);
    final vVal = nv21[uvBase] & 0xFF;
    final uVal = nv21[uvBase + 1] & 0xFF;

    final r = (yVal + 1.402 * (vVal - 128)).round().clamp(0, 255);
    final g = (yVal - 0.34414 * (uVal - 128) - 0.71414 * (vVal - 128))
        .round()
        .clamp(0, 255);
    final b = (yVal + 1.772 * (uVal - 128)).round().clamp(0, 255);
    return [r, g, b];
  }
}
