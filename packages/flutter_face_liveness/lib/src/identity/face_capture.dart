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
          : _cropNv21(imageBytes, imageWidth, imageHeight, bbox, sensorOrientation);
      if (image == null) return null;
      return Uint8List.fromList(img.encodeJpg(image, quality: _jpegQuality));
    } catch (e) {
      debugPrint('[FaceCapture] $e');
      return null;
    }
  }

  static img.Image? _cropBgra(Uint8List bytes, int w, int h, Rect bbox) {
    final r  = _padBbox(bbox, w.toDouble(), h.toDouble());
    final x0 = r.left.toInt().clamp(0, w - 1);
    final y0 = r.top.toInt().clamp(0, h - 1);
    final cw = r.width.toInt().clamp(1, w - x0);
    final ch = r.height.toInt().clamp(1, h - y0);

    final out = img.Image(width: _outputSize, height: _outputSize);
    for (int dy = 0; dy < _outputSize; dy++) {
      for (int dx = 0; dx < _outputSize; dx++) {
        final sx = (x0 + dx * cw ~/ _outputSize).clamp(0, w - 1);
        final sy = (y0 + dy * ch ~/ _outputSize).clamp(0, h - 1);
        final p  = (sy * w + sx) * 4;
        out.setPixelRgb(dx, dy, bytes[p + 2], bytes[p + 1], bytes[p]);
      }
    }
    return out;
  }

  static img.Image? _cropNv21(
    Uint8List nv21, int origW, int origH, Rect rotBbox, int sensorOri,
  ) {
    final origBbox = _bboxToOriginal(rotBbox, origW, origH, sensorOri);
    final x0 = origBbox.left.toInt().clamp(0, origW - 1);
    final y0 = origBbox.top.toInt().clamp(0, origH - 1);
    final cw = origBbox.width.toInt().clamp(1, origW - x0);
    final ch = origBbox.height.toInt().clamp(1, origH - y0);

    final out = img.Image(width: _outputSize, height: _outputSize);
    for (int dy = 0; dy < _outputSize; dy++) {
      for (int dx = 0; dx < _outputSize; dx++) {
        final sx = (x0 + dx * cw ~/ _outputSize).clamp(0, origW - 1);
        final sy = (y0 + dy * ch ~/ _outputSize).clamp(0, origH - 1);
        final rgb = _yuv2rgb(nv21, sx, sy, origW, origH);
        out.setPixelRgb(dx, dy, rgb[0], rgb[1], rgb[2]);
      }
    }
    return out;
  }

  // ── Coordinate helpers (mirrors FacePreprocessor) ─────────────────────────

  static Rect _bboxToOriginal(Rect r, int origW, int origH, int degrees) {
    final double l = r.left, t = r.top, ri = r.right, b = r.bottom;
    late final double nl, nt, nr, nb;
    switch (degrees) {
      case 270:
        nl = t; nt = origH - 1 - ri; nr = b; nb = origH - 1 - l;
        break;
      case 90:
        nl = origW - 1 - b; nt = l; nr = origW - 1 - t; nb = ri;
        break;
      case 180:
        nl = origW - 1 - ri; nt = origH - 1 - b; nr = origW - 1 - l; nb = origH - 1 - t;
        break;
      default:
        nl = l; nt = t; nr = ri; nb = b;
    }
    return _padBbox(Rect.fromLTRB(nl, nt, nr, nb), origW.toDouble(), origH.toDouble());
  }

  static Rect _padBbox(Rect box, double maxW, double maxH) {
    final px = box.width  * 0.20;
    final py = box.height * 0.20;
    return Rect.fromLTRB(
      math.max(0, box.left   - px),
      math.max(0, box.top    - py),
      math.min(maxW, box.right  + px),
      math.min(maxH, box.bottom + py),
    );
  }

  static List<int> _yuv2rgb(Uint8List nv21, int x, int y, int w, int h) {
    final yVal   = nv21[y * w + x] & 0xFF;
    final uvBase = w * h + (y >> 1) * w + (x & ~1);
    final vVal   = nv21[uvBase    ] & 0xFF;
    final uVal   = nv21[uvBase + 1] & 0xFF;

    final r = (yVal + 1.402   * (vVal - 128)).round().clamp(0, 255);
    final g = (yVal - 0.34414 * (uVal - 128) - 0.71414 * (vVal - 128)).round().clamp(0, 255);
    final b = (yVal + 1.772   * (uVal - 128)).round().clamp(0, 255);
    return [r, g, b];
  }
}
