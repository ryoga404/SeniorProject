import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_feature.dart';

/// 機能ごとの有効／無効を持つ設定。
///
/// 変更すると通知されるので、ホーム画面と設定画面は [ListenableBuilder] で
/// 購読すれば同じ状態を見られる。
///
/// - [FeatureSettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [FeatureSettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
///
/// 保存するのは「無効にした機能」だけなので、後から機能を追加しても、
/// 既存ユーザーには追加した機能が最初から有効で出る。
class FeatureSettings extends ChangeNotifier {
  /// [enabled] を省略するとすべての機能が有効で始まる。
  /// [preferences] を渡すと、変更のたびにそこへ保存する。
  FeatureSettings({
    Set<AppFeature>? enabled,
    SharedPreferences? preferences,
  })  : _enabled = {...(enabled ?? AppFeature.values)},
        _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無ければすべて有効。
  static Future<FeatureSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return FeatureSettings.fromPreferences(preferences);
  }

  /// 読み込み済みの [preferences] から作る。
  factory FeatureSettings.fromPreferences(SharedPreferences preferences) {
    final disabledNames =
        (preferences.getStringList(storageKey) ?? const <String>[]).toSet();
    return FeatureSettings(
      enabled: {
        for (final feature in AppFeature.values)
          if (!disabledNames.contains(feature.name)) feature,
      },
      preferences: preferences,
    );
  }

  /// 「無効にした機能」の名前を入れる保存キー
  @visibleForTesting
  static const storageKey = 'disabled_features';

  final Set<AppFeature> _enabled;
  final SharedPreferences? _preferences;

  bool isEnabled(AppFeature feature) => _enabled.contains(feature);

  /// 有効な機能。[AppFeature] の宣言順に並ぶ。
  List<AppFeature> get enabledFeatures => [
        for (final feature in AppFeature.values)
          if (_enabled.contains(feature)) feature,
      ];

  void setEnabled(AppFeature feature, bool enabled) {
    final changed = enabled ? _enabled.add(feature) : _enabled.remove(feature);
    if (!changed) return;
    notifyListeners();
    _save();
  }

  void _save() {
    final preferences = _preferences;
    if (preferences == null) return;
    final disabled = [
      for (final feature in AppFeature.values)
        if (!_enabled.contains(feature)) feature.name,
    ];
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    preferences.setStringList(storageKey, disabled);
  }
}
