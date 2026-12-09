import 'dart:typed_data';
import 'dart:ui' show VoidCallback;

import 'ar_core.dart';
import 'ar_xr_session_stub.dart'
    if (dart.library.js_interop) 'ar_xr_session_web.dart'
    as impl;

/// WebXR フレームから取得されるカメラ射影・ビュー・アンカー行列（列優先 4×4）。
class ArXrFrameData {
  const ArXrFrameData({
    required this.viewMatrix,
    required this.projectionMatrix,
    required this.hitPoseMatrix,
    required this.anchorMatrix,
    required this.trackingValid,
  });

  final Float32List viewMatrix;
  final Float32List projectionMatrix;
  final Float32List? hitPoseMatrix;
  final Float32List? anchorMatrix;
  final bool trackingValid;
}

/// OS 標準 AR（Android Chrome WebXR / ARCore）セッションの共通インターフェース。
abstract class ArXrSession {
  /// ブラウザに `navigator.xr` API 自体が存在するか（同期判定）。
  bool get hasNativeXrApi;

  Future<bool> isSupported();

  Future<bool> start(
    void Function(ArXrFrameData frame) onFrame, {
    VoidCallback? onEnded,
  });

  Future<bool> lockAtCurrentHit();

  void unlockAnchor();

  bool get isRunning;

  /// セッション側（WebGL）で直接 3D 盤面＆ターゲットを描画しているか。
  bool get renders3dScene;

  /// WebGL 3D 描画に参照する進行ロジックを紐づける。
  void bindCore(ArCore core);

  /// ロック中の盤面枠ガイド（ready 状態など）を表示するか設定する。
  void setShowBoardFrame(bool show);

  Future<void> end();

  void dispose();
}

ArXrSession createArXrSession() => impl.createPlatformXrSession();
