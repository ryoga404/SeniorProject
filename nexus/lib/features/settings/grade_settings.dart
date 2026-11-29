import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../records/grade_scale.dart';

/// 成績設定（点数→評価＝秀・優・良・可・不可の換算表）を持つ設定。
///
/// 変更すると通知されるので、設定画面は [ListenableBuilder] で購読すれば同じ状態を見られる。
///
/// - [GradeSettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [GradeSettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
class GradeSettings extends ChangeNotifier {
  GradeSettings({
    GradeScale scale = const GradeScale(),
    SharedPreferences? preferences,
  })  : _scale = scale,
        _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無い・値が不正なら既定値。
  static Future<GradeSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return GradeSettings.fromPreferences(preferences);
  }

  factory GradeSettings.fromPreferences(SharedPreferences preferences) {
    return GradeSettings(
      scale: GradeScale.fromValues(
        preferences.getInt(shuKey) ?? kDefaultShuThreshold,
        preferences.getInt(yuKey) ?? kDefaultYuThreshold,
        preferences.getInt(ryoKey) ?? kDefaultRyoThreshold,
        preferences.getInt(kaKey) ?? kDefaultKaThreshold,
      ),
      preferences: preferences,
    );
  }

  /// 保存キー
  @visibleForTesting
  static const shuKey = 'grade_threshold_shu';
  @visibleForTesting
  static const yuKey = 'grade_threshold_yu';
  @visibleForTesting
  static const ryoKey = 'grade_threshold_ryo';
  @visibleForTesting
  static const kaKey = 'grade_threshold_ka';

  GradeScale _scale;
  final SharedPreferences? _preferences;

  GradeScale get scale => _scale;

  /// [level] の最低点を変える。前後の段階と順序が崩れる値は、範囲内に収める
  void setThreshold(GradeLevel level, int value) {
    final next = _scale.withThreshold(level, value);
    if (next == _scale) return;
    _scale = next;
    notifyListeners();
    final preferences = _preferences;
    if (preferences == null) return;
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    preferences.setInt(shuKey, next.shu);
    preferences.setInt(yuKey, next.yu);
    preferences.setInt(ryoKey, next.ryo);
    preferences.setInt(kaKey, next.ka);
  }
}
