import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../records/grade_scale.dart';

/// 成績設定（点数→評価の換算表）を持つ設定。
///
/// 段階数（2〜10段階）・評価名（秀・優・良・可・不可、5・4・3・2・1 など）・
/// 各段階の基準点を管理し、変更すると通知される。
///
/// - [GradeSettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [GradeSettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
class GradeSettings extends ChangeNotifier {
  GradeSettings({
    GradeScale scale = const GradeScale(),
    SharedPreferences? preferences,
  })  : _scale = scale,
        _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無ければ既定値。
  static Future<GradeSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return GradeSettings.fromPreferences(preferences);
  }

  /// 読み込み済みの [preferences] から作る。
  ///
  /// 新形式（[scaleKey]）があればそれを使い、無ければ旧形式の4段階の基準点キーから引き継ぐ。
  factory GradeSettings.fromPreferences(SharedPreferences preferences) {
    final rawJson = preferences.getString(scaleKey);
    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        final parsed = GradeScale.tryParse(decoded);
        if (parsed != null) {
          return GradeSettings(scale: parsed, preferences: preferences);
        }
      } catch (_) {
        // 壊れたJSONのときは旧キーまたは既定値にフォールバックする
      }
    }

    final hasLegacy = preferences.containsKey(shuKey) ||
        preferences.containsKey(yuKey) ||
        preferences.containsKey(ryoKey) ||
        preferences.containsKey(kaKey);
    if (hasLegacy) {
      final migrated = GradeScale.fromLegacyThresholds(
        preferences.getInt(shuKey) ?? kDefaultShuThreshold,
        preferences.getInt(yuKey) ?? kDefaultYuThreshold,
        preferences.getInt(ryoKey) ?? kDefaultRyoThreshold,
        preferences.getInt(kaKey) ?? kDefaultKaThreshold,
      );
      return GradeSettings(scale: migrated, preferences: preferences);
    }

    return GradeSettings(preferences: preferences);
  }

  /// 保存キー（新形式: 段階数・評価名・基準点の JSON）
  @visibleForTesting
  static const scaleKey = 'grade_scale_v2';

  /// 旧形式の保存キー（移行読み込み用）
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

  /// 換算表全体を更新する。検証に失敗した場合は無視する
  void setScale(GradeScale scale) {
    final normalized = scale.normalized();
    if (normalized.validate() != null) return;
    if (normalized == _scale) return;
    _scale = normalized;
    notifyListeners();
    _save(normalized);
  }

  /// [index] 番目の段階の最低点を変える。前後の段階と順序が崩れる値は範囲内に収める
  void setThreshold(int index, int value) {
    setScale(_scale.withThreshold(index, value));
  }

  /// [index] 番目の段階の評価名を変える
  void setLabel(int index, String label) {
    setScale(_scale.withLabel(index, label));
  }

  /// 評価の段階数を変える（[kMinGradeLevelCount]〜[kMaxGradeLevelCount]）
  void setLevelCount(int count) {
    setScale(_scale.withLevelCount(count));
  }

  /// [index] 番目の段階を削除する
  void removeBandAt(int index) {
    setScale(_scale.removeBandAt(index));
  }

  void _save(GradeScale scale) {
    final preferences = _preferences;
    if (preferences == null) return;
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    preferences.setString(scaleKey, jsonEncode(scale.toJson()));
  }
}
