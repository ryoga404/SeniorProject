import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../records/attendance_rules.dart';

abstract class AttendanceConfigStore {
  Future<AttendanceRules> load();
  Future<void> save(AttendanceRules rules);
}

/// 出席設定（換算ルールと遅刻・早退の自動反映上限時間）を持つ設定。
///
/// 変更すると通知されるので、設定画面は [ListenableBuilder] で購読すれば同じ状態を見られる。
///
/// - [AttendanceSettings.load] で作ると、端末キャッシュを復元しつつリモート [store] と同期できる
/// - [AttendanceSettings.new] で作ると保存せずメモリ上だけで動く（テストや省略時用）
class AttendanceSettings extends ChangeNotifier {
  AttendanceSettings({
    AttendanceRules rules = const AttendanceRules(),
    SharedPreferences? preferences,
    this.store,
  }) : _rules = rules,
       _preferences = preferences;

  static AttendanceSettings shared = AttendanceSettings();

  /// 端末に保存された設定を読み込む。保存が無ければ既定値。
  static Future<AttendanceSettings> load({AttendanceConfigStore? store}) async {
    final preferences = await SharedPreferences.getInstance();
    return AttendanceSettings.fromPreferences(preferences, store: store);
  }

  /// 読み込み済みの [preferences] から作る。範囲外の値は範囲内に収める。
  factory AttendanceSettings.fromPreferences(
    SharedPreferences preferences, {
    AttendanceConfigStore? store,
  }) {
    int readCount(String key, int fallback) =>
        (preferences.getInt(key) ?? fallback).clamp(
          kMinAttendanceRuleCount,
          kMaxAttendanceRuleCount,
        );
    int readLimit(String key, int fallback) =>
        (preferences.getInt(key) ?? fallback).clamp(
          kMinAttendanceNoticeLimitMinutes,
          kMaxAttendanceNoticeLimitMinutes,
        );
    return AttendanceSettings(
      rules: AttendanceRules(
        lateEarlyPerShortage: readCount(
          lateEarlyKey,
          kDefaultLateEarlyPerShortage,
        ),
        shortagePerAbsence: readCount(
          shortageKey,
          kDefaultShortagePerAbsence,
        ),
        lateLimitMinutes: readLimit(
          lateLimitMinutesKey,
          kDefaultLateLimitMinutes,
        ),
        earlyLeaveLimitMinutes: readLimit(
          earlyLeaveLimitMinutesKey,
          kDefaultEarlyLeaveLimitMinutes,
        ),
      ),
      preferences: preferences,
      store: store,
    );
  }

  /// 保存キー
  @visibleForTesting
  static const lateEarlyKey = 'attendance_late_early_per_shortage';
  @visibleForTesting
  static const shortageKey = 'attendance_shortage_per_absence';
  @visibleForTesting
  static const lateLimitMinutesKey = 'attendance_late_limit_minutes';
  @visibleForTesting
  static const earlyLeaveLimitMinutesKey =
      'attendance_early_leave_limit_minutes';

  final AttendanceConfigStore? store;
  AttendanceRules _rules;
  final SharedPreferences? _preferences;

  AttendanceRules get rules => _rules;

  /// リモート（AWS）から最新の出席設定を取得して反映・キャッシュする。
  Future<void> refresh() async {
    final remote = store;
    if (remote == null) return;
    _apply(await remote.load());
  }

  /// 出席設定を保存する（リモートがある場合は AWS へ保存後にローカルへ反映）。
  Future<void> save(AttendanceRules next) async {
    final normalized = AttendanceRules(
      lateEarlyPerShortage: _clampCount(next.lateEarlyPerShortage),
      shortagePerAbsence: _clampCount(next.shortagePerAbsence),
      lateLimitMinutes: _clampLimit(next.lateLimitMinutes),
      earlyLeaveLimitMinutes: _clampLimit(next.earlyLeaveLimitMinutes),
    );
    final remote = store;
    if (remote != null) await remote.save(normalized);
    _apply(normalized);
  }

  /// 遅刻・早退を合わせて何回で1欠課にするか（範囲外は範囲内に収める）
  void setLateEarlyPerShortage(int value) =>
      _apply(_rules.copyWith(lateEarlyPerShortage: _clampCount(value)));

  /// 欠課が何回で1欠席にするか（範囲外は範囲内に収める）
  void setShortagePerAbsence(int value) =>
      _apply(_rules.copyWith(shortagePerAbsence: _clampCount(value)));

  /// 授業開始から何分までの入室を遅刻とするか（範囲外は範囲内に収める）
  void setLateLimitMinutes(int value) =>
      _apply(_rules.copyWith(lateLimitMinutes: _clampLimit(value)));

  /// 授業終了の何分前以降の退室を早退とするか（範囲外は範囲内に収める）
  void setEarlyLeaveLimitMinutes(int value) =>
      _apply(_rules.copyWith(earlyLeaveLimitMinutes: _clampLimit(value)));

  int _clampCount(int value) =>
      value.clamp(kMinAttendanceRuleCount, kMaxAttendanceRuleCount);

  int _clampLimit(int value) => value.clamp(
    kMinAttendanceNoticeLimitMinutes,
    kMaxAttendanceNoticeLimitMinutes,
  );

  void _apply(AttendanceRules next) {
    if (next == _rules) return;
    _rules = next;
    notifyListeners();
    final preferences = _preferences;
    if (preferences == null) return;
    // 画面の反応は待たせない。保存に失敗しても操作は続けられる。
    preferences.setInt(lateEarlyKey, next.lateEarlyPerShortage);
    preferences.setInt(shortageKey, next.shortagePerAbsence);
    preferences.setInt(lateLimitMinutesKey, next.lateLimitMinutes);
    preferences.setInt(earlyLeaveLimitMinutesKey, next.earlyLeaveLimitMinutes);
  }
}
