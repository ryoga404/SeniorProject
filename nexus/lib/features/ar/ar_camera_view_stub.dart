import 'package:flutter/material.dart';

import 'ar_3d_scene_controller.dart';
import 'ar_camera_view.dart';

Widget buildPlatformCameraView({
  ValueChanged<ArCameraStatus>? onStatusChanged,
  ArFrameCallback? onFrame,
  Size? viewportSize,
  Ar3dSceneController? scene3dController,
}) {
  return _StubCameraView(onStatusChanged: onStatusChanged);
}

class _StubCameraView extends StatefulWidget {
  const _StubCameraView({this.onStatusChanged});

  final ValueChanged<ArCameraStatus>? onStatusChanged;

  @override
  State<_StubCameraView> createState() => _StubCameraViewState();
}

class _StubCameraViewState extends State<_StubCameraView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onStatusChanged?.call(ArCameraStatus.unavailable);
      }
    });
  }

  @override
  Widget build(BuildContext context) => const ArFallbackBackdrop();
}
