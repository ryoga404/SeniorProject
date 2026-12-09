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
  static int _nextViewId = 0;

  late final String _viewType;
  web.HTMLVideoElement? _video;
  web.MediaStream? _stream;
  web.HTMLCanvasElement? _canvas;
  web.CanvasRenderingContext2D? _ctx;
  int _canvasW = 0;
  int _canvasH = 0;
  Timer? _frameTimer;
  int? _vfcHandle;
  JSFunction? _vfcCallback;
  int _lastFrameMs = 0;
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
      final widthPref = JSObject()..setProperty('ideal'.toJS, 1280.toJS);
      final heightPref = JSObject()..setProperty('ideal'.toJS, 720.toJS);
      final videoConstraints = JSObject()
        ..setProperty('facingMode'.toJS, facingMode)
        ..setProperty('width'.toJS, widthPref)
        ..setProperty('height'.toJS, heightPref);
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
    _ensureCanvas(arSampleDimensions(widget.viewportSize));
    if (_ctx == null) return;

    final video = _video;
    if (video != null) {
      final videoObj = video as JSObject;
      final rvf = videoObj.getProperty('requestVideoFrameCallback'.toJS);
      if (rvf != null && rvf.isA<JSFunction>()) {
        _vfcCallback = ((JSAny? now, JSAny? metadata) {
          if (_disposed) return;
          final ms = DateTime.now().millisecondsSinceEpoch;
          if (ms - _lastFrameMs >= 28) {
            _lastFrameMs = ms;
            _captureFrame();
          }
          _scheduleVideoFrameCallback();
        }).toJS;
        _scheduleVideoFrameCallback();
        return;
      }
    }

    _frameTimer?.cancel();
    _frameTimer = Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => _captureFrame(),
    );
  }

  void _scheduleVideoFrameCallback() {
    final video = _video;
    final cb = _vfcCallback;
    if (_disposed || video == null || cb == null) return;
    final handle = (video as JSObject).callMethod<JSNumber>(
      'requestVideoFrameCallback'.toJS,
      cb,
    );
    _vfcHandle = handle.toDartInt;
  }

  void _ensureCanvas(({int width, int height}) dims) {
    if (_canvas == null) {
      _canvas = web.HTMLCanvasElement()
        ..width = dims.width
        ..height = dims.height;
      _ctx = _canvas!.getContext('2d') as web.CanvasRenderingContext2D?;
      _canvasW = dims.width;
      _canvasH = dims.height;
    } else if (_canvasW != dims.width || _canvasH != dims.height) {
      _canvas!
        ..width = dims.width
        ..height = dims.height;
      _canvasW = dims.width;
      _canvasH = dims.height;
    }
  }

  void _captureFrame() {
    final cb = widget.onFrame;
    final video = _video;
    if (_disposed || cb == null || video == null) return;

    final dims = arSampleDimensions(widget.viewportSize);
    _ensureCanvas(dims);
    final ctx = _ctx;
    if (ctx == null) return;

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
      ctx.drawImage(video, sx, sy, sw, sh, 0, 0, dims.width, dims.height);
      final rgba = ctx
          .getImageData(0, 0, dims.width, dims.height)
          .data
          .toDart;
      final luma = Uint8List(dims.width * dims.height);
      for (var i = 0, p = 0; i < luma.length; i++, p += 4) {
        luma[i] = (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8;
      }
      cb(luma, dims.width, dims.height);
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
    if (_vfcHandle != null && _video != null) {
      try {
        final cancelFn = (_video! as JSObject).getProperty(
          'cancelVideoFrameCallback'.toJS,
        );
        if (cancelFn != null && cancelFn.isA<JSFunction>()) {
          (_video! as JSObject).callMethod<JSAny?>(
            'cancelVideoFrameCallback'.toJS,
            _vfcHandle!.toJS,
          );
        }
      } catch (_) {}
    }
    _vfcHandle = null;
    _vfcCallback = null;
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
