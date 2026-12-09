import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'ar_3d_scene_controller.dart';
import 'ar_camera_view.dart';
import 'ar_mr_renderer_web.dart';

Widget buildPlatformCameraView({
  ValueChanged<ArCameraStatus>? onStatusChanged,
  ArFrameCallback? onFrame,
  Size? viewportSize,
  Ar3dSceneController? scene3dController,
}) {
  return _WebCameraView(
    onStatusChanged: onStatusChanged,
    onFrame: onFrame,
    viewportSize: viewportSize,
    scene3dController: scene3dController,
  );
}

class _WebCameraView extends StatefulWidget {
  const _WebCameraView({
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
  State<_WebCameraView> createState() => _WebCameraViewState();
}

class _WebCameraViewState extends State<_WebCameraView> {
  static int _nextViewId = 0;

  late final String _viewType;
  web.HTMLVideoElement? _video;
  web.HTMLCanvasElement? _glCanvas;
  ArMrRendererWeb? _renderer3d;
  int _glPixelW = 0;
  int _glPixelH = 0;
  web.MediaStream? _stream;
  web.HTMLCanvasElement? _canvas;
  web.CanvasRenderingContext2D? _ctx;
  int _canvasW = 0;
  int _canvasH = 0;
  Timer? _frameTimer;
  int? _vfcHandle;
  JSFunction? _vfcCallback;
  int _lastFrameMs = 0;
  int _minIntervalMs = 30;
  bool _processingFrame = false;
  ArCameraStatus _status = ArCameraStatus.loading;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _viewType = 'nexus-ar-camera-${_nextViewId++}';

    final container = web.HTMLDivElement();
    container.style
      ..position = 'relative'
      ..width = '100%'
      ..height = '100%'
      ..overflow = 'hidden'
      ..pointerEvents = 'none';

    final video = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', 'true')
      ..setAttribute('webkit-playsinline', 'true');
    video.style
      ..position = 'absolute'
      ..top = '0'
      ..left = '0'
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'cover'
      ..pointerEvents = 'none';
    _video = video;
    container.appendChild(video);

    if (widget.scene3dController != null) {
      final glCanvas = web.HTMLCanvasElement();
      glCanvas.style
        ..position = 'absolute'
        ..top = '0'
        ..left = '0'
        ..width = '100%'
        ..height = '100%'
        ..pointerEvents = 'none';
      _glCanvas = glCanvas;
      container.appendChild(glCanvas);
      _initWebGl3d(glCanvas);
    }

    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => container,
    );
    unawaited(_startCamera());
  }

  void _initWebGl3d(web.HTMLCanvasElement canvas) {
    try {
      final glOpts = JSObject()
        ..setProperty('alpha'.toJS, true.toJS)
        ..setProperty('antialias'.toJS, true.toJS)
        ..setProperty('premultipliedAlpha'.toJS, true.toJS)
        ..setProperty('powerPreference'.toJS, 'high-performance'.toJS);
      final glAny = (canvas as JSObject).callMethod<JSAny?>(
        'getContext'.toJS,
        'webgl'.toJS,
        glOpts,
      );
      if (glAny == null || glAny.isUndefinedOrNull || !glAny.isA<JSObject>()) {
        return;
      }
      final renderer = ArMrRendererWeb(glAny as web.WebGLRenderingContext);
      if (!renderer.initialize()) {
        renderer.dispose();
        return;
      }
      _renderer3d = renderer;
      widget.scene3dController?.attachRenderer(_render3dOverlay);
    } catch (_) {
      // WebGL 非対応環境では 2D フォールバック描画を使用
    }
  }

  void _render3dOverlay() {
    if (_disposed) return;
    final renderer = _renderer3d;
    final canvas = _glCanvas;
    final ctrl = widget.scene3dController;
    if (renderer == null || canvas == null || ctrl == null) return;

    final vp = widget.viewportSize;
    final cssW = (vp != null && vp.width > 1)
        ? vp.width
        : math.max(1.0, canvas.clientWidth.toDouble());
    final cssH = (vp != null && vp.height > 1)
        ? vp.height
        : math.max(1.0, canvas.clientHeight.toDouble());
    final dpr = web.window.devicePixelRatio.toDouble().clamp(1.0, 2.0);
    final pxW = math.max(1, (cssW * dpr).round());
    final pxH = math.max(1, (cssH * dpr).round());

    if (_glPixelW != pxW || _glPixelH != pxH) {
      canvas
        ..width = pxW
        ..height = pxH;
      _glPixelW = pxW;
      _glPixelH = pxH;
    }

    renderer.clearTransparent(pxW, pxH);
    final mats = ctrl.matrices;
    final core = ctrl.core;
    if (!ctrl.visible || mats == null || core == null) return;

    renderer.renderHandheld(
      vpX: 0,
      vpY: 0,
      vpWidth: pxW,
      vpHeight: pxH,
      viewMatrix: mats.viewMatrix,
      projectionMatrix: mats.projectionMatrix,
      boardMatrix: mats.boardMatrix,
      core: core,
      isPlacing: false,
      showBoardFrame: ctrl.showBoardFrame,
    );
  }

  @override
  void didUpdateWidget(covariant _WebCameraView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scene3dController != widget.scene3dController) {
      oldWidget.scene3dController?.detachRenderer();
      if (_renderer3d != null) {
        widget.scene3dController?.attachRenderer(_render3dOverlay);
      }
    }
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
          if (!_processingFrame && ms - _lastFrameMs >= _minIntervalMs) {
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
    _frameTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final ms = DateTime.now().millisecondsSinceEpoch;
      if (!_processingFrame && ms - _lastFrameMs >= _minIntervalMs) {
        _lastFrameMs = ms;
        _captureFrame();
      }
    });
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
      // willReadFrequently: true で iOS Safari の毎フレーム GPU リードバック停滞を防ぐ
      final opts = JSObject()..setProperty('willReadFrequently'.toJS, true.toJS);
      final ctxAny = (_canvas! as JSObject).callMethod<JSAny?>(
        'getContext'.toJS,
        '2d'.toJS,
        opts,
      );
      _ctx = ctxAny as web.CanvasRenderingContext2D?;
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

    _processingFrame = true;
    final swStart = DateTime.now().millisecondsSinceEpoch;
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
    } finally {
      final elapsed = DateTime.now().millisecondsSinceEpoch - swStart;
      // 処理負荷に応じてフレーム間隔を自動調整し UI スレッドの詰まりを防ぐ
      _minIntervalMs = elapsed > 20 ? math.min(66, elapsed * 2) : 30;
      _processingFrame = false;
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
    widget.scene3dController?.detachRenderer();
    _renderer3d?.dispose();
    _renderer3d = null;
    _glCanvas = null;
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
