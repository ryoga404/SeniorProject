import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'ar_camera_view.dart';

Widget buildPlatformCameraView({
  ValueChanged<ArCameraStatus>? onStatusChanged,
  ArFrameCallback? onFrame,
  Size? viewportSize,
}) {
  return _WebCameraView(
    onStatusChanged: onStatusChanged,
    onFrame: onFrame,
    viewportSize: viewportSize,
  );
}

class _WebCameraView extends StatefulWidget {
  const _WebCameraView({
    this.onStatusChanged,
    this.onFrame,
    this.viewportSize,
  });

  final ValueChanged<ArCameraStatus>? onStatusChanged;
  final ArFrameCallback? onFrame;
  final Size? viewportSize;

  @override
  State<_WebCameraView> createState() => _WebCameraViewState();
}

class _WebCameraViewState extends State<_WebCameraView> {
  static const int _sampleW = 80;
  static const int _sampleH = 60;
  static int _nextViewId = 0;

  late final String _viewType;
  web.HTMLVideoElement? _video;
  web.MediaStream? _stream;
  web.HTMLCanvasElement? _canvas;
  web.CanvasRenderingContext2D? _ctx;
  Timer? _frameTimer;
  ArCameraStatus _status = ArCameraStatus.loading;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _viewType = 'nexus-ar-camera-${_nextViewId++}';

    final video = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', 'true')
      ..setAttribute('webkit-playsinline', 'true');
    video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'cover'
      ..pointerEvents = 'none';
    _video = video;

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => video,
    );
    unawaited(_startCamera());
  }

  Future<void> _startCamera() async {
    try {
      final nav = web.window.navigator;
      final mediaDevicesObj = (nav as JSObject).getProperty('mediaDevices'.toJS);
      if (mediaDevicesObj == null || mediaDevicesObj.isUndefinedOrNull) {
        _setStatus(ArCameraStatus.unavailable);
        return;
      }

      final facingMode = JSObject()
        ..setProperty('ideal'.toJS, 'environment'.toJS);
      final videoConstraints = JSObject()
        ..setProperty('facingMode'.toJS, facingMode);
      final constraints = web.MediaStreamConstraints(
        video: videoConstraints,
        audio: false.toJS,
      );

      final stream = await nav.mediaDevices.getUserMedia(constraints).toDart;
      if (_disposed) {
        _stopStream(stream);
        return;
      }

      _stream = stream;
      final video = _video;
      if (video == null) {
        _stopStream(stream);
        return;
      }
      video.srcObject = stream;
      await video.play().toDart;
      if (_disposed) {
        _stopStream(stream);
        return;
      }
      _setStatus(ArCameraStatus.active);
      _startFrameLoop();
    } catch (_) {
      _setStatus(ArCameraStatus.unavailable);
    }
  }

  void _startFrameLoop() {
    if (widget.onFrame == null) return;
    _canvas ??= web.HTMLCanvasElement()
      ..width = _sampleW
      ..height = _sampleH;
    _ctx ??= _canvas!.getContext('2d') as web.CanvasRenderingContext2D?;
    if (_ctx == null) return;

    _frameTimer?.cancel();
    _frameTimer = Timer.periodic(
      const Duration(milliseconds: 45),
      (_) => _captureFrame(),
    );
  }

  void _captureFrame() {
    final cb = widget.onFrame;
    final video = _video;
    final ctx = _ctx;
    if (_disposed || cb == null || video == null || ctx == null) return;

    final vw = video.videoWidth.toDouble();
    final vh = video.videoHeight.toDouble();
    if (vw <= 0 || vh <= 0) return;

    // object-fit: cover のトリミング領域に合わせてサンプリングする
    final vp = widget.viewportSize;
    var sx = 0.0;
    var sy = 0.0;
    var sw = vw;
    var sh = vh;
    if (vp != null && vp.width > 0 && vp.height > 0) {
      final viewAspect = vp.width / vp.height;
      final videoAspect = vw / vh;
      if (videoAspect > viewAspect) {
        sw = vh * viewAspect;
        sx = (vw - sw) * 0.5;
      } else {
        sh = vw / viewAspect;
        sy = (vh - sh) * 0.5;
      }
    }

    try {
      ctx.drawImage(video, sx, sy, sw, sh, 0, 0, _sampleW, _sampleH);
      final rgba = ctx.getImageData(0, 0, _sampleW, _sampleH).data.toDart;
      final luma = Uint8List(_sampleW * _sampleH);
      for (var i = 0, p = 0; i < luma.length; i++, p += 4) {
        luma[i] = (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8;
      }
      cb(luma, _sampleW, _sampleH);
    } catch (_) {
      // ビデオ初期化直後の一時エラーは無視
    }
  }

  void _setStatus(ArCameraStatus status) {
    if (!mounted || _disposed) return;
    setState(() => _status = status);
    widget.onStatusChanged?.call(status);
  }

  void _stopStream(web.MediaStream? stream) {
    if (stream == null) return;
    final tracks = stream.getTracks().toDart;
    for (final track in tracks) {
      track.stop();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _frameTimer?.cancel();
    _frameTimer = null;
    _stopStream(_stream);
    _stream = null;
    _video?.srcObject = null;
    _video = null;
    _ctx = null;
    _canvas = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_status == ArCameraStatus.unavailable) {
      return const ArFallbackBackdrop();
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const ArFallbackBackdrop(),
        IgnorePointer(child: HtmlElementView(viewType: _viewType)),
      ],
    );
  }
}
