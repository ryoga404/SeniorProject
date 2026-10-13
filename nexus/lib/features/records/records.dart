import '../auth/user.dart';

const List<String> kGradeTerms = ['前期', '後期'];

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
