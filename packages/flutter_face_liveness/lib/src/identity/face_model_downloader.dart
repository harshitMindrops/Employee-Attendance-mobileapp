import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Downloads or extracts pre-bundled FaceNet TFLite model on first use.
class FaceModelDownloader {
  static const String _modelFileName = 'ffl_mobile_face_net_v1.tflite';

  /// GitHub Releases download URL for the bundled FaceNet model.
  static const String _modelUrl =
      'https://github.com/sanjaysharmajw/flutter_face_liveness/releases/download/v2.0.0-models/mobile_face_net.tflite';

  /// Fallback mirror (in case primary URL is unavailable).
  static const String _fallbackUrl =
      'https://github.com/shubham0204/FaceRecognition_With_FaceNet_Android/raw/master/app/src/main/assets/facenet.tflite';

  /// Minimum valid file size (sanity check against incomplete downloads).
  static const int _minValidBytes = 1024 * 1024; // 1 MB

  // Progress callback — value 0.0 to 1.0, null when complete
  final void Function(double progress)? onProgress;

  FaceModelDownloader({this.onProgress});

  /// Returns the local path to the cached model, extracting from assets or downloading if needed.
  Future<String> ensureModel() async {
    final dir   = await getApplicationDocumentsDirectory();
    final path  = '${dir.path}/$_modelFileName';
    final file  = File(path);

    if (await _isValid(file)) {
      debugPrint('[FaceModelDownloader] Using cached model at $path');
      return path;
    }

    // Try extracting from pre-bundled assets first (0ms offline load)
    for (final assetPath in const [
      'assets/models/mobilefacenet.tflite',
      'assets/models/mobile_face_net.tflite',
      'assets/mobilefacenet.tflite',
    ]) {
      try {
        debugPrint('[FaceModelDownloader] Checking pre-bundled asset $assetPath...');
        final bytes = await rootBundle.load(assetPath);
        if (bytes.lengthInBytes >= _minValidBytes) {
          debugPrint('[FaceModelDownloader] Extracting bundled asset $assetPath (${bytes.lengthInBytes} bytes)...');
          await file.writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            flush: true,
          );
          if (await _isValid(file)) {
            debugPrint('[FaceModelDownloader] Model extracted successfully from asset!');
            return path;
          }
        }
      } catch (_) {
        // Asset not found under this path, continue checking
      }
    }

    debugPrint('[FaceModelDownloader] Downloading FaceNet model (~23 MB)…');
    await _download(_modelUrl, file);

    if (!await _isValid(file)) {
      // Primary failed — try fallback
      debugPrint('[FaceModelDownloader] Primary download incomplete, trying fallback…');
      await _download(_fallbackUrl, file);
    }

    if (!await _isValid(file)) {
      throw const FaceModelDownloadException(
        'Failed to download the FaceNet model from both primary and fallback URLs.\n'
        'Check your internet connection and try again.',
      );
    }

    debugPrint('[FaceModelDownloader] Model ready: $path');
    return path;
  }

  Future<bool> _isValid(File file) async {
    if (!await file.exists()) return false;
    final size = await file.length();
    return size >= _minValidBytes;
  }

  Future<void> _download(String url, File dest) async {
    try {
      final request  = http.Request('GET', Uri.parse(url));
      final client   = http.Client();
      try {
        final response = await client.send(request).timeout(
          const Duration(minutes: 5),
          onTimeout: () {
            client.close();
            throw TimeoutException('Face model download timed out');
          },
        );

        if (response.statusCode != 200) {
          debugPrint('[FaceModelDownloader] HTTP ${response.statusCode} from $url');
          return;
        }

        final total   = response.contentLength ?? 0;
        int   received = 0;
        final sink    = dest.openWrite();

        await for (final chunk in response.stream.timeout(
          const Duration(minutes: 5),
        )) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call(received / total);
        }
        await sink.flush();
        await sink.close();
        onProgress?.call(1.0);
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('[FaceModelDownloader] Download error from $url: $e');
      if (await dest.exists()) await dest.delete();
    }
  }

  /// Delete the cached model (e.g. to force a re-download after an update).
  static Future<void> clearCache() async {
    final dir  = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$_modelFileName');
    if (await file.exists()) await file.delete();
    debugPrint('[FaceModelDownloader] Cache cleared');
  }
}

class FaceModelDownloadException implements Exception {
  const FaceModelDownloadException(this.message);
  final String message;

  @override
  String toString() => 'FaceModelDownloadException: $message';
}
