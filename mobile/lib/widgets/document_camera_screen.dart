import 'dart:io';
import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

/// Standard ISO/IEC 7810 ID-1 card aspect ratio (85.60 mm x 53.98 mm ≈ 1.586:1)
/// matching Aadhaar Card, PAN Card, Driving License, Voter ID, and Smart RC.
const double kIdCardAspectRatio = 85.60 / 53.98;

/// Crops & downscales any captured/picked image file to the exact [aspectRatio]
/// (default [kIdCardAspectRatio] 1.586:1) at 1110x700px so it stays sharp and
/// safely under upload size limits (< 2MB).
Future<String> cropDocumentToCardRatio(
  String sourcePath, {
  double aspectRatio = kIdCardAspectRatio,
}) async {
  ui.Codec? codec;
  ui.Image? src;
  ui.Picture? picture;
  ui.Image? outImg;
  try {
    final bytes = await File(sourcePath).readAsBytes();
    codec = await ui.instantiateImageCodec(bytes, targetWidth: 1280);
    final frame = await codec.getNextFrame();
    src = frame.image;

    final srcW = src.width.toDouble();
    final srcH = src.height.toDouble();
    double cropW = srcW;
    double cropH = srcH;
    if (srcW / srcH > aspectRatio) {
      cropW = srcH * aspectRatio;
    } else {
      cropH = srcW / aspectRatio;
    }
    final left = (srcW - cropW) / 2.0;
    final top = (srcH - cropH) / 2.0;

    const outW = 1110;
    final outH = (outW / aspectRatio).round();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(left, top, cropW, cropH),
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    picture = recorder.endRecording();
    outImg = await picture.toImage(outW, outH);
    final byteData = await outImg.toByteData(format: ui.ImageByteFormat.png);

    if (byteData != null) {
      final outFile = File(
        '${Directory.systemTemp.path}/kyc_doc_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await outFile.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
      return outFile.path;
    }
  } catch (_) {
    // Fallback cleanly to source image path.
  } finally {
    outImg?.dispose();
    picture?.dispose();
    src?.dispose();
    codec?.dispose();
  }
  return sourcePath;
}

/// In-app camera screen locked with an ID-card frame (1.586:1 ISO ID-1 aspect
/// ratio) for Aadhaar Card, PAN Card, Driving License, Voter ID, and RC photos.
class DocumentCameraScreen extends StatefulWidget {
  final String documentTitle;
  final double aspectRatio;

  const DocumentCameraScreen({
    super.key,
    this.documentTitle = 'KYC Document',
    this.aspectRatio = kIdCardAspectRatio,
  });

  static Future<String?> capture(
    BuildContext context, {
    required String documentTitle,
    double aspectRatio = kIdCardAspectRatio,
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DocumentCameraScreen(
          documentTitle: documentTitle,
          aspectRatio: aspectRatio,
        ),
      ),
    );
  }

  @override
  State<DocumentCameraScreen> createState() => _DocumentCameraScreenState();
}

class _DocumentCameraScreenState extends State<DocumentCameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIdx = 0;
  bool _initializing = true;
  bool _capturing = false;
  FlashMode _flashMode = FlashMode.off;
  String? _error;
  String? _capturedPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeController();
    super.dispose();
  }

  Future<void> _disposeController() async {
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_initializing || _capturing || _capturedPath != null) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _disposeController();
    } else if (state == AppLifecycleState.resumed &&
        _controller == null &&
        _cameras.isNotEmpty) {
      _startController(_cameras[_cameraIdx]);
    }
  }

  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    try {
      final perm = await Permission.camera.request();
      if (!mounted) return;
      if (!perm.isGranted) {
        setState(() {
          _initializing = false;
          _error = 'Camera permission is required to capture ${widget.documentTitle}.';
        });
        return;
      }

      final cams = await availableCameras();
      if (!mounted) return;
      if (cams.isEmpty) {
        setState(() {
          _initializing = false;
          _error = 'No camera available on this device.';
        });
        return;
      }
      _cameras = cams;
      final backIdx =
          cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _cameraIdx = backIdx >= 0 ? backIdx : 0;
      await _startController(_cameras[_cameraIdx]);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = 'Could not open camera. Please check camera permission.';
      });
    }
  }

  Future<void> _startController(CameraDescription cam) async {
    await _disposeController();
    final ctrl = CameraController(
      cam,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    _controller = ctrl;
    try {
      await ctrl.initialize();
      try {
        await ctrl.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      try {
        await ctrl.setFlashMode(_flashMode);
      } catch (_) {}
      if (mounted) {
        setState(() {
          _initializing = false;
          _error = null;
        });
      }
    } catch (_) {
      await _disposeController();
      if (mounted) {
        setState(() {
          _initializing = false;
          _error = 'Camera could not start. Tap Retry or use System Camera.';
        });
      }
    }
  }

  Future<void> _cycleFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final next = _flashMode == FlashMode.off
        ? FlashMode.auto
        : _flashMode == FlashMode.auto
            ? FlashMode.always
            : FlashMode.off;
    try {
      await ctrl.setFlashMode(next);
      if (mounted) setState(() => _flashMode = next);
    } catch (_) {}
  }

  Future<void> _capture() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _capturing) return;
    setState(() => _capturing = true);
    try {
      final raw = await ctrl.takePicture();
      final croppedPath = await cropDocumentToCardRatio(
        raw.path,
        aspectRatio: widget.aspectRatio,
      );
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _capturedPath = croppedPath;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _capturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Capture failed. Please try again.')),
      );
    }
  }

  Future<void> _fallbackSystemCamera() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1400,
      imageQuality: 85,
    );
    if (!mounted || f == null) return;
    final croppedPath = await cropDocumentToCardRatio(
      f.path,
      aspectRatio: widget.aspectRatio,
    );
    if (!mounted) return;
    setState(() => _capturedPath = croppedPath);
  }

  void _retake() {
    setState(() => _capturedPath = null);
    if (_controller == null && _cameras.isNotEmpty) {
      _startController(_cameras[_cameraIdx]);
    }
  }

  Future<void> _confirmUsePhoto() async {
    final path = _capturedPath;
    if (path == null) return;
    await _disposeController();
    if (mounted) Navigator.of(context).pop(path);
  }

  IconData get _flashIcon {
    switch (_flashMode) {
      case FlashMode.always:
        return Icons.flash_on_rounded;
      case FlashMode.auto:
        return Icons.flash_auto_rounded;
      default:
        return Icons.flash_off_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final reviewing = _capturedPath != null;

    return PopScope(
      canPop: !reviewing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && reviewing) _retake();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () {
                        if (reviewing) {
                          _retake();
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                      icon: Icon(
                        reviewing
                            ? Icons.arrow_back_ios_new_rounded
                            : Icons.close_rounded,
                        color: Colors.white,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            reviewing
                                ? 'Review ${widget.documentTitle}'
                                : 'Capture ${widget.documentTitle}',
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'ID Card Frame (${widget.aspectRatio.toStringAsFixed(2)}:1)',
                            style: const TextStyle(
                              color: Color(0xFF93C5FD),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!reviewing)
                      IconButton(
                        onPressed: _cycleFlash,
                        icon: Icon(_flashIcon, color: Colors.white),
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: reviewing
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: AspectRatio(
                              aspectRatio: widget.aspectRatio,
                              child: Image.file(
                                File(_capturedPath!),
                                fit: BoxFit.cover,
                              ),
                            ),
                          )
                        : _buildLiveFrame(ctrl),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
                child: reviewing ? _buildReviewBar() : _buildCaptureBar(ctrl),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveFrame(CameraController? ctrl) {
    if (_initializing) {
      return const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: Colors.white),
          SizedBox(height: 12),
          Text('Opening ID camera...', style: TextStyle(color: Colors.white70)),
        ],
      );
    }

    if (_error != null || ctrl == null || !ctrl.value.isInitialized) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_off_outlined,
              color: Colors.white54, size: 46),
          const SizedBox(height: 12),
          Text(
            _error ?? 'Camera unavailable',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: _initCamera,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white54),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
              ElevatedButton.icon(
                onPressed: _fallbackSystemCamera,
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                label: const Text('System Camera'),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: widget.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: ctrl.value.previewSize?.height ?? 720,
                    height: ctrl.value.previewSize?.width ?? 1280,
                    child: CameraPreview(ctrl),
                  ),
                ),
                CustomPaint(painter: _IdFrameGuidePainter()),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Fit ${widget.documentTitle} inside the frame',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildCaptureBar(CameraController? ctrl) {
    final ready = ctrl != null && ctrl.value.isInitialized && !_initializing;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        GestureDetector(
          onTap: (ready && !_capturing) ? _capture : null,
          child: Container(
            width: 72,
            height: 72,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: ready ? Colors.white : Colors.white30,
                width: 4,
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _capturing
                    ? Colors.white54
                    : (ready ? Colors.white : Colors.white24),
              ),
              child: _capturing
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.black,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReviewBar() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _retake,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white54),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retake'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            onPressed: _confirmUsePhoto,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF22C55E),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text(
              'Use Photo',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}

class _IdFrameGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final cornerPaint = Paint()
      ..color = const Color(0xFF60A5FA)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    final rect = Rect.fromLTWH(2, 2, size.width - 4, size.height - 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(12)),
      borderPaint,
    );

    const len = 24.0;
    // Top-left
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(len, 0), cornerPaint);
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(0, len), cornerPaint);
    // Top-right
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(-len, 0), cornerPaint);
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(0, len), cornerPaint);
    // Bottom-left
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(len, 0), cornerPaint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(0, -len), cornerPaint);
    // Bottom-right
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(-len, 0), cornerPaint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(0, -len), cornerPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
