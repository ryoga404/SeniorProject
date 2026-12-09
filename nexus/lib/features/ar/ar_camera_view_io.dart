import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MissingPluginException, PlatformException;

import 'ar_3d_scene_controller.dart';
import 'ar_camera_view.dart';

Widget buildPlatformCameraView({
  ValueChanged<ArCameraStatus>? onStatusChanged,
  ArFrameCallback? onFrame,
  Size? viewportSize,
  Ar3dSceneController? scene3dController,
}) {
  return _IoCameraView(
    onStatusChanged: onStatusChanged,
    onFrame: onFrame,
    viewportSize: viewportSize,
  );
}

class _IoCameraView extends StatefulWidget {
  const _IoCameraView({
    this.onStatusChanged,
    this.onFrame,
    this.viewportSize,
  });

  final ValueChanged<ArCameraStatus>? onStatusChanged;
  final ArFrameCallback? onFrame;
  final Size? viewportSize;

  @override
  State<_IoCameraView> createState() => _IoCameraViewState();
}

class _IoCameraViewState extends State<_IoCameraView> {

  CameraController? _controller;
  ArCameraStatus _status = ArCameraStatus.loading;
  bool _disposed = false;
  bool _streaming = false;
  int _lastSampleMs = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_initCamera());
  }

  Future<void> _initCamera() async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      _setStatus(ArCameraStatus.unavailable);
      return;
    }

    try {
      final cameras = await availableCameras();
      if (_disposed || cameras.isEmpty) {
        _setStatus(ArCameraStatus.unavailable);
        return;
      }

      final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        backCamera,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (_disposed) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      _setStatus(ArCameraStatus.active);

      if (widget.onFrame != null) {
        await _startStream(controller);
      }
    } on MissingPluginException {
      _setStatus(ArCameraStatus.unavailable);
    } on CameraException {
      _setStatus(ArCameraStatus.unavailable);
    } on PlatformException {
      _setStatus(ArCameraStatus.unavailable);
    } catch (_) {
      _setStatus(ArCameraStatus.unavailable);
    }
  }

  Future<void> _startStream(CameraController controller) async {
    try {
      _streaming = true;
      await controller.startImageStream(_handleCameraImage);
    } catch (_) {
      _streaming = false;
    }
  }

  void _handleCameraImage(CameraImage image) {
    final cb = widget.onFrame;
    if (cb == null || _disposed || image.planes.isEmpty) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastSampleMs < 33) return;
    _lastSampleMs = nowMs;

    final plane = image.planes.first;
    final bytes = plane.bytes;
    final srcW = image.width;
    final srcH = image.height;
    if (srcW <= 0 || srcH <= 0) return;

    final bpp = plane.bytesPerPixel ?? 1;
    final stride = plane.bytesPerRow;
    final orientation = _controller?.description.sensorOrientation ?? 0;

    final dims = arSampleDimensions(widget.viewportSize);
    final sampleW = dims.width;
    final sampleH = dims.height;
    final luma = Uint8List(sampleW * sampleH);
    for (var dy = 0; dy < sampleH; dy++) {
      final vNorm = (dy + 0.5) / sampleH;
      for (var dx = 0; dx < sampleW; dx++) {
        final uNorm = (dx + 0.5) / sampleW;
        final (su, sv) = switch (orientation) {
          90 => (vNorm, 1.0 - uNorm),
          180 => (1.0 - uNorm, 1.0 - vNorm),
          270 => (1.0 - vNorm, uNorm),
          _ => (uNorm, vNorm),
        };
        final sx = (su * srcW).floor().clamp(0, srcW - 1);
        final sy = (sv * srcH).floor().clamp(0, srcH - 1);
        final idx = sy * stride + sx * bpp;
        if (idx >= 0 && idx + bpp - 1 < bytes.length) {
          if (bpp >= 3) {
            // BGRA8888 (iOS)
            final b = bytes[idx];
            final g = bytes[idx + 1];
            final r = bytes[idx + 2];
            luma[dy * sampleW + dx] = (r * 77 + g * 150 + b * 29) >> 8;
          } else {
            // YUV420 Y-plane (Android)
            luma[dy * sampleW + dx] = bytes[idx];
          }
        }
      }
    }

    cb(luma, sampleW, sampleH);
  }

  void _setStatus(ArCameraStatus status) {
    if (!mounted || _disposed) return;
    setState(() => _status = status);
    widget.onStatusChanged?.call(status);
  }

  @override
  void dispose() {
    _disposed = true;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(_disposeController(controller));
    }
    super.dispose();
  }

  Future<void> _disposeController(CameraController controller) async {
    if (_streaming && controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
    await controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_status != ArCameraStatus.active ||
        controller == null ||
        !controller.value.isInitialized) {
      return const ArFallbackBackdrop();
    }

    final previewSize = controller.value.previewSize;
    final width = previewSize?.height ?? 720;
    final height = previewSize?.width ?? 1280;

    return IgnorePointer(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: width,
            height: height,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}
