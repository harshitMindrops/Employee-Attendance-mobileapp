import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_exif_rotation/flutter_exif_rotation.dart';
import 'package:face_match_liveness/face_match_liveness.dart';



/// Drop-in replacement for facesdk_plugin's FacesdkPlugin class.
/// Method names are kept the same as the old plugin on purpose,
/// so the rest of the app (DB code, UI code) needs minimal changes.
class FaceService {
  static FaceService? _instance;
  late FaceCompare _faceCompare;

  FaceService._();

  static Future<FaceService> getInstance() async {
    if (_instance == null) {
      _instance = FaceService._();
      _instance!._faceCompare = await FaceCompare.create();
    }
    return _instance!;
  }

  /// Replaces _facesdkPlugin.init() -- no license needed, always succeeds
  Future<int> init() async => 0; // 0 = success (same convention as before)

  /// Replaces _facesdkPlugin.setActivation(...) -- kept as no-op so old
  /// calling code doesn't break; safe to delete calls to this later.
  Future<void> setActivation(dynamic params) async {}

  /// Replaces _facesdkPlugin.setParam({'check_liveness_level': ...}) -- no-op,
  /// liveness is now handled by the FaceLiveness screen instead.
  Future<void> setParam(Map<String, dynamic> params) async {}

  /// Replaces _facesdkPlugin.extractFaces(imagePath)
  /// Returns the SAME shape your DB code already expects:
  /// {'faceJpg': Uint8List, 'templates': Uint8List}
  Future<Map<String, Uint8List>?> extractFaces(String imagePath) async {
    try {
      File fileToUse = File(imagePath);
      try {
        fileToUse = await FlutterExifRotation.rotateImage(path: imagePath);
      } catch (e) {
        print('FlutterExifRotation error (using original file): $e');
      }

      final embedding = await _faceCompare.getEmbedding(fileToUse); // List<double>
      final templatesBytes = _doublesToBytes(embedding);
      final faceJpgBytes = await fileToUse.readAsBytes();
      return {'faceJpg': faceJpgBytes, 'templates': templatesBytes};
    } catch (e) {
      print('FaceService.extractFaces error: $e');
      return null;
    }
  }


  /// Replaces _facesdkPlugin.similarityCalculation(t1, t2)
  /// Takes the same Uint8List templates stored in your DB and compares them.
  /// Returns a value between -1 and 1 (same scale your old threshold ~0.8 used).
  Future<double?> similarityCalculation(Uint8List? t1, Uint8List? t2) async {
    if (t1 == null || t2 == null) return null;
    final e1 = _bytesToDoubles(t1);
    final e2 = _bytesToDoubles(t2);
    return _faceCompare.cosineSimilarity(e1, e2);
  }

  Uint8List _doublesToBytes(List<double> values) {
    final buffer = Float64List.fromList(values);
    return buffer.buffer.asUint8List();
  }

  List<double> _bytesToDoubles(Uint8List bytes) {
    return bytes.buffer
        .asFloat64List(bytes.offsetInBytes, bytes.length ~/ 8)
        .toList();
  }
}