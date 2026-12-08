import '../auth/user.dart';
import '../settings/academic_config.dart';

/// 成績に登録できる学期のキー（設定した学期の順。term1・term2…）。
/// 管理者が設定画面で学期を変えると、ここも変わる
List<String> get kGradeTerms => AcademicSettings.current.termIds;

/// 成績の学期（キーも、旧データの「前期」「firstHalf」も）の表示名
String gradeTermLabel(String term) => AcademicSettings.current.termLabel(term);

/// 2つの学期の値が同じ学期か。旧データの「前期」と新しいキー「term1」を同じとして比べる
bool sameGradeTerm(String a, String b) =>
    AcademicSettings.current.normalizeTermKey(a) ==
    AcademicSettings.current.normalizeTermKey(b);

/// 点数の下限・上限
const int kMinGradeScore = 0;
const int kMaxGradeScore = 100;

/// 出欠・成績の備考の最大文字数
const int kMaxRecordNoteLength = 500;

/// 出欠の日付に指定できる年の範囲
const int kMinRecordYear = 2000;
const int kMaxRecordYear = 2100;

enum AttendanceStatus {
  present('出席'),
  absent('欠席'),
  shortage('欠課'),
  late('遅刻'),
  earlyLeave('早退'),
  excused('公欠');

  const AttendanceStatus(this.label);
  final String label;
}

class AttendanceRecord {
  const AttendanceRecord({
    required this.id,
    required this.classId,
    required this.studentId,
    required this.date,
    required this.subjectId,
    required this.period,
    required this.status,
    required this.recordedBy,
    this.note = '',
  });

  final int id;
  final String classId;
  final String studentId;
  final DateTime date;
  final String subjectId;
  final int period;
  final AttendanceStatus status;
  final String recordedBy;
  final String note;
}

class GradeRecord {
  const GradeRecord({
    required this.id,
    required this.classId,
    required this.studentId,
    required this.subjectId,
    required this.term,
    required this.score,
    required this.recordedBy,
    this.note = '',
  });

  final int id;
  final String classId;
  final String studentId;
  final String subjectId;
  final String term;
  final int score;
  final String recordedBy;
  final String note;
}

String dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

UserRole parseRole(String value) => UserRole.fromDbValue(value);
