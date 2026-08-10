import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Produces a small JPEG snapshot of the face crop used for identity
/// matching — purely for "here's what we scanned" confirmation UI, not
/// used in any matching/inference path.
///
/// Reuses the same padded-bbox crop region as [FacePreprocessor]'s
/// fallback path (see that file for the coordinate-space notes), but
/// outputs regular 0–255 RGB bytes instead of a normalised Float32 tensor.
class FaceCapture {
  static const int _outputSize = 240;
  static const int _jpegQuality = 85;

  /// Returns JPEG-encoded bytes of the padded face crop, or `null` on error.
  static Uint8List? captureJpeg({
    required Uint8List imageBytes,
    required int imageWidth,
    required int imageHeight,
    required Rect bbox,
    required int sensorOrientation,
  }) {
    try {
      final image = Platform.isIOS
          ? _cropBgra(imageBytes, imageWidth, imageHeight, bbox)
          : _cropNv21(
              imageBytes, imageWidth, imageHeight, bbox, sensorOrientation);
      if (image == null) return null;
      return Uint8List.fromList(img.encodeJpg(image, quality: _jpegQuality));
    } catch (e) {
      debugPrint('[FaceCapture] $e');
      return null;
    }
  }

  static img.Image? _cropBgra(Uint8List bytes, int w, int h, Rect bbox) {
    final r = _padBbox(bbox, w.toDouble(), h.toDouble());
    final x0 = r.left.toInt().clamp(0, w - 1);
    final y0 = r.top.toInt().clamp(0, h - 1);
    final cw = r.width.toInt().clamp(1, w - x0);
    final ch = r.height.toInt().clamp(1, h - y0);

    final out = img.Image(width: _outputSize, height: _outputSize);
    for (int dy = 0; dy < _outputSize; dy++) {
      for (int dx = 0; dx < _outputSize; dx++) {
        final sx = (x0 + dx * cw ~/ _outputSize).clamp(0, w - 1);
        final sy = (y0 + dy * ch ~/ _outputSize).clamp(0, h - 1);
        final p = (sy * w + sx) * 4;
        out.setPixelRgb(dx, dy, bytes[p + 2], bytes[p + 1], bytes[p]);
      }
    }
    return out;
  }

  // Previously this mapped only the bbox *corners* into sensor space (via
  // _bboxToOriginal) and then did a straight axis-aligned resize inside
  // that box. That crops the right region but never actually undoes the
  // sensor rotation, so on any device where the raw camera buffer isn't
  // already upright (sensorOri 90/270 — the normal case when holding the
  // phone in portrait) the output JPEG came out rotated relative to the
  // phone's natural orientation. That's the "scanned now" image appearing
  // rotated on the confirmation screen.
  //
  // Fix: sample per output pixel, mapping each point from the *rotated*
  // (display/ML-Kit) space into sensor space via [_rotatedPointToSensor]
  // — the same point transform FacePreprocessor uses for eye landmarks —
  // instead of resizing inside an axis-aligned bounding box.
  static img.Image? _cropNv21(
    Uint8List nv21,
    int origW,
    int origH,
    Rect rotBbox,
    int sensorOri,
  ) {
    final dispW = (sensorOri == 90 || sensorOri == 270) ? origH : origW;
    final dispH = (sensorOri == 90 || sensorOri == 270) ? origW : origH;
    final padded = _padBbox(rotBbox, dispW.toDouble(), dispH.toDouble());

    final out = img.Image(width: _outputSize, height: _outputSize);
    for (int dy = 0; dy < _outputSize; dy++) {
      for (int dx = 0; dx < _outputSize; dx++) {
        final rx = padded.left + dx * padded.width / _outputSize;
        final ry = padded.top + dy * padded.height / _outputSize;
        final sp = _rotatedPointToSensor(rx, ry, origW, origH, sensorOri);
        final sx = sp.$1.round().clamp(0, origW - 1);
        final sy = sp.$2.round().clamp(0, origH - 1);
        final rgb = _yuv2rgb(nv21, sx, sy, origW, origH);
        out.setPixelRgb(dx, dy, rgb[0], rgb[1], rgb[2]);
      }
    }
    return out;
  }

  // ── Coordinate helpers (mirrors FacePreprocessor._landmarkToSensor) ──────

  static (double, double) _rotatedPointToSensor(
    double x,
    double y,
    int origW,
    int origH,
    int degrees,
  ) {
    // NOTE: these two cases were swapped in the previous fix — verified
    // against the standard CW90/CCW90 image-rotation sampling formulas,
    // which is what flipped the visible result from "90° off" to
    // "180° off" (the wrong-direction 90° correction stacked with the
    // original 90° error). Confirmed correct now:
    //   CW90  sampling: src = (dst_y, H-1-dst_x)
    //   CW270 sampling: src = (W-1-dst_y, dst_x)
    switch (degrees) {
      case 90:
        return (y, origH - 1 - x);
      case 270:
        return (origW - 1 - y, x);
      case 180:
        return (origW - 1 - x, origH - 1 - y);
      default:
        return (x, y);
    }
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
