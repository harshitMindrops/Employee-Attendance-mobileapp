import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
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

/// Custom English liveness screen that replaces the Indonesian face_match_liveness UI.
/// Shows camera preview, detects a blink gesture, then returns a captured [File].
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
  bool _cameraReady = false;

  // ML Kit
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      enableTracking: true,
      performanceMode: FaceDetectorMode.fast,
    ),
  );
  bool _isProcessing = false;
  Timer? _detectionTimer;

  // Liveness state
  _LivenessState _state = _LivenessState.initializing;
  int _timeRemaining = 30;
  Timer? _countdownTimer;

  // Blink detection
  double? _prevLeft;
  double? _prevRight;
  int _blinkCount = 0;
  static const int _blinkThreshold = 2;

  // Face presence tracking
  int _faceFramesCount = 0;
  static const int _faceFramesNeeded = 5;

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
    _detectionTimer?.cancel();
    _camera?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_camera == null || !(_camera?.value.isInitialized ?? false)) return;
    if (state == AppLifecycleState.inactive) {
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

      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      _camera = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await _camera!.initialize();

      if (!mounted) return;

      setState(() {
        _cameraReady = true;
        _state = _LivenessState.waitingForFace;
      });

      _startCountdown();
      _startDetection();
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
        _detectionTimer?.cancel();
        if (_state != _LivenessState.success) {
          _setState(_LivenessState.timeout);
          Future.delayed(const Duration(seconds: 1), _returnFailed);
        }
      }
    });
  }

  void _startDetection() {
    _detectionTimer = Timer.periodic(const Duration(milliseconds: 120), (_) async {
      if (!mounted || _isProcessing || !_cameraReady) return;
      if (_state == _LivenessState.success ||
          _state == _LivenessState.failed ||
          _state == _LivenessState.timeout) return;

      _isProcessing = true;
      try {
        final image = await _camera!.takePicture();
        final file = File(image.path);
        final inputImage = InputImage.fromFilePath(image.path);
        final faces = await _faceDetector.processImage(inputImage);

        if (!mounted) return;

        if (faces.isEmpty) {
          _faceFramesCount = 0;
          if (_state == _LivenessState.detectingBlink) {
            _prevLeft = null;
            _prevRight = null;
          }
          if (mounted) setState(() => _state = _LivenessState.waitingForFace);
        } else {
          _capturedImage = file;
          _faceFramesCount++;

          if (_faceFramesCount >= _faceFramesNeeded &&
              _state == _LivenessState.waitingForFace) {
            if (mounted) setState(() => _state = _LivenessState.detectingBlink);
          }

          if (_state == _LivenessState.detectingBlink) {
            _detectBlink(faces.first);
          }
        }
      } catch (e) {
        debugPrint('LivenessScreen: detection error: $e');
      } finally {
        _isProcessing = false;
      }
    });
  }

  void _detectBlink(Face face) {
    final leftOpen = face.leftEyeOpenProbability;
    final rightOpen = face.rightEyeOpenProbability;

    if (leftOpen == null || rightOpen == null) return;

    if (_prevLeft != null && _prevRight != null) {
      if (_prevLeft! > 0.75 &&
          _prevRight! > 0.75 &&
          leftOpen < 0.25 &&
          rightOpen < 0.25) {
        _blinkCount++;
        debugPrint('LivenessScreen: blink #$_blinkCount detected');
        if (mounted) setState(() {}); // update blink counter in UI

        if (_blinkCount >= _blinkThreshold) {
          _onBlinkSuccess();
          return;
        }
      }
    }

    _prevLeft = leftOpen;
    _prevRight = rightOpen;
  }

  void _onBlinkSuccess() {
    _detectionTimer?.cancel();
    _countdownTimer?.cancel();
    _setState(_LivenessState.success);

    Future.delayed(const Duration(milliseconds: 800), () {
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
    _detectionTimer?.cancel();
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
    _detectionTimer?.cancel();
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
          subtitle: 'Place your face clearly in the circle above.',
        );
      case _LivenessState.detectingBlink:
        return _card(
          key: const ValueKey('blink'),
          icon: Icons.visibility,
          iconColor: Colors.blueAccent,
          bgColor: Colors.blue.withOpacity(0.12),
          title: 'Blink Your Eyes',
          subtitle: 'Blink both eyes clearly ($_blinkCount/$_blinkThreshold times).',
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
