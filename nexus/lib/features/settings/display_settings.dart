import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 表示まわりの設定。いまは「軽量モード」だけ。
///
/// 軽量モードは、低スペックの端末でも操作が重くならないよう、アニメーション・影・
/// アイコン画像をなくして画面をシンプルにする。切り替えは設定画面から行う。
///
/// 変更すると通知されるので、[ListenableBuilder] で購読すればすぐ画面に反映できる。
///
/// - [DisplaySettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [DisplaySettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
class DisplaySettings extends ChangeNotifier {
  /// [liteMode] を省略すると通常表示で始まる。
  /// [preferences] を渡すと、変更のたびにそこへ保存する。
  DisplaySettings({bool liteMode = false, SharedPreferences? preferences})
      : _liteMode = liteMode,
        _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無ければ通常表示。
  static Future<DisplaySettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return DisplaySettings.fromPreferences(preferences);
  }

  /// 読み込み済みの [preferences] から作る。
  factory DisplaySettings.fromPreferences(SharedPreferences preferences) {
    return DisplaySettings(
      liteMode: preferences.getBool(liteModeKey) ?? false,
      preferences: preferences,
    );
  }

  /// 軽量モードの保存キー
  @visibleForTesting
  static const liteModeKey = 'lite_mode';

  bool _liteMode;
  final SharedPreferences? _preferences;

  /// 切り替えた直後に出す案内を、まだ出していないか
  bool _switchNoticePending = false;

  /// 軽量モードが有効か
  bool get liteMode => _liteMode;

  /// 切り替えた直後の案内を、まだ出していなければ true（1回だけ true を返す）。
  ///
  /// 切り替えるとアプリ全体が作り直されてホーム画面に戻るので、そのホーム画面が
  /// 起動したときに呼んで、「切り替えました」と知らせる。通常の起動では false。
  bool takeSwitchNotice() {
    final pending = _switchNoticePending;
    _switchNoticePending = false;
    return pending;
  }

  void setLiteMode(bool value) {
    if (_liteMode == value) return;
    _liteMode = value;
    _switchNoticePending = true;
    notifyListeners();
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    _preferences?.setBool(liteModeKey, value);
  }
}
