import 'dart:io';
import 'dart:math' as math;


import 'package:flutter/foundation.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'face_model_downloader.dart';

/// Wraps a face-embedding TFLite model (auto-downloaded on first use).
///
/// The model source can vary at runtime — the primary download is a
/// MobileFaceNet model (typically 112×112 input, 192-dim output), with a
/// FaceNet model (160×160 input, 128-dim output) as fallback. These two
/// architectures do NOT share input/output shapes, so instead of assuming
/// one, this class reads the *actual* shapes off the loaded interpreter.
/// Feeding a model the wrong input size causes internal fixed-shape RESHAPE
/// nodes to fail ("num_input_elements != num_output_elements") even though
/// the model loads successfully — hardcoding shapes here previously caused
/// exactly that failure whenever the MobileFaceNet model was the one that
/// actually got downloaded/cached.
class FaceEmbeddingModel {
  // Used only if shape introspection fails for some reason.
  static const int _fallbackInputSize    = 160;
  static const int _fallbackEmbeddingSize = 128;

  Interpreter? _interpreter;
  int _inputSize     = _fallbackInputSize;
  int _embeddingSize = _fallbackEmbeddingSize;

  /// Square input side length (pixels) required by the currently loaded model.
  int get inputSize => _inputSize;

  /// Embedding vector length produced by the currently loaded model.
  int get embeddingSize => _embeddingSize;

  bool get isLoaded => _interpreter != null;

  /// Downloads the model if needed, then loads it into the TFLite interpreter.
  ///
  /// [onProgress] receives 0.0–1.0 while downloading (null when loading from cache).
  Future<void> load({void Function(double)? onProgress}) async {
    final downloader = FaceModelDownloader(onProgress: onProgress);
    final modelPath  = await downloader.ensureModel();

    try {
      final opts = InterpreterOptions()..threads = 2;
      final interpreter = Interpreter.fromFile(File(modelPath), options: opts);
      interpreter.allocateTensors();

      // Read the model's real tensor shapes instead of assuming a fixed
      // architecture — see class doc for why this matters.
      final inputShape  = interpreter.getInputTensor(0).shape;  // [1, H, W, 3]
      final outputShape = interpreter.getOutputTensor(0).shape; // [1, N]

      if (inputShape.length == 4 && inputShape[1] == inputShape[2] && inputShape[1] > 0) {
        _inputSize = inputShape[1];
      } else {
        debugPrint('[FaceEmbeddingModel] Unexpected input shape $inputShape, '
            'falling back to ${_fallbackInputSize}x$_fallbackInputSize');
        _inputSize = _fallbackInputSize;
      }

      if (outputShape.length == 2 && outputShape[1] > 0) {
        _embeddingSize = outputShape[1];
      } else {
        debugPrint('[FaceEmbeddingModel] Unexpected output shape $outputShape, '
            'falling back to $_fallbackEmbeddingSize');
        _embeddingSize = _fallbackEmbeddingSize;
      }

      _interpreter = interpreter;
      debugPrint('[FaceEmbeddingModel] Loaded from $modelPath '
          '(input=${_inputSize}x$_inputSize, embeddingSize=$_embeddingSize)');
    } catch (e) {
      _interpreter = null;
      // Corrupted cache — delete and rethrow so the next call re-downloads
      await FaceModelDownloader.clearCache();
      throw Exception('[FaceEmbeddingModel] Load failed (cache cleared): $e');
    }
  }

  /// Returns an L2-normalised face embedding, or `null` on error.
  ///
  /// [input] must be a [Float32List] of length `inputSize * inputSize * 3`,
  /// with pixel values in the range [-1, 1]. Use [inputSize] to size the
  /// preprocessing step correctly for whichever model is currently loaded.
  List<double>? infer(Float32List input) {
    if (_interpreter == null) return null;
    final expected = _inputSize * _inputSize * 3;
    if (input.length != expected) {
      debugPrint('[FaceEmbeddingModel] Preprocessed input has ${input.length} '
          'elements but the loaded model expects $expected '
          '(${_inputSize}x$_inputSize x3). Preprocessing must use '
          'FaceEmbeddingModel.inputSize.');
      return null;
    }
    try {
      final inputTensor  = input.reshape([1, _inputSize, _inputSize, 3]);
      final outputBuffer = [List<double>.filled(_embeddingSize, 0.0)];
      _interpreter!.run(inputTensor, outputBuffer);
      return _l2Normalize(outputBuffer[0]);
    } catch (e) {
      debugPrint('[FaceEmbeddingModel] Inference error: $e');
      return null;
    }
  }

  static List<double> _l2Normalize(List<double> v) {
    double norm = 0.0;
    for (final x in v) { norm += x * x; }
    norm = math.sqrt(norm);
    if (norm < 1e-10) return v;
    return v.map((x) => x / norm).toList();
  }

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
  }
}
