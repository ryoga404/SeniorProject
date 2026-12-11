import '../subject/subject.dart';
import 'records.dart';

/// 出席設定の回数の下限・上限
const int kMinAttendanceRuleCount = 1;
const int kMaxAttendanceRuleCount = 99;

/// 遅刻・早退の上限時間（分）の下限・上限
const int kMinAttendanceNoticeLimitMinutes = 0;
const int kMaxAttendanceNoticeLimitMinutes = 180;

/// 既定値
const int kDefaultLateEarlyPerShortage = 3;
const int kDefaultShortagePerAbsence = 3;
const int kDefaultLateLimitMinutes = 30;
const int kDefaultEarlyLeaveLimitMinutes = 30;

/// 科目ごとの「評価不可になる欠席日数」の上限
const int kMaxAbsenceLimit = 99;

/// 出席の換算ルールと届け出自動反映の基準（管理者が出席設定で決める）。
///
/// - [lateEarlyPerShortage]: 遅刻・早退を合わせてこの回数で、1欠課とみなす
/// - [shortagePerAbsence]: 欠課がこの回数で、1欠席とみなす
/// - [lateLimitMinutes]: 授業開始からこの分数までの入室は遅刻、それを超えると欠課
/// - [earlyLeaveLimitMinutes]: 授業終了のこの分数前以降の退室は早退、それより前は欠課
///
/// 公欠（[AttendanceStatus.excused]）はどちらにも数えない。
class AttendanceRules {
  const AttendanceRules({
    this.lateEarlyPerShortage = kDefaultLateEarlyPerShortage,
    this.shortagePerAbsence = kDefaultShortagePerAbsence,
    this.lateLimitMinutes = kDefaultLateLimitMinutes,
    this.earlyLeaveLimitMinutes = kDefaultEarlyLeaveLimitMinutes,
  }) : assert(lateEarlyPerShortage >= kMinAttendanceRuleCount),
       assert(shortagePerAbsence >= kMinAttendanceRuleCount),
       assert(
         lateLimitMinutes >= kMinAttendanceNoticeLimitMinutes &&
             lateLimitMinutes <= kMaxAttendanceNoticeLimitMinutes,
       ),
       assert(
         earlyLeaveLimitMinutes >= kMinAttendanceNoticeLimitMinutes &&
             earlyLeaveLimitMinutes <= kMaxAttendanceNoticeLimitMinutes,
       );

  final int lateEarlyPerShortage;
  final int shortagePerAbsence;
  final int lateLimitMinutes;
  final int earlyLeaveLimitMinutes;

  AttendanceRules copyWith({
    int? lateEarlyPerShortage,
    int? shortagePerAbsence,
    int? lateLimitMinutes,
    int? earlyLeaveLimitMinutes,
  }) => AttendanceRules(
    lateEarlyPerShortage: lateEarlyPerShortage ?? this.lateEarlyPerShortage,
    shortagePerAbsence: shortagePerAbsence ?? this.shortagePerAbsence,
    lateLimitMinutes: lateLimitMinutes ?? this.lateLimitMinutes,
    earlyLeaveLimitMinutes:
        earlyLeaveLimitMinutes ?? this.earlyLeaveLimitMinutes,
  );

  Map<String, Object> toJson() => {
    'lateEarlyPerShortage': lateEarlyPerShortage,
    'shortagePerAbsence': shortagePerAbsence,
    'lateLimitMinutes': lateLimitMinutes,
    'earlyLeaveLimitMinutes': earlyLeaveLimitMinutes,
  };

  static AttendanceRules? tryParse(Object? raw) {
    if (raw is! Map) return null;
    int? readInt(String key, int min, int max, {int? fallback}) {
      final value = raw[key];
      if (value == null) return fallback;
      if (value is! num || value is double && value != value.truncateToDouble()) {
        return null;
      }
      final parsed = value.toInt();
      if (parsed < min || parsed > max) return null;
      return parsed;
    }

    final lateEarly = readInt(
      'lateEarlyPerShortage',
      kMinAttendanceRuleCount,
      kMaxAttendanceRuleCount,
    );
    final shortage = readInt(
      'shortagePerAbsence',
      kMinAttendanceRuleCount,
      kMaxAttendanceRuleCount,
    );
    final lateLimit = readInt(
      'lateLimitMinutes',
      kMinAttendanceNoticeLimitMinutes,
      kMaxAttendanceNoticeLimitMinutes,
      fallback: kDefaultLateLimitMinutes,
    );
    final earlyLimit = readInt(
      'earlyLeaveLimitMinutes',
      kMinAttendanceNoticeLimitMinutes,
      kMaxAttendanceNoticeLimitMinutes,
      fallback: kDefaultEarlyLeaveLimitMinutes,
    );
    if (lateEarly == null ||
        shortage == null ||
        lateLimit == null ||
        earlyLimit == null) {
      return null;
    }
    return AttendanceRules(
      lateEarlyPerShortage: lateEarly,
      shortagePerAbsence: shortage,
      lateLimitMinutes: lateLimit,
      earlyLeaveLimitMinutes: earlyLimit,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AttendanceRules &&
      other.lateEarlyPerShortage == lateEarlyPerShortage &&
      other.shortagePerAbsence == shortagePerAbsence &&
      other.lateLimitMinutes == lateLimitMinutes &&
      other.earlyLeaveLimitMinutes == earlyLeaveLimitMinutes;

  @override
  int get hashCode => Object.hash(
    lateEarlyPerShortage,
    shortagePerAbsence,
    lateLimitMinutes,
    earlyLeaveLimitMinutes,
  );
}

/// 1人の学生の、1つの科目（または全体）の出席の集計。
///
/// 記録された回数（[absent]・[shortage]・[late]・[earlyLeave]・[excused]・[present]）と、
/// [rules] で換算した結果（[totalShortage]・[absences] など）を持つ。
///
/// 換算の順序: 遅刻＋早退 →（[AttendanceRules.lateEarlyPerShortage] 回で1欠課）→ 欠課
/// →（[AttendanceRules.shortagePerAbsence] 回で1欠席）→ 欠席。公欠はどれにも入らない。
class AttendanceTally {
  const AttendanceTally({
    required this.rules,
    this.present = 0,
    this.absent = 0,
    this.shortage = 0,
    this.late = 0,
    this.earlyLeave = 0,
    this.excused = 0,
  });

  /// [records] を数える。呼び出し側で、学生・科目で絞ってから渡す
  factory AttendanceTally.of(
    Iterable<AttendanceRecord> records,
    AttendanceRules rules,
  ) {
    var present = 0, absent = 0, shortage = 0, late = 0, early = 0, excused = 0;
    for (final record in records) {
      switch (record.status) {
        case AttendanceStatus.present:
          present++;
        case AttendanceStatus.absent:
          absent++;
        case AttendanceStatus.shortage:
          shortage++;
        case AttendanceStatus.late:
          late++;
        case AttendanceStatus.earlyLeave:
          early++;
        case AttendanceStatus.excused:
          excused++;
      }
    }
    return AttendanceTally(
      rules: rules,
      present: present,
      absent: absent,
      shortage: shortage,
      late: late,
      earlyLeave: early,
      excused: excused,
    );
  }

  final AttendanceRules rules;

  /// 記録された回数
  final int present;
  final int absent;
  final int shortage;
  final int late;
  final int earlyLeave;
  final int excused;

  /// リリースビルドでは assert が効かないため、不正な換算回数（0以下）が渡されても
  /// 0除算にならないよう、換算に使う回数は [kMinAttendanceRuleCount] 以上にする
  int get _lateEarlyRate => rules.lateEarlyPerShortage < kMinAttendanceRuleCount
      ? kMinAttendanceRuleCount
      : rules.lateEarlyPerShortage;

  int get _shortageRate => rules.shortagePerAbsence < kMinAttendanceRuleCount
      ? kMinAttendanceRuleCount
      : rules.shortagePerAbsence;

  /// 遅刻・早退から換算された欠課の回数
  int get shortageFromLateEarly => (late + earlyLeave) ~/ _lateEarlyRate;

  /// 換算を含めた欠課の合計（記録された欠課 ＋ 遅刻・早退からの換算）
  int get totalShortage => shortage + shortageFromLateEarly;

  /// 欠課から換算された欠席の回数
  int get absenceFromShortage => totalShortage ~/ _shortageRate;

  /// 換算を含めた欠席の合計（記録された欠席 ＋ 欠課からの換算）。公欠は含まない
  int get absences => absent + absenceFromShortage;

  /// 欠席に換算された分を引いた、残りの欠課
  int get remainingShortage => totalShortage % _shortageRate;

  /// 換算欠席日数（小数あり）。欠席 ＋ 欠課 ÷ 欠課→欠席の回数 ＋ 遅刻・早退 ÷ (遅早→欠課の回数 × 欠課→欠席の回数)。
  /// 端数は切り捨てず、そのまま小数で持つ（例: 遅刻・早退3回で1欠課、欠課3回で1欠席なら、遅刻1回は約0.11日）。公欠は含まない
  double get convertedAbsences =>
      _convertedUnits / (_lateEarlyRate * _shortageRate);

  /// 換算欠席を「遅刻1回分」を1とした整数で持つ値（小数の誤差を避けて上限と比べるため）
  int get _convertedUnits =>
      (absent * _shortageRate + shortage) * _lateEarlyRate + late + earlyLeave;

  /// 換算欠席日数が [days] 日以上か（小数の誤差なしで比べる）
  bool convertedAbsencesAtLeast(int days) =>
      _convertedUnits >= days * _lateEarlyRate * _shortageRate;
}

/// 日数を表示用の文字にする。小数第2位まで、末尾の0は省く（例: 2 → 「2」、1.5 → 「1.5」、0.111 → 「0.11」）
String formatAbsenceDays(double days) {
  final text = days.toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// [subject] の「評価不可になる欠席日数」に [tally] の欠席が達していて、評価できないか。
/// 科目が見つからない・上限が設定されていない（0以下の不正な値も含む）・HR のときは false
bool isEvaluationBlocked(Subject? subject, AttendanceTally tally) {
  final limit = subject?.absenceLimit;
  return limit != null &&
      limit >= 1 &&
      tally.convertedAbsencesAtLeast(limit);
}

/// 集計の表示用の文章（例: 「出席 8　欠席 2　欠課 1　遅刻 2　早退 0　公欠 1　換算欠席 2.5」）。
/// 欠席・欠課・遅刻・早退は記録された回数、最後の換算欠席は出席設定で換算した日数（小数あり）
String attendanceTallyLabel(AttendanceTally tally) =>
    '出席 ${tally.present}　欠席 ${tally.absent}　欠課 ${tally.shortage}　'
    '遅刻 ${tally.late}　早退 ${tally.earlyLeave}　公欠 ${tally.excused}　'
    '換算欠席 ${formatAbsenceDays(tally.convertedAbsences)}';
