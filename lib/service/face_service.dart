import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_exif_rotation/flutter_exif_rotation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'package:image/image.dart' as img;

/// FaceService using google_mlkit_face_detection + tflite_flutter (MobileFaceNet).
/// Produces 192-dim Float64 embeddings (1536 bytes) — compatible with existing DB.
class FaceService {
  static FaceService? _instance;
  late Interpreter _interpreter;
  late FaceDetector _faceDetector;

  FaceService._();

  static Future<FaceService> getInstance() async {
    if (_instance == null) {
      _instance = FaceService._();
      await _instance!._init();
    }
    return _instance!;
  }

  Future<void> _init() async {
    try {
      _interpreter = await Interpreter.fromAsset(
        'assets/models/mobilefacenet.tflite',
      );
      _faceDetector = FaceDetector(
        options: FaceDetectorOptions(
          performanceMode: FaceDetectorMode.fast,
          enableClassification: true,
        ),
      );
      print('FaceService: MobileFaceNet TFLite interpreter loaded successfully.');
    } catch (e) {
      print('FaceService init error: $e');
      rethrow;
    }
  }

  Future<int> init() async => 0;
  Future<void> setActivation(dynamic params) async {}
  Future<void> setParam(Map<String, dynamic> params) async {}

  /// Extracts face embedding from image path.
  /// Returns {'faceJpg': Uint8List, 'templates': Uint8List}
  Future<Map<String, Uint8List>?> extractFaces(String imagePath) async {
    try {
      File fileToUse = File(imagePath);
      try {
        fileToUse = await FlutterExifRotation.rotateImage(path: imagePath);
      } catch (e) {
        print('FlutterExifRotation error (using original): $e');
      }

      if (!fileToUse.existsSync()) {
        print('FaceService: image file does not exist: ${fileToUse.path}');
        return null;
      }

      final bytes = await fileToUse.readAsBytes();
      final decodedImage = img.decodeImage(bytes);
      if (decodedImage == null) {
        print('FaceService: failed to decode image.');
        return null;
      }

      // Detect face bounding box to crop
      img.Image croppedFace;
      try {
        final inputImage = InputImage.fromFilePath(fileToUse.path);
        final faces = await _faceDetector.processImage(inputImage);
        if (faces.isNotEmpty) {
          final bb = faces.first.boundingBox;
          int x = max(0, bb.left.toInt());
          int y = max(0, bb.top.toInt());
          int w = min(decodedImage.width - x, bb.width.toInt());
          int h = min(decodedImage.height - y, bb.height.toInt());
          croppedFace = (w > 0 && h > 0)
              ? img.copyCrop(decodedImage, x: x, y: y, width: w, height: h)
              : decodedImage;
        } else {
          print('FaceService: no face detected by MLKit, using full image.');
          croppedFace = decodedImage;
        }
      } catch (e) {
        print('FaceService: MLKit face detection error, using full image: $e');
        croppedFace = decodedImage;
      }

      final resized = img.copyResize(croppedFace, width: 112, height: 112);

      // Build Float32List input buffer for tensor [1, 112, 112, 3]
      // Normalize pixel values to [-1, 1]: (pixel - 127.5) / 127.5
      final inputBuffer = Float32List(112 * 112 * 3);
      int idx = 0;
      for (int y = 0; y < 112; y++) {
        for (int x = 0; x < 112; x++) {
          final pixel = resized.getPixel(x, y);
          inputBuffer[idx++] = (pixel.r.toDouble() - 127.5) / 127.5;
          inputBuffer[idx++] = (pixel.g.toDouble() - 127.5) / 127.5;
          inputBuffer[idx++] = (pixel.b.toDouble() - 127.5) / 127.5;
        }
      }

      // Copy raw bytes directly into the input tensor
      final inputTensor = _interpreter.getInputTensors().first;
      inputTensor.data = inputBuffer.buffer.asUint8List();

      // Run inference
      _interpreter.invoke();

      // Read raw bytes from the output tensor (Float32, 192 elements = 768 bytes)
      final outputTensor = _interpreter.getOutputTensors().first;
      final outputBytes = outputTensor.data; // Uint8List view of float32 bytes
      final rawOutput = outputBytes.buffer
          .asFloat32List(outputBytes.offsetInBytes, outputBytes.length ~/ 4);

      // Convert to List<double> and L2-normalize
      final embedding = rawOutput.map((e) => e.toDouble()).toList();
      _l2Normalize(embedding);

      final templatesBytes = _doublesToBytes(embedding);
      final faceJpgBytes = Uint8List.fromList(img.encodeJpg(resized));

      print(
        'FaceService: embedding extracted (${embedding.length}-dim, '
        'template=${templatesBytes.length} bytes).',
      );
      return {'faceJpg': faceJpgBytes, 'templates': templatesBytes};
    } catch (e, st) {
      print('FaceService.extractFaces error: $e\n$st');
      return null;
    }
  }

  void _l2Normalize(List<double> v) {
    double norm = 0.0;
    for (final val in v) norm += val * val;
    norm = sqrt(norm);
    if (norm > 0) {
      for (int i = 0; i < v.length; i++) v[i] /= norm;
    }
  }

  /// Cosine similarity between two stored Uint8List templates.
  Future<double?> similarityCalculation(Uint8List? t1, Uint8List? t2) async {
    if (t1 == null || t2 == null) return null;
    final e1 = _bytesToDoubles(t1);
    final e2 = _bytesToDoubles(t2);
    if (e1.isEmpty || e2.isEmpty || e1.length != e2.length) {
      print('FaceService: template length mismatch: ${e1.length} vs ${e2.length}');
      return 0.0;
    }
    return _cosineSimilarity(e1, e2);
  }

  double _cosineSimilarity(List<double> e1, List<double> e2) {
    double dot = 0, norm1 = 0, norm2 = 0;
    for (int i = 0; i < e1.length; i++) {
      dot += e1[i] * e2[i];
      norm1 += e1[i] * e1[i];
      norm2 += e2[i] * e2[i];
    }
    if (norm1 == 0 || norm2 == 0) return 0.0;
    return dot / (sqrt(norm1) * sqrt(norm2));
  }

  /// Serialize List<double> → Uint8List (Float64, 8 bytes per value)
  Uint8List _doublesToBytes(List<double> values) {
    return Float64List.fromList(values).buffer.asUint8List();
  }

  /// Deserialize Uint8List → List<double>
  /// Always copies into a fresh buffer to ensure alignment (offsetInBytes == 0).
  /// Handles:
  ///   1536 bytes = 192 Float64 (our DB format)
  ///    768 bytes = 192 Float32 (raw TFLite output, fallback)
  List<double> _bytesToDoubles(Uint8List bytes) {
    // Copy into a freshly-allocated, offset=0 buffer to satisfy alignment
    // requirements of asFloat64List / asFloat32List.
    final aligned = Uint8List.fromList(bytes);
    if (aligned.length == 1536) {
      return aligned.buffer.asFloat64List().toList();
    } else if (aligned.length == 768) {
      return aligned.buffer.asFloat32List().map((e) => e.toDouble()).toList();
    } else {
      print('FaceService: unexpected template size ${aligned.length} bytes.');
      return aligned.buffer.asFloat64List().toList();
    }
  }

  void dispose() {
    _interpreter.close();
    _faceDetector.close();
  }
}