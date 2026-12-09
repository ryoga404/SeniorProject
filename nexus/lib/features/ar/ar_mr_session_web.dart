import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui' show VoidCallback;

import 'package:web/web.dart' as web;

import 'ar_core.dart';
import 'ar_mr_engine.dart';
import 'ar_mr_renderer_web.dart';
import 'ar_mr_session.dart';
import 'ar_spatial.dart';

class _WebArMrSession implements ArMrSession {
  JSObject? _session;
  JSObject? _xrLayer;
  JSObject? _refSpace;
  JSObject? _hitTestSource;
  JSObject? _hitTestInputSource;
  JSObject? _lastHitResult;
  JSObject? _anchor;

  ArMrEngine? _engine;
  ArMrRendererWeb? _renderer;
  VoidCallback? _onEnded;

  JSFunction? _selectStartListener;
  JSFunction? _squeezeStartListener;
  JSFunction? _inputsChangedListener;
  JSFunction? _endListener;
  JSFunction? _rafCallback;

  final Map<int, JSObject> _sourceByHand = {};
  double? _lastFrameTimeMs;
  bool _running = false;
  bool _requestingHitSource = false;

  @override
  bool get hasNativeXrApi => _getXrObject() != null;

  @override
  bool get isRunning => _running;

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
  Future<bool> start({
    required ArCore core,
    VoidCallback? onEnded,
  }) async {
    final xr = _getXrObject();
    if (xr == null) return false;

    // ユーザージェスチャー同期スタックを壊さないよう、先に requestSession を即時呼び出す
    JSObject? session;
    try {
      final init = JSObject()
        ..setProperty('requiredFeatures'.toJS, ['local-floor'].jsify())
        ..setProperty('optionalFeatures'.toJS, ['hit-test', 'anchors'].jsify());
      session = await xr
          .callMethod<JSPromise<JSObject>>(
            'requestSession'.toJS,
            'immersive-ar'.toJS,
            init,
          )
          .toDart;
    } catch (_) {
      try {
        final fallbackInit = JSObject()
          ..setProperty('optionalFeatures'.toJS, ['local-floor', 'hit-test', 'anchors'].jsify());
        session = await xr
            .callMethod<JSPromise<JSObject>>(
              'requestSession'.toJS,
              'immersive-ar'.toJS,
              fallbackInit,
            )
            .toDart;
      } catch (_) {
        return false;
      }
    }

    await end();

    try {
      final canvas = web.HTMLCanvasElement();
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
      final glObj = glAny as JSObject;
      final makeCompat = glObj.getProperty('makeXRCompatible'.toJS);
      if (makeCompat != null && makeCompat.isA<JSFunction>()) {
        await glObj.callMethod<JSPromise<JSAny?>>('makeXRCompatible'.toJS).toDart;
      }

      final renderer = ArMrRendererWeb(glObj as web.WebGLRenderingContext);
      if (!renderer.initialize()) {
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
        return false;
      }

      final layerCtor = globalContext.getProperty('XRWebGLLayer'.toJS);
      if (layerCtor == null || !layerCtor.isA<JSFunction>()) {
        renderer.dispose();
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
        return false;
      }
      final xrLayer = (layerCtor as JSFunction).callAsConstructor<JSObject>(
        session,
        glObj,
      );
      final renderState = JSObject()
        ..setProperty('baseLayer'.toJS, xrLayer)
        ..setProperty('depthNear'.toJS, 0.04.toJS)
        ..setProperty('depthFar'.toJS, 16.0.toJS);
      session.callMethod<JSAny?>('updateRenderState'.toJS, renderState);

      JSObject refSpace;
      try {
        refSpace = await session
            .callMethod<JSPromise<JSObject>>(
              'requestReferenceSpace'.toJS,
              'local-floor'.toJS,
            )
            .toDart;
      } catch (_) {
        refSpace = await session
            .callMethod<JSPromise<JSObject>>(
              'requestReferenceSpace'.toJS,
              'local'.toJS,
            )
            .toDart;
      }

      final engine = ArMrEngine(core: core)..reset();

      _session = session;
      _xrLayer = xrLayer;
      _refSpace = refSpace;
      _engine = engine;
      _renderer = renderer;
      _onEnded = onEnded;
      _lastFrameTimeMs = null;
      _running = true;

      unawaited(_ensureHitTestSource(session));

      _selectStartListener = ((JSAny? evtAny) {
        if (!_running || evtAny == null || !evtAny.isA<JSObject>()) return;
        _onSelectStart(evtAny as JSObject);
      }).toJS;
      session.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'selectstart'.toJS,
        _selectStartListener,
      );

      _squeezeStartListener = ((JSAny? evtAny) {
        if (!_running || evtAny == null || !evtAny.isA<JSObject>()) return;
        _onSqueezeStart(evtAny as JSObject);
      }).toJS;
      session.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'squeezestart'.toJS,
        _squeezeStartListener,
      );

      _inputsChangedListener = ((JSAny? _) {
        if (!_running || _session == null) return;
        unawaited(_ensureHitTestSource(_session!));
      }).toJS;
      session.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'inputsourceschange'.toJS,
        _inputsChangedListener,
      );

      _endListener = ((JSAny? _) {
        _cleanupLocalState(notifyEnded: true);
      }).toJS;
      session.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'end'.toJS,
        _endListener,
      );

      _rafCallback = ((JSAny? timeAny, JSAny? frameAny) {
        if (!_running || frameAny == null || !frameAny.isA<JSObject>()) return;
        final timeMs = (timeAny != null && timeAny.isA<JSNumber>())
            ? (timeAny as JSNumber).toDartDouble
            : 0.0;
        _handleFrame(timeMs, frameAny as JSObject);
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
      try {
        await session.callMethod<JSPromise<JSAny?>>('end'.toJS).toDart;
      } catch (_) {}
      await end();
      return false;
    }
  }

  Future<void> _ensureHitTestSource(JSObject session) async {
    if (_requestingHitSource || !_running) return;
    final reqFn = session.getProperty('requestHitTestSource'.toJS);
    if (reqFn == null || !reqFn.isA<JSFunction>()) return;

    // 優先的に右コントローラーの targetRaySpace を Hit-Test 元にし、無ければ viewer を使う
    JSObject? preferredInput;
    final inputs = _readJsObjects(session.getProperty('inputSources'.toJS));
    for (final src in inputs) {
      final mode = src.getProperty('targetRayMode'.toJS);
      if (mode == null ||
          !mode.isA<JSString>() ||
          (mode as JSString).toDart != 'tracked-pointer') {
        continue;
      }
      preferredInput ??= src;
      final hand = src.getProperty('handedness'.toJS);
      if (hand != null &&
          hand.isA<JSString>() &&
          (hand as JSString).toDart == 'right') {
        preferredInput = src;
        break;
      }
    }

    if (_hitTestSource != null && preferredInput == _hitTestInputSource) {
      return;
    }

    _requestingHitSource = true;
    try {
      JSAny? space;
      if (preferredInput != null) {
        space = preferredInput.getProperty('targetRaySpace'.toJS);
      }
      if (space == null || space.isUndefinedOrNull) {
        space = await session
            .callMethod<JSPromise<JSObject>>(
              'requestReferenceSpace'.toJS,
              'viewer'.toJS,
            )
            .toDart;
      }
      if (!_running) return;

      _cancelHitTestSource();
      final opts = JSObject()..setProperty('space'.toJS, space);
      final hitSource = await session
          .callMethod<JSPromise<JSObject>>(
            'requestHitTestSource'.toJS,
            opts,
          )
          .toDart;
      if (!_running) {
        _safeCallNoArgs(hitSource, 'cancel');
        return;
      }
      _hitTestSource = hitSource;
      _hitTestInputSource = preferredInput;
    } catch (_) {
      // 部屋スキャン未実施・hit-test 非対応端末では手動前方配置フォールバックで動作
    } finally {
      _requestingHitSource = false;
    }
  }

  void _onSelectStart(JSObject event) {
    final engine = _engine;
    if (engine == null) return;
    final srcAny = event.getProperty('inputSource'.toJS);
    final handIndex = _resolveHandIndex(srcAny);

    final res = engine.handleSelect(handIndex);
    if (res.haptic != null) {
      _triggerHaptic(res.haptic!);
    }

    switch (res.result) {
      case ArMrSelectResult.lockedBoard:
        unawaited(_createAnchorFromLastHit());
      case ArMrSelectResult.repositioned:
        _clearAnchor();
      case ArMrSelectResult.exitRequested:
        unawaited(end());
      case ArMrSelectResult.started:
      case ArMrSelectResult.hitSpot:
      case ArMrSelectResult.none:
        break;
    }
  }

  void _onSqueezeStart(JSObject event) {
    final engine = _engine;
    if (engine == null) return;
    final srcAny = event.getProperty('inputSource'.toJS);
    final handIndex = _resolveHandIndex(srcAny);
    final pulse = engine.handleSqueeze(handIndex);
    if (pulse != null) {
      _clearAnchor();
      _triggerHaptic(pulse);
    }
  }

  int _resolveHandIndex(JSAny? inputSourceAny) {
    if (inputSourceAny != null && inputSourceAny.isA<JSObject>()) {
      final src = inputSourceAny as JSObject;
      final hand = src.getProperty('handedness'.toJS);
      if (hand != null && hand.isA<JSString>()) {
        final h = (hand as JSString).toDart;
        if (h == 'left') return 0;
        if (h == 'right') return 1;
      }
      for (final entry in _sourceByHand.entries) {
        if (entry.value == src) return entry.key;
      }
    }
    return _sourceByHand.isNotEmpty ? _sourceByHand.keys.first : 1;
  }

  Future<void> _createAnchorFromLastHit() async {
    final hitRes = _lastHitResult;
    if (hitRes == null || !_running) return;
    try {
      final createFn = hitRes.getProperty('createAnchor'.toJS);
      if (createFn != null && createFn.isA<JSFunction>()) {
        final anchor = await hitRes
            .callMethod<JSPromise<JSObject>>('createAnchor'.toJS)
            .toDart;
        if (_running && _engine?.stage != ArMrStage.placing) {
          _clearAnchor();
          _anchor = anchor;
        } else {
          _safeCallNoArgs(anchor, 'delete');
        }
      }
    } catch (_) {
      // anchors 非対応環境では local-floor 空間の固定行列を維持
    }
  }

  void _clearAnchor() {
    if (_anchor != null) {
      _safeCallNoArgs(_anchor!, 'delete');
      _anchor = null;
    }
  }

  void _cancelHitTestSource() {
    if (_hitTestSource != null) {
      _safeCallNoArgs(_hitTestSource!, 'cancel');
      _hitTestSource = null;
      _hitTestInputSource = null;
    }
  }

  void _handleFrame(double timeMs, JSObject frame) {
    final session = _session;
    final layer = _xrLayer;
    final refSpace = _refSpace;
    final engine = _engine;
    final renderer = _renderer;
    if (session == null ||
        layer == null ||
        refSpace == null ||
        engine == null ||
        renderer == null) {
      return;
    }

    final prevTime = _lastFrameTimeMs;
    _lastFrameTimeMs = timeMs;
    final dtSec = prevTime == null
        ? (1.0 / 72.0)
        : ((timeMs - prevTime) / 1000.0).clamp(0.001, 0.1);

    final viewerPoseAny = frame.callMethod<JSAny?>(
      'getViewerPose'.toJS,
      refSpace,
    );
    if (viewerPoseAny == null ||
        viewerPoseAny.isUndefinedOrNull ||
        !viewerPoseAny.isA<JSObject>()) {
      return;
    }
    final viewerPose = viewerPoseAny as JSObject;
    final viewerTransform =
        viewerPose.getProperty('transform'.toJS) as JSObject?;
    final viewerMat = _copyMat4(viewerTransform?.getProperty('matrix'.toJS));
    final viewerPos = viewerMat != null
        ? ArVec3(viewerMat[12], viewerMat[13], viewerMat[14])
        : const ArVec3(0, 1.4, 0);
    final viewerFwd = viewerMat != null
        ? ArVec3(-viewerMat[8], -viewerMat[9], -viewerMat[10]).normalized()
        : const ArVec3(0, 0, -1);

    // 1. コントローラー姿勢収集
    final controllers = _readControllers(session, frame, refSpace);

    // 2. 配置中なら Hit-Test、ロック中なら XRAnchor を読み取り
    Float32List? hitMatrix;
    Float32List? anchorMatrix;
    if (engine.stage == ArMrStage.placing) {
      final hitSource = _hitTestSource;
      if (hitSource != null) {
        final results = _readJsObjects(
          frame.callMethod<JSAny?>('getHitTestResults'.toJS, hitSource),
        );
        if (results.isNotEmpty) {
          final firstHit = results.first;
          final poseAny = firstHit.callMethod<JSAny?>(
            'getPose'.toJS,
            refSpace,
          );
          if (poseAny != null &&
              !poseAny.isUndefinedOrNull &&
              poseAny.isA<JSObject>()) {
            final hitT =
                (poseAny as JSObject).getProperty('transform'.toJS) as JSObject;
            hitMatrix = _copyMat4(hitT.getProperty('matrix'.toJS));
            if (hitMatrix != null) {
              _lastHitResult = firstHit;
            }
          }
        }
      }
    } else if (_anchor != null) {
      final anchorSpace = _anchor!.getProperty('anchorSpace'.toJS);
      if (anchorSpace != null && !anchorSpace.isUndefinedOrNull) {
        final poseAny = frame.callMethod<JSAny?>(
          'getPose'.toJS,
          anchorSpace,
          refSpace,
        );
        if (poseAny != null &&
            !poseAny.isUndefinedOrNull &&
            poseAny.isA<JSObject>()) {
          final t =
              (poseAny as JSObject).getProperty('transform'.toJS) as JSObject;
          anchorMatrix = _copyMat4(t.getProperty('matrix'.toJS));
        }
      }
    }

    // 3. MR ロジック更新（タイマー・物理ハンマー衝突・レーザー照準）
    final frameOut = engine.updateFrame(
      dtSeconds: dtSec,
      viewerPos: viewerPos,
      viewerForward: viewerFwd,
      controllers: controllers,
      hitPoseMatrix: hitMatrix,
      anchorMatrix: anchorMatrix,
    );

    for (final pulse in frameOut.haptics) {
      _triggerHaptic(pulse);
    }

    // 4. 両眼ステレオ WebGL 描画（パススルー透過クリア＋各眼ビューポート）
    renderer.syncHudTexture(engine, frameOut.hoveredAction);
    renderer.beginFrame(layer.getProperty('framebuffer'.toJS));

    final views = _readJsObjects(viewerPose.getProperty('views'.toJS));
    for (final view in views) {
      final vpAny = layer.callMethod<JSAny?>('getViewport'.toJS, view);
      if (vpAny == null || vpAny.isUndefinedOrNull || !vpAny.isA<JSObject>()) {
        continue;
      }
      final vp = vpAny as JSObject;
      final vpX = (vp.getProperty('x'.toJS) as JSNumber).toDartInt;
      final vpY = (vp.getProperty('y'.toJS) as JSNumber).toDartInt;
      final vpW = (vp.getProperty('width'.toJS) as JSNumber).toDartInt;
      final vpH = (vp.getProperty('height'.toJS) as JSNumber).toDartInt;

      final transform = view.getProperty('transform'.toJS) as JSObject;
      final invTransform = transform.getProperty('inverse'.toJS) as JSObject;
      final viewMatrix = _copyMat4(invTransform.getProperty('matrix'.toJS));
      final projMatrix = _copyMat4(view.getProperty('projectionMatrix'.toJS));
      if (viewMatrix == null || projMatrix == null) continue;

      renderer.renderEye(
        vpX: vpX,
        vpY: vpY,
        vpWidth: vpW,
        vpHeight: vpH,
        viewMatrix: viewMatrix,
        projectionMatrix: projMatrix,
        engine: engine,
        controllers: controllers,
        frameOut: frameOut,
        viewerPos: viewerPos,
      );
    }
  }

  List<ArMrControllerPose> _readControllers(
    JSObject session,
    JSObject frame,
    JSObject refSpace,
  ) {
    _sourceByHand.clear();
    final out = <ArMrControllerPose>[];
    // XRInputSourceArray は JS Array ではない（Array.isArray == false）ため length + インデックスで走査する
    final list = _readJsObjects(session.getProperty('inputSources'.toJS));

    var fallbackIdx = 2;
    for (final src in list) {
      final mode = src.getProperty('targetRayMode'.toJS);
      if (mode == null ||
          !mode.isA<JSString>() ||
          (mode as JSString).toDart != 'tracked-pointer') {
        continue;
      }

      final handProp = src.getProperty('handedness'.toJS);
      final handStr = (handProp != null && handProp.isA<JSString>())
          ? (handProp as JSString).toDart
          : 'none';
      final handIndex = handStr == 'left'
          ? 0
          : (handStr == 'right' ? 1 : fallbackIdx++);
      _sourceByHand[handIndex] = src;

      final raySpace = src.getProperty('targetRaySpace'.toJS);
      if (raySpace == null || raySpace.isUndefinedOrNull) continue;
      final rayPoseAny = frame.callMethod<JSAny?>(
        'getPose'.toJS,
        raySpace,
        refSpace,
      );
      if (rayPoseAny == null ||
          rayPoseAny.isUndefinedOrNull ||
          !rayPoseAny.isA<JSObject>()) {
        continue;
      }
      final rayT =
          (rayPoseAny as JSObject).getProperty('transform'.toJS) as JSObject;
      final rayMat = _copyMat4(rayT.getProperty('matrix'.toJS));
      if (rayMat == null) continue;

      final rayOrigin = ArVec3(rayMat[12], rayMat[13], rayMat[14]);
      final rayDir = ArVec3(-rayMat[8], -rayMat[9], -rayMat[10]).normalized();

      ArVec3? gripPos;
      ArVec3? gripForward;
      Float32List? gripMat;
      final gripSpace = src.getProperty('gripSpace'.toJS);
      if (gripSpace != null && !gripSpace.isUndefinedOrNull) {
        final gripPoseAny = frame.callMethod<JSAny?>(
          'getPose'.toJS,
          gripSpace,
          refSpace,
        );
        if (gripPoseAny != null &&
            !gripPoseAny.isUndefinedOrNull &&
            gripPoseAny.isA<JSObject>()) {
          final gT =
              (gripPoseAny as JSObject).getProperty('transform'.toJS)
                  as JSObject;
          gripMat = _copyMat4(gT.getProperty('matrix'.toJS));
          if (gripMat != null) {
            gripPos = ArVec3(gripMat[12], gripMat[13], gripMat[14]);
            gripForward =
                ArVec3(-gripMat[8], -gripMat[9], -gripMat[10]).normalized();
          }
        }
      }

      var thumbY = 0.0;
      final gpAny = src.getProperty('gamepad'.toJS);
      if (gpAny != null && !gpAny.isUndefinedOrNull && gpAny.isA<JSObject>()) {
        final axes = _readJsNumbers((gpAny as JSObject).getProperty('axes'.toJS));
        if (axes.length >= 4) {
          thumbY = axes[3];
        } else if (axes.length >= 2) {
          thumbY = axes[1];
        }
      }

      out.add(
        ArMrControllerPose(
          handIndex: handIndex,
          rayOrigin: rayOrigin,
          rayDir: rayDir,
          gripPos: gripPos,
          gripForward: gripForward,
          gripMatrix: gripMat,
          thumbstickY: thumbY,
        ),
      );
    }

    // 右手（handIndex == 1）を先頭にして配置プレビューの主コントローラーにする
    out.sort((a, b) => b.handIndex.compareTo(a.handIndex));
    return out;
  }

  void _triggerHaptic(ArMrHapticPulse pulse) {
    final src = _sourceByHand[pulse.handIndex];
    if (src == null) return;
    try {
      final gpAny = src.getProperty('gamepad'.toJS);
      if (gpAny == null || gpAny.isUndefinedOrNull || !gpAny.isA<JSObject>()) {
        return;
      }
      final acts = _readJsObjects(
        (gpAny as JSObject).getProperty('hapticActuators'.toJS),
      );
      if (acts.isEmpty) return;
      acts.first.callMethod<JSAny?>(
        'pulse'.toJS,
        pulse.intensity.clamp(0.0, 1.0).toJS,
        pulse.durationMs.toJS,
      );
    } catch (_) {
      // ハプティクス非対応入力ソース（ハンドトラッキング等）は無視
    }
  }

  /// JS の Array だけでなく XRInputSourceArray 等の array-like オブジェクトを安全に走査する。
  static List<JSObject> _readJsObjects(JSAny? raw) {
    if (raw == null || raw.isUndefinedOrNull || !raw.isA<JSObject>()) {
      return const [];
    }
    final obj = raw as JSObject;
    final lenAny = obj.getProperty('length'.toJS);
    if (lenAny == null || !lenAny.isA<JSNumber>()) return const [];
    final len = (lenAny as JSNumber).toDartInt;
    if (len <= 0) return const [];
    final out = <JSObject>[];
    for (var i = 0; i < len; i++) {
      final item = obj.getProperty(i.toJS);
      if (item != null && !item.isUndefinedOrNull && item.isA<JSObject>()) {
        out.add(item as JSObject);
      }
    }
    return out;
  }

  static List<double> _readJsNumbers(JSAny? raw) {
    if (raw == null || raw.isUndefinedOrNull || !raw.isA<JSObject>()) {
      return const [];
    }
    final obj = raw as JSObject;
    final lenAny = obj.getProperty('length'.toJS);
    if (lenAny == null || !lenAny.isA<JSNumber>()) return const [];
    final len = (lenAny as JSNumber).toDartInt;
    if (len <= 0) return const [];
    final out = <double>[];
    for (var i = 0; i < len; i++) {
      final item = obj.getProperty(i.toJS);
      if (item != null && item.isA<JSNumber>()) {
        out.add((item as JSNumber).toDartDouble);
      }
    }
    return out;
  }

  static Float32List? _copyMat4(JSAny? raw) {
    if (raw == null || raw.isUndefinedOrNull || !raw.isA<JSFloat32Array>()) {
      return null;
    }
    final list = (raw as JSFloat32Array).toDart;
    if (list.length < 16) return null;
    return Float32List.fromList(list.sublist(0, 16));
  }

  static void _safeCallNoArgs(JSObject obj, String method) {
    try {
      final fn = obj.getProperty(method.toJS);
      if (fn != null && fn.isA<JSFunction>()) {
        obj.callMethod<JSAny?>(method.toJS);
      }
    } catch (_) {}
  }

  void _cleanupLocalState({required bool notifyEnded}) {
    final wasRunning = _running;
    _running = false;

    if (_session != null) {
      if (_selectStartListener != null) {
        try {
          _session!.callMethod<JSAny?>(
            'removeEventListener'.toJS,
            'selectstart'.toJS,
            _selectStartListener,
          );
        } catch (_) {}
      }
      if (_squeezeStartListener != null) {
        try {
          _session!.callMethod<JSAny?>(
            'removeEventListener'.toJS,
            'squeezestart'.toJS,
            _squeezeStartListener,
          );
        } catch (_) {}
      }
      if (_inputsChangedListener != null) {
        try {
          _session!.callMethod<JSAny?>(
            'removeEventListener'.toJS,
            'inputsourceschange'.toJS,
            _inputsChangedListener,
          );
        } catch (_) {}
      }
      if (_endListener != null) {
        try {
          _session!.callMethod<JSAny?>(
            'removeEventListener'.toJS,
            'end'.toJS,
            _endListener,
          );
        } catch (_) {}
      }
    }

    _selectStartListener = null;
    _squeezeStartListener = null;
    _inputsChangedListener = null;
    _endListener = null;
    _rafCallback = null;

    _clearAnchor();
    _cancelHitTestSource();
    _lastHitResult = null;
    _sourceByHand.clear();
    _renderer?.dispose();
    _renderer = null;
    _engine = null;
    _xrLayer = null;
    _refSpace = null;
    _session = null;
    _lastFrameTimeMs = null;

    final endedCb = _onEnded;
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

ArMrSession createPlatformMrSession() => _WebArMrSession();
