import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'ar_3d_scene_controller.dart';
import 'ar_camera_view_stub.dart'
    if (dart.library.js_interop) 'ar_camera_view_web.dart'
    if (dart.library.io) 'ar_camera_view_io.dart'
    as impl;

/// リアカメラ背景の状態。
enum ArCameraStatus { loading, active, unavailable }

/// トラッキング用フレーム通知コールバック。
typedef ArFrameCallback = void Function(Uint8List luma, int width, int height);

/// ビューポートの縦横比に合わせた正方ピクセル換算のサンプリング解像度を返す。
({int width, int height}) arSampleDimensions(Size? viewport) {
  if (viewport == null || viewport.width <= 0 || viewport.height <= 0) {
    return (width: 108, height: 144);
  }
  if (viewport.height >= viewport.width) {
    final h = (108 * viewport.height / viewport.width).round().clamp(108, 162);
    return (width: 108, height: h);
  }
  final w = (108 * viewport.width / viewport.height).round().clamp(108, 162);
  return (width: w, height: 108);
}

/// カメラが使えない・拒否されたときの AR グリッド背景。
class ArFallbackBackdrop extends StatelessWidget {
  const ArFallbackBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _FallbackGridPainter(),
      child: const SizedBox.expand(),
    );
  }
}

class _FallbackGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF0D1424), Color(0xFF152238), Color(0xFF101926)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    final gridPaint = Paint()
      ..color = const Color(0x2264B5F6)
      ..strokeWidth = 1;
    const step = 44.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// AR 表示用の全画面リアカメラ背景。
class ArCameraView extends StatelessWidget {
  const ArCameraView({
    super.key,
    this.onStatusChanged,
    this.onFrame,
    this.viewportSize,
    this.scene3dController,
  });

  final ValueChanged<ArCameraStatus>? onStatusChanged;
  final ArFrameCallback? onFrame;
  final Size? viewportSize;
  final Ar3dSceneController? scene3dController;

  @override
  Widget build(BuildContext context) {
    return impl.buildPlatformCameraView(
      onStatusChanged: onStatusChanged,
      onFrame: onFrame,
      viewportSize: viewportSize,
      scene3dController: scene3dController,
    );
  }
}
