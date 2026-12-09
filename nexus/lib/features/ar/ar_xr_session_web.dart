import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui' show VoidCallback;

import 'package:web/web.dart' as web;

import 'ar_core.dart';
import 'ar_mr_engine.dart';
import 'ar_mr_renderer_web.dart';
import 'ar_spatial.dart';
import 'ar_xr_session.dart';

class _WebArXrSession implements ArXrSession {
  JSObject? _session;
  JSObject? _gl;
  JSObject? _xrLayer;
  JSObject? _localSpace;
  JSObject? _hitTestSource;
  JSObject? _lastHitResult;
  JSObject? _anchor;
  Float32List? _lastHitMatrix;
  Float32List? _lockedMatrix;

  ArCore? _core;
  ArMrRendererWeb? _renderer;
  bool _showBoardFrame = true;

  JSFunction? _beforeSelectListener;
  JSFunction? _endListener;
  JSFunction? _rafCallback;
  void Function(ArXrFrameData)? _onFrame;
  VoidCallback? _onEnded;

  String? _savedHtmlBg;
  String? _savedBodyBg;
  bool _running = false;
  bool _locked = false;

  @override
  bool get hasNativeXrApi => _getXrObject() != null;

  @override
  bool get isRunning => _running;

  @override
  bool get renders3dScene => _running && _renderer != null;

  @override
  void bindCore(ArCore core) {
    _core = core;
  }

  @override
  void setShowBoardFrame(bool show) {
    _showBoardFrame = show;
  }

  JSObject? _getXrObject() {
    final nav = web.window.navigator as JSObject;
    final xr = nav.getProperty('xr'.toJS);
    if (xr == null || xr.isUndefinedOrNull || !xr.isA<JSObject>()) {
      return null;
    }
    return xr as JSObject;
  }

  @override
  Future<bool> isSupported() async {
    try {
      final xr = _getXrObject();
      if (xr == null) return false;
      final promise = xr.callMethod<JSPromise<JSBoolean>>(
        'isSessionSupported'.toJS,
        'immersive-ar'.toJS,
      );
      return (await promise.toDart).toDart;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> start(
    void Function(ArXrFrameData frame) onFrame, {
    VoidCallback? onEnded,
  }) async {
    await end();
    final xr = _getXrObject();
    final body = web.document.body;
    if (xr == null || body == null) return false;

    try {
      final domOverlay = JSObject()..setProperty('root'.toJS, body);
      final init = JSObject()
        ..setProperty('requiredFeatures'.toJS, ['hit-test'].jsify())
        ..setProperty(
          'optionalFeatures'.toJS,
          ['dom-overlay', 'anchors'].jsify(),
        )
        ..setProperty('domOverlay'.toJS, domOverlay);

      final sessionPromise = xr.callMethod<JSPromise<JSObject>>(
        'requestSession'.toJS,
        'immersive-ar'.toJS,
        init,
      );
      final session = await sessionPromise.toDart;

      // Flutter UI をカメラ映像上へ透過重畳するため dom-overlay が有効な環境のみ採用する
      final overlayState = session.getProperty('domOverlayState'.toJS);
      if (overlayState == null || overlayState.isUndefinedOrNull) {
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
        return false;
      }

      final canvas = web.HTMLCanvasElement()
        ..width = 1
        ..height = 1;
      final glOpts = JSObject()
        ..setProperty('xrCompatible'.toJS, true.toJS)
        ..setProperty('alpha'.toJS, true.toJS)
        ..setProperty('antialias'.toJS, true.toJS);
      final glAny = (canvas as JSObject).callMethod<JSAny?>(
        'getContext'.toJS,
        'webgl'.toJS,
        glOpts,
      );
      if (glAny == null || glAny.isUndefinedOrNull || !glAny.isA<JSObject>()) {
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
        return false;
      }
      final gl = glAny as JSObject;
      final makeCompat = gl.getProperty('makeXRCompatible'.toJS);
      if (makeCompat != null && makeCompat.isA<JSFunction>()) {
        await gl.callMethod<JSPromise<JSAny?>>('makeXRCompatible'.toJS).toDart;
      }

      final renderer = ArMrRendererWeb(gl as web.WebGLRenderingContext);
      final rendererReady = renderer.initialize();

      final layerCtor = globalContext.getProperty('XRWebGLLayer'.toJS);
      if (layerCtor == null || !layerCtor.isA<JSFunction>()) {
        renderer.dispose();
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
        return false;
      }
      final xrLayer = (layerCtor as JSFunction).callAsConstructor<JSObject>(
        session,
        gl,
      );
      final renderState = JSObject()
        ..setProperty('baseLayer'.toJS, xrLayer)
        ..setProperty('depthNear'.toJS, 0.04.toJS)
        ..setProperty('depthFar'.toJS, 16.0.toJS);
      session.callMethod<JSAny?>('updateRenderState'.toJS, renderState);

      final localSpace = await session
          .callMethod<JSPromise<JSObject>>(
            'requestReferenceSpace'.toJS,
            'local'.toJS,
          )
          .toDart;
      final viewerSpace = await session
          .callMethod<JSPromise<JSObject>>(
            'requestReferenceSpace'.toJS,
            'viewer'.toJS,
          )
          .toDart;
      final hitOpts = JSObject()..setProperty('space'.toJS, viewerSpace);
      final hitTestSource = await session
          .callMethod<JSPromise<JSObject>>(
            'requestHitTestSource'.toJS,
            hitOpts,
          )
          .toDart;

      _session = session;
      _gl = gl;
      _renderer = rendererReady ? renderer : null;
      _xrLayer = xrLayer;
      _localSpace = localSpace;
      _hitTestSource = hitTestSource;
      _onFrame = onFrame;
      _onEnded = onEnded;
      _running = true;
      _locked = false;

      _applyTransparentPageStyle();

      _beforeSelectListener = ((web.Event e) => e.preventDefault()).toJS;
      body.addEventListener('beforexrselect', _beforeSelectListener);

      _endListener = ((JSAny? _) {
        _cleanupLocalState(notifyEnded: true);
      }).toJS;
      session.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'end'.toJS,
        _endListener,
      );

      _rafCallback = ((JSAny? time, JSAny? frameAny) {
        if (!_running || frameAny == null || !frameAny.isA<JSObject>()) return;
        _handleXrFrame(frameAny as JSObject);
        if (_running) {
          _session?.callMethod<JSAny?>(
            'requestAnimationFrame'.toJS,
            _rafCallback,
          );
        }
      }).toJS;

      session.callMethod<JSAny?>('requestAnimationFrame'.toJS, _rafCallback);
      return true;
    } catch (_) {
      await end();
      return false;
    }
  }

  void _handleXrFrame(JSObject frame) {
    final gl = _gl;
    final layer = _xrLayer;
    final localSpace = _localSpace;
    if (gl == null || layer == null || localSpace == null) return;

    // 透過クリアして背面の ARCore カメラ映像をそのまま表示する
    final fb = layer.getProperty('framebuffer'.toJS);
    if (_renderer != null) {
      _renderer!.beginFrame(fb);
    } else {
      gl.callMethod<JSAny?>(
        'bindFramebuffer'.toJS,
        gl.getProperty('FRAMEBUFFER'.toJS),
        fb,
      );
      gl.callMethod<JSAny?>(
        'clearColor'.toJS,
        0.toJS,
        0.toJS,
        0.toJS,
        0.toJS,
      );
      final colorBit = (gl.getProperty('COLOR_BUFFER_BIT'.toJS) as JSNumber)
          .toDartInt;
      final depthBit = (gl.getProperty('DEPTH_BUFFER_BIT'.toJS) as JSNumber)
          .toDartInt;
      gl.callMethod<JSAny?>('clear'.toJS, (colorBit | depthBit).toJS);
    }

    final viewerPoseAny = frame.callMethod<JSAny?>(
      'getViewerPose'.toJS,
      localSpace,
    );
    if (viewerPoseAny == null ||
        viewerPoseAny.isUndefinedOrNull ||
        !viewerPoseAny.isA<JSObject>()) {
      _onFrame?.call(
        ArXrFrameData(
          viewMatrix: Float32List(16),
          projectionMatrix: Float32List(16),
          hitPoseMatrix: null,
          anchorMatrix: null,
          trackingValid: false,
        ),
      );
      return;
    }

    final viewerPose = viewerPoseAny as JSObject;
    final viewerTransform =
        viewerPose.getProperty('transform'.toJS) as JSObject?;
    final viewerMat = _copyMat4(viewerTransform?.getProperty('matrix'.toJS));
    final viewerPos = viewerMat != null
        ? ArVec3(viewerMat[12], viewerMat[13], viewerMat[14])
        : const ArVec3(0, 0.5, 0);

    final viewsAny = viewerPose.getProperty('views'.toJS);
    if (viewsAny == null || !viewsAny.isA<JSArray>()) return;
    final views = (viewsAny as JSArray).toDart;
    if (views.isEmpty || !views.first.isA<JSObject>()) return;

    final view = views.first as JSObject;
    final transform = view.getProperty('transform'.toJS) as JSObject;
    final invTransform = transform.getProperty('inverse'.toJS) as JSObject;
    final viewMatrix = _copyMat4(invTransform.getProperty('matrix'.toJS));
    final projMatrix = _copyMat4(view.getProperty('projectionMatrix'.toJS));
    if (viewMatrix == null || projMatrix == null) return;

    Float32List? hitMatrix;
    Float32List? anchorMatrix;

    if (!_locked) {
      final hitSource = _hitTestSource;
      if (hitSource != null) {
        final resultsAny = frame.callMethod<JSAny?>(
          'getHitTestResults'.toJS,
          hitSource,
        );
        if (resultsAny != null && resultsAny.isA<JSArray>()) {
          final results = (resultsAny as JSArray).toDart;
          if (results.isNotEmpty && results.first.isA<JSObject>()) {
            final firstHit = results.first as JSObject;
            final poseAny = firstHit.callMethod<JSAny?>(
              'getPose'.toJS,
              localSpace,
            );
            if (poseAny != null &&
                !poseAny.isUndefinedOrNull &&
                poseAny.isA<JSObject>()) {
              final hitTransform =
                  (poseAny as JSObject).getProperty('transform'.toJS)
                      as JSObject;
              final rawHit = _copyMat4(hitTransform.getProperty('matrix'.toJS));
              if (rawHit != null) {
                // 3D ターゲットの正面が常にプレイヤーを向く水平行列へ正規化
                hitMatrix = ArMrEngine.buildLevelBoardMatrix(
                  origin: ArVec3(rawHit[12], rawHit[13], rawHit[14]),
                  viewerPos: viewerPos,
                );
                _lastHitResult = firstHit;
                _lastHitMatrix = Float32List.fromList(hitMatrix);
              }
            }
          }
        }
      }
    } else {
      final anchor = _anchor;
      if (anchor != null) {
        final anchorSpace = anchor.getProperty('anchorSpace'.toJS);
        if (anchorSpace != null && !anchorSpace.isUndefinedOrNull) {
          final poseAny = frame.callMethod<JSAny?>(
            'getPose'.toJS,
            anchorSpace,
            localSpace,
          );
          if (poseAny != null &&
              !poseAny.isUndefinedOrNull &&
              poseAny.isA<JSObject>()) {
            final t =
                (poseAny as JSObject).getProperty('transform'.toJS) as JSObject;
            final rawAnchor = _copyMat4(t.getProperty('matrix'.toJS));
            if (rawAnchor != null) {
              if (_lockedMatrix != null) {
                // ロック時のプレイヤー向きを保ったまま ARCore アンカー位置を追従
                final updated = Float32List.fromList(_lockedMatrix!);
                updated[12] = rawAnchor[12];
                updated[13] = rawAnchor[13];
                updated[14] = rawAnchor[14];
                anchorMatrix = updated;
                _lockedMatrix = updated;
              } else {
                anchorMatrix = ArMrEngine.buildLevelBoardMatrix(
                  origin: ArVec3(rawAnchor[12], rawAnchor[13], rawAnchor[14]),
                  viewerPos: viewerPos,
                );
                _lockedMatrix = Float32List.fromList(anchorMatrix);
              }
            }
          }
        }
      }
      anchorMatrix ??= _lockedMatrix;
    }

    // 3D 盤面＆ターゲットを XRWebGLLayer へ直接ハードウェア描画
    final renderer = _renderer;
    final core = _core;
    final boardMat = _locked ? anchorMatrix : hitMatrix;
    if (renderer != null && core != null && boardMat != null) {
      final vpAny = layer.callMethod<JSAny?>('getViewport'.toJS, view);
      if (vpAny != null && !vpAny.isUndefinedOrNull && vpAny.isA<JSObject>()) {
        final vp = vpAny as JSObject;
        final vpX = (vp.getProperty('x'.toJS) as JSNumber).toDartInt;
        final vpY = (vp.getProperty('y'.toJS) as JSNumber).toDartInt;
        final vpW = (vp.getProperty('width'.toJS) as JSNumber).toDartInt;
        final vpH = (vp.getProperty('height'.toJS) as JSNumber).toDartInt;
        renderer.renderHandheld(
          vpX: vpX,
          vpY: vpY,
          vpWidth: vpW,
          vpHeight: vpH,
          viewMatrix: viewMatrix,
          projectionMatrix: projMatrix,
          boardMatrix: boardMat,
          core: core,
          isPlacing: !_locked,
          showBoardFrame: !_locked || _showBoardFrame,
        );
      }
    }

    _onFrame?.call(
      ArXrFrameData(
        viewMatrix: viewMatrix,
        projectionMatrix: projMatrix,
        hitPoseMatrix: hitMatrix,
        anchorMatrix: anchorMatrix,
        trackingValid: !_locked || anchorMatrix != null,
      ),
    );
  }

  static Float32List? _copyMat4(JSAny? raw) {
    if (raw == null || raw.isUndefinedOrNull || !raw.isA<JSFloat32Array>()) {
      return null;
    }
    final list = (raw as JSFloat32Array).toDart;
    if (list.length < 16) return null;
    return Float32List.fromList(list.sublist(0, 16));
  }

  @override
  Future<bool> lockAtCurrentHit() async {
    final hitMat = _lastHitMatrix;
    if (!_running || hitMat == null) return false;
    _lockedMatrix = Float32List.fromList(hitMat);
    _locked = true;

    final hitRes = _lastHitResult;
    if (hitRes != null) {
      try {
        final createFn = hitRes.getProperty('createAnchor'.toJS);
        if (createFn != null && createFn.isA<JSFunction>()) {
          final anchor = await hitRes
              .callMethod<JSPromise<JSObject>>('createAnchor'.toJS)
              .toDart;
          _anchor = anchor;
        }
      } catch (_) {
        // anchors 機能非対応端末では _lockedMatrix を local 空間アンカーとして使用
      }
    }
    return true;
  }

  @override
  void unlockAnchor() {
    try {
      final del = _anchor?.getProperty('delete'.toJS);
      if (del != null && del.isA<JSFunction>()) {
        _anchor?.callMethod<JSAny?>('delete'.toJS);
      }
    } catch (_) {}
    _anchor = null;
    _lockedMatrix = null;
    _locked = false;
  }

  void _applyTransparentPageStyle() {
    final docEl = web.document.documentElement as web.HTMLElement?;
    final body = web.document.body;
    _savedHtmlBg = docEl?.style.backgroundColor;
    _savedBodyBg = body?.style.backgroundColor;
    docEl?.style.backgroundColor = 'transparent';
    body?.style.backgroundColor = 'transparent';
  }

  void _restorePageStyle() {
    final docEl = web.document.documentElement as web.HTMLElement?;
    final body = web.document.body;
    if (_savedHtmlBg != null) {
      docEl?.style.backgroundColor = _savedHtmlBg!;
      _savedHtmlBg = null;
    }
    if (_savedBodyBg != null) {
      body?.style.backgroundColor = _savedBodyBg!;
      _savedBodyBg = null;
    }
  }

  void _cleanupLocalState({required bool notifyEnded}) {
    final wasRunning = _running;
    _running = false;
    _locked = false;

    if (_beforeSelectListener != null) {
      web.document.body?.removeEventListener(
        'beforexrselect',
        _beforeSelectListener,
      );
      _beforeSelectListener = null;
    }
    if (_session != null && _endListener != null) {
      try {
        _session!.callMethod<JSAny?>(
          'removeEventListener'.toJS,
          'end'.toJS,
          _endListener,
        );
      } catch (_) {}
    }
    _endListener = null;
    _rafCallback = null;
    _restorePageStyle();

    unlockAnchor();
    _lastHitResult = null;
    _lastHitMatrix = null;
    _hitTestSource = null;
    _localSpace = null;
    _xrLayer = null;
    _renderer?.dispose();
    _renderer = null;
    _gl = null;
    _session = null;

    final endedCb = _onEnded;
    _onFrame = null;
    _onEnded = null;
    if (notifyEnded && wasRunning) {
      endedCb?.call();
    }
  }

  @override
  Future<void> end() async {
    final session = _session;
    _cleanupLocalState(notifyEnded: false);
    if (session != null) {
      try {
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    unawaited(end());
  }
}

ArXrSession createPlatformXrSession() => _WebArXrSession();
