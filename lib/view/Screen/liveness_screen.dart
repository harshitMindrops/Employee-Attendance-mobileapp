import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Result of the liveness check
class LivenessCheckResult {
  final bool success;
  final File? capturedImage;
  final String message;

  const LivenessCheckResult({
    required this.success,
    this.capturedImage,
    required this.message,
  });
}

/// Enum for the current state of liveness detection
enum _LivenessState {
  initializing,
  waitingForFace,
  detectingBlink,
  success,
  failed,
  timeout,
}

/// Anti-Spoofing Liveness Screen: Uses real-time camera image stream for fast,
/// zero-disk memory processing to prevent camera buffer freezes and crashes.
class LivenessScreen extends StatefulWidget {
  final String title;
  final int timeoutSeconds;

  const LivenessScreen({
    super.key,
    this.title = 'Face Verification',
    this.timeoutSeconds = 30,
  });

  /// Navigate to the liveness screen and await a [LivenessCheckResult].
  static Future<LivenessCheckResult?> show(
    BuildContext context, {
    String title = 'Face Verification',
    int timeoutSeconds = 30,
  }) {
    return Navigator.of(context).push<LivenessCheckResult>(
      MaterialPageRoute(
        builder: (_) => LivenessScreen(
          title: title,
          timeoutSeconds: timeoutSeconds,
        ),
      ),
    );
  }

  @override
  State<LivenessScreen> createState() => _LivenessScreenState();
}

class _LivenessScreenState extends State<LivenessScreen>
    with WidgetsBindingObserver {
  // Camera
  CameraController? _camera;
  CameraDescription? _cameraDescription;
  bool _cameraReady = false;

  // ML Kit Face Detector
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      enableTracking: true,
      performanceMode: FaceDetectorMode.fast,
    ),
  );
  bool _isProcessing = false;

  // Liveness state
  _LivenessState _state = _LivenessState.initializing;
  int _timeRemaining = 30;
  Timer? _countdownTimer;

  // Blink tracking variables (Anti-Spoofing)
  double? _prevLeftOpen;
  double? _prevRightOpen;
  bool _eyesClosedDetected = false;
  bool _livenessCompleted = false;

  File? _capturedImage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timeRemaining = widget.timeoutSeconds;
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _stopCameraStream();
    _camera?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_camera == null || !(_camera?.value.isInitialized ?? false)) return;
    if (state == AppLifecycleState.inactive) {
      _stopCameraStream();
      _camera?.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _failWith('No camera available on this device.');
        return;
      }

      _cameraDescription = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      _camera = CameraController(
        _cameraDescription!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await _camera!.initialize();

      if (!mounted) return;

      setState(() {
        _cameraReady = true;
        _state = _LivenessState.waitingForFace;
      });

      _startCountdown();
      _startCameraStream();
    } catch (e) {
      debugPrint('LivenessScreen: camera init error: $e');
      _failWith('Failed to initialize camera.');
    }
  }

  void _startCountdown() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _timeRemaining--);
      if (_timeRemaining <= 0) {
        _countdownTimer?.cancel();
        _stopCameraStream();
        if (_state != _LivenessState.success) {
          _setState(_LivenessState.timeout);
          Future.delayed(const Duration(seconds: 1), _returnFailed);
        }
      }
    });
  }

  void _startCameraStream() {
    if (_camera == null || !_camera!.value.isInitialized) return;

    _camera!.startImageStream((CameraImage image) async {
      if (!mounted || _isProcessing || !_cameraReady || _livenessCompleted) return;
      if (_state == _LivenessState.success ||
          _state == _LivenessState.failed ||
          _state == _LivenessState.timeout) return;

      _isProcessing = true;
      try {
        final inputImage = _inputImageFromCameraImage(image);
        if (inputImage == null) return;

        final faces = await _faceDetector.processImage(inputImage);
        if (!mounted || _livenessCompleted) return;

        if (faces.isEmpty) {
          _prevLeftOpen = null;
          _prevRightOpen = null;
          _eyesClosedDetected = false;
          if (mounted && _state != _LivenessState.waitingForFace) {
            setState(() => _state = _LivenessState.waitingForFace);
          }
        } else {
          final face = faces.first;
          final leftOpen = face.leftEyeOpenProbability ?? 0.0;
          final rightOpen = face.rightEyeOpenProbability ?? 0.0;

          if (mounted && _state == _LivenessState.waitingForFace) {
            setState(() => _state = _LivenessState.detectingBlink);
          }

          // Anti-Spoofing Single Blink Logic:
          // 1. Detect transition from open eyes (>0.55) to closed eyes (<0.25)
          if (_prevLeftOpen != null && _prevRightOpen != null) {
            if (_prevLeftOpen! > 0.55 &&
                _prevRightOpen! > 0.55 &&
                leftOpen < 0.25 &&
                rightOpen < 0.25) {
              _eyesClosedDetected = true;
              debugPrint('LivenessScreen: Eyes closed detected');
            }

            // 2. Detect re-opening of eyes (>0.50) after closing -> 1 Genuine Blink complete!
            if (_eyesClosedDetected && leftOpen > 0.50 && rightOpen > 0.50) {
              debugPrint('LivenessScreen: Single blink completed successfully');
              _livenessCompleted = true;
              await _stopCameraStream();
              await _captureFinalPhotoAndFinish();
              return;
            }
          }

          _prevLeftOpen = leftOpen;
          _prevRightOpen = rightOpen;
        }
      } catch (e) {
        debugPrint('LivenessScreen: detection error: $e');
      } finally {
        _isProcessing = false;
      }
    });
  }

  Future<void> _stopCameraStream() async {
    try {
      if (_camera != null && _camera!.value.isStreamingImages) {
        await _camera!.stopImageStream();
      }
    } catch (e) {
      debugPrint('LivenessScreen: error stopping camera stream: $e');
    }
  }

  Future<void> _captureFinalPhotoAndFinish() async {
    try {
      if (_camera != null && _camera!.value.isInitialized) {
        final xFile = await _camera!.takePicture();
        _capturedImage = File(xFile.path);
      }
    } catch (e) {
      debugPrint('LivenessScreen: capture photo error: $e');
    }
    _onLivenessSuccess();
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_cameraDescription == null) return null;

    final sensorOrientation = _cameraDescription!.sensorOrientation;
    final rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;

    if (image.planes.length != 1 && image.planes.length != 3) return null;

    final WriteBuffer allBytes = WriteBuffer();
    for (final Plane plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  void _onLivenessSuccess() {
    _countdownTimer?.cancel();
    _setState(_LivenessState.success);

    Future.delayed(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      Navigator.of(context).pop(
        LivenessCheckResult(
          success: true,
          capturedImage: _capturedImage,
          message: 'Liveness verified successfully.',
        ),
      );
    });
  }

  void _failWith(String message) {
    if (!mounted) return;
    _stopCameraStream();
    _countdownTimer?.cancel();
    _setState(_LivenessState.failed);
    Future.delayed(const Duration(seconds: 1), () {
      if (!mounted) return;
      Navigator.of(context).pop(
        LivenessCheckResult(success: false, message: message),
      );
    });
  }

  void _returnFailed() {
    if (!mounted) return;
    Navigator.of(context).pop(
      LivenessCheckResult(
        success: false,
        message: 'Verification timed out. Please try again.',
      ),
    );
  }

  void _setState(_LivenessState newState) {
    if (mounted) setState(() => _state = newState);
  }

  void _onCancel() {
    _stopCameraStream();
    _countdownTimer?.cancel();
    Navigator.of(context).pop(
      LivenessCheckResult(success: false, message: 'Cancelled by user.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white),
          onPressed: _onCancel,
        ),
        title: Text(
          widget.title,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 12),
            _buildCameraPreview(),
            const SizedBox(height: 24),
            _buildInstructionCard(),
            const Spacer(),
            if (_cameraReady) _buildTimerBar(),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraPreview() {
    return Container(
      width: 280,
      height: 280,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: _borderColor(), width: 4),
        boxShadow: [
          BoxShadow(
            color: _borderColor().withOpacity(0.4),
            blurRadius: 20,
            spreadRadius: 2,
          ),
        ],
      ),
      child: ClipOval(
        child: _cameraReady
            ? OverflowBox(
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: _camera!.value.previewSize!.height,
                    height: _camera!.value.previewSize!.width,
                    child: CameraPreview(_camera!),
                  ),
                ),
              )
            : Container(
                color: Colors.grey[900],
                child: const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              ),
      ),
    );
  }

  Color _borderColor() {
    switch (_state) {
      case _LivenessState.success:
        return Colors.greenAccent;
      case _LivenessState.failed:
      case _LivenessState.timeout:
        return Colors.redAccent;
      case _LivenessState.detectingBlink:
        return Colors.blueAccent;
      default:
        return Colors.white38;
    }
  }

  Widget _buildInstructionCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _buildCardContent(),
      ),
    );
  }

  Widget _buildCardContent() {
    switch (_state) {
      case _LivenessState.initializing:
        return _card(
          key: const ValueKey('init'),
          icon: Icons.camera_alt,
          iconColor: Colors.white70,
          bgColor: Colors.white10,
          title: 'Initializing Camera...',
          subtitle: 'Please wait a moment.',
        );
      case _LivenessState.waitingForFace:
        return _card(
          key: const ValueKey('wait'),
          icon: Icons.face_outlined,
          iconColor: Colors.orangeAccent,
          bgColor: Colors.orange.withOpacity(0.12),
          title: 'Position Your Face',
          subtitle: 'Place your face clearly inside the circle.',
        );
      case _LivenessState.detectingBlink:
        return _card(
          key: const ValueKey('blink'),
          icon: Icons.remove_red_eye_outlined,
          iconColor: Colors.blueAccent,
          bgColor: Colors.blue.withOpacity(0.12),
          title: 'Blink Once',
          subtitle: 'Blink your eyes once naturally to verify.',
        );
      case _LivenessState.success:
        return _card(
          key: const ValueKey('success'),
          icon: Icons.check_circle,
          iconColor: Colors.greenAccent,
          bgColor: Colors.green.withOpacity(0.12),
          title: 'Liveness Verified!',
          subtitle: 'Processing your face...',
        );
      case _LivenessState.failed:
        return _card(
          key: const ValueKey('failed'),
          icon: Icons.error_outline,
          iconColor: Colors.redAccent,
          bgColor: Colors.red.withOpacity(0.12),
          title: 'Verification Failed',
          subtitle: 'Could not verify. Please try again.',
        );
      case _LivenessState.timeout:
        return _card(
          key: const ValueKey('timeout'),
          icon: Icons.timer_off,
          iconColor: Colors.redAccent,
          bgColor: Colors.red.withOpacity(0.12),
          title: "Time's Up!",
          subtitle: 'Verification timed out. Please try again.',
        );
    }
  }

  Widget _card({
    required Key key,
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
    required String title,
    required String subtitle,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: iconColor.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 32),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.7),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimerBar() {
    final ratio = _timeRemaining / widget.timeoutSeconds;
    final barColor = _timeRemaining <= 10 ? Colors.redAccent : Colors.blueAccent;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Time remaining',
                style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12),
              ),
              Text(
                '${_timeRemaining}s',
                style: TextStyle(
                  color: barColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }
}
