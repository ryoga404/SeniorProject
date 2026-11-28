import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../records/attendance_rules.dart';

/// 出席設定（遅刻・早退→欠課、欠課→欠席の換算ルール）を持つ設定。
///
/// 変更すると通知されるので、設定画面は [ListenableBuilder] で購読すれば同じ状態を見られる。
///
/// - [AttendanceSettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [AttendanceSettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
class AttendanceSettings extends ChangeNotifier {
  AttendanceSettings({
    AttendanceRules rules = const AttendanceRules(),
    SharedPreferences? preferences,
  })  : _rules = rules,
        _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無ければ既定値。
  static Future<AttendanceSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return AttendanceSettings.fromPreferences(preferences);
  }

  /// 読み込み済みの [preferences] から作る。範囲外の値は範囲内に収める。
  factory AttendanceSettings.fromPreferences(SharedPreferences preferences) {
    int read(String key, int fallback) =>
        (preferences.getInt(key) ?? fallback).clamp(
          kMinAttendanceRuleCount,
          kMaxAttendanceRuleCount,
        );
    return AttendanceSettings(
      rules: AttendanceRules(
        lateEarlyPerShortage: read(
          lateEarlyKey,
          kDefaultLateEarlyPerShortage,
        ),
        shortagePerAbsence: read(shortageKey, kDefaultShortagePerAbsence),
      ),
      preferences: preferences,
    );
  }

  /// 保存キー
  @visibleForTesting
  static const lateEarlyKey = 'attendance_late_early_per_shortage';
  @visibleForTesting
  static const shortageKey = 'attendance_shortage_per_absence';

  AttendanceRules _rules;
  final SharedPreferences? _preferences;

  AttendanceRules get rules => _rules;

  /// 遅刻・早退を合わせて何回で1欠課にするか（範囲外は範囲内に収める）
  void setLateEarlyPerShortage(int value) =>
      _update(lateEarlyPerShortage: _clamp(value));

  /// 欠課が何回で1欠席にするか（範囲外は範囲内に収める）
  void setShortagePerAbsence(int value) =>
      _update(shortagePerAbsence: _clamp(value));

  int _clamp(int value) =>
      value.clamp(kMinAttendanceRuleCount, kMaxAttendanceRuleCount);

  void _update({int? lateEarlyPerShortage, int? shortagePerAbsence}) {
    final next = AttendanceRules(
      lateEarlyPerShortage: lateEarlyPerShortage ?? _rules.lateEarlyPerShortage,
      shortagePerAbsence: shortagePerAbsence ?? _rules.shortagePerAbsence,
    );
    if (next == _rules) return;
    _rules = next;
    notifyListeners();
    final preferences = _preferences;
    if (preferences == null) return;
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    preferences.setInt(lateEarlyKey, next.lateEarlyPerShortage);
    preferences.setInt(shortageKey, next.shortagePerAbsence);
  }
}
