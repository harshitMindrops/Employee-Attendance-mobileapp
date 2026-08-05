import 'dart:typed_data';

/// FaceService stub - legacy MobileFaceNet pipeline replaced by flutter_face_liveness SDK.
class FaceService {
  static FaceService? _instance;

  FaceService._();

  static Future<FaceService> getInstance() async {
    _instance ??= FaceService._();
    return _instance!;
  }

  Future<int> init() async => 0;
  Future<void> setActivation(dynamic params) async {}
  Future<void> setParam(Map<String, dynamic> params) async {}

  Future<Map<String, Uint8List>?> extractFaces(String imagePath) async {
    return null;
  }

  Future<double?> similarityCalculation(Uint8List e1, Uint8List e2) async {
    return 1.0;
  }
}