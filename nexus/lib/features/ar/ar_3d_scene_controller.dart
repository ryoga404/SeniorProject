import 'package:flutter/foundation.dart';

import 'ar_core.dart';
import 'ar_spatial.dart';

/// スマホ（iPhone Safari 等）のカメラ映像上へ 3D WebGL 描画を同期するためのコントローラー。
class Ar3dSceneController {
  ArMobile3dMatrices? matrices;
  ArCore? core;
  bool visible = false;
  bool showBoardFrame = false;

  bool _is3dActive = false;
  VoidCallback? _onRender;
  VoidCallback? _onReadyChanged;

  /// WebGL 3D オーバーレイが初期化・稼働中か。
  bool get is3dActive => _is3dActive;

  void setOnReadyChanged(VoidCallback? callback) {
    _onReadyChanged = callback;
  }

  /// プラットフォーム側（WebGL オーバーレイ）を接続する。
  void attachRenderer(VoidCallback onRender) {
    _onRender = onRender;
    if (!_is3dActive) {
      _is3dActive = true;
      _onReadyChanged?.call();
    }
    onRender();
  }

  /// プラットフォーム側を切り離す。
  void detachRenderer() {
    _onRender = null;
    _is3dActive = false;
  }

  /// 最新の 3D 変換行列と進行状態を反映して即座に 3D フレームを再描画する。
  void update({
    required ArMobile3dMatrices? matrices,
    required ArCore core,
    required bool visible,
    required bool showBoardFrame,
  }) {
    this.matrices = matrices;
    this.core = core;
    this.visible = visible;
    this.showBoardFrame = showBoardFrame;
    _onRender?.call();
  }

  /// 3D オーバーレイを透過クリアする。
  void clear() {
    visible = false;
    matrices = null;
    _onRender?.call();
  }

  void dispose() {
    _onRender = null;
    _onReadyChanged = null;
    _is3dActive = false;
  }
}
