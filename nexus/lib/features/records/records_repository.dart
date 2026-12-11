import '../auth/user.dart';
import '../timetable/timetable_period_config.dart' show kMaxTimetablePeriods;
import 'records.dart';

class RecordsPermissionException implements Exception {
  const RecordsPermissionException();
}

/// 出欠・成績の入力が正しくない（範囲外の点数、存在しない学期、長すぎる備考など）。
/// 権限エラー（[RecordsPermissionException]）とは区別する
class RecordsInputException implements Exception {
  const RecordsInputException(this.message);

  final String message;

  @override
  String toString() => message;
}

void _requireRecordId(String value, String label) {
  if (value.trim().isEmpty) {
    throw RecordsInputException('$labelが指定されていません');
  }
}

/// 出欠記録の入力チェック。問題があれば [RecordsInputException]。
/// 画面を通らない経路でも守るため、InMemory と API の両方のリポジトリが呼ぶ。
///
/// 時限は 0（HR）か1〜[kMaxTimetablePeriods]。
void validateAttendanceRecord(AttendanceRecord record) {
  _requireRecordId(record.classId, 'クラス');
  _requireRecordId(record.studentId, '学生');
  _requireRecordId(record.subjectId, '科目');
  if (record.period < 0 || record.period > kMaxTimetablePeriods) {
    throw RecordsInputException(
      '時限はHR（0）か1〜$kMaxTimetablePeriodsで指定してください（指定値: ${record.period}）',
    );
  }
  final year = record.date.year;
  if (year < kMinRecordYear || year > kMaxRecordYear) {
    throw RecordsInputException(
      '日付は$kMinRecordYear〜$kMaxRecordYear年の範囲で指定してください',
    );
  }
  if (record.note.length > kMaxRecordNoteLength) {
    throw RecordsInputException('備考は$kMaxRecordNoteLength文字以内で入力してください');
  }
}

/// 成績記録の入力チェック。問題があれば [RecordsInputException]。
///
/// 点数は $kMinGradeScore〜$kMaxGradeScore の整数、学期は設定した学期のどれか
/// （旧データの「前期」「firstHalf」は、対応する学期として扱う）。
void validateGradeRecord(GradeRecord record) {
  _requireRecordId(record.classId, 'クラス');
  _requireRecordId(record.studentId, '学生');
  _requireRecordId(record.subjectId, '科目');
  if (record.score < kMinGradeScore || record.score > kMaxGradeScore) {
    throw const RecordsInputException(
      '点数は$kMinGradeScore〜$kMaxGradeScoreの整数で入力してください',
    );
  }
  if (!kGradeTerms.any((term) => sameGradeTerm(term, record.term))) {
    throw const RecordsInputException('設定されていない学期には成績を登録できません');
  }
  if (record.note.length > kMaxRecordNoteLength) {
    throw RecordsInputException('備考は$kMaxRecordNoteLength文字以内で入力してください');
  }
}

abstract class AcademicRecordsRepository {
  Future<List<AttendanceRecord>> attendance({
    required String userId,
    required UserRole role,
  });

  Future<void> saveAttendance({
    required AttendanceRecord record,
    required String actorId,
    required UserRole actorRole,
  });

  /// 登録済みの出席を取り消して「未登録」に戻す（学生は不可）
  Future<void> deleteAttendance({
    required String classId,
    required String studentId,
    required DateTime date,
    required String subjectId,
    required int period,
    required UserRole actorRole,
  });

  Future<List<GradeRecord>> grades({
    required String userId,
    required UserRole role,
  });

  Future<void> saveGrade({
    required GradeRecord record,
    required String actorId,
    required UserRole actorRole,
  });
}

class InMemoryAcademicRecordsRepository implements AcademicRecordsRepository {
  final List<AttendanceRecord> _attendance = [];
  final List<GradeRecord> _grades = [];
  int _nextId = 1;

  bool _canRead(String userId, UserRole role, String studentId) =>
      role != UserRole.student || userId == studentId;

  @override
  Future<List<AttendanceRecord>> attendance({
    required String userId,
    required UserRole role,
  }) async {
    final result =
        _attendance
            .where((record) => _canRead(userId, role, record.studentId))
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    if (role == UserRole.student && result.any((r) => r.studentId != userId)) {
      throw const RecordsPermissionException();
    }
    return result;
  }

  @override
  Future<void> saveAttendance({
    required AttendanceRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    if (actorRole == UserRole.student) {
      throw const RecordsPermissionException();
    }
    validateAttendanceRecord(record);
    final index = _attendance.indexWhere(
      (item) =>
          item.classId == record.classId &&
          item.studentId == record.studentId &&
          dateKey(item.date) == dateKey(record.date) &&
          item.subjectId == record.subjectId &&
          item.period == record.period,
    );
    final value = AttendanceRecord(
      id: index >= 0 ? _attendance[index].id : _nextId++,
      classId: record.classId,
      studentId: record.studentId,
      date: DateTime(record.date.year, record.date.month, record.date.day),
      subjectId: record.subjectId,
      period: record.period,
      status: record.status,
      recordedBy: actorId,
      note: record.note,
    );
    if (index >= 0) {
      _attendance[index] = value;
    } else {
      _attendance.add(value);
    }
  }

  @override
  Future<void> deleteAttendance({
    required String classId,
    required String studentId,
    required DateTime date,
    required String subjectId,
    required int period,
    required UserRole actorRole,
  }) async {
    if (actorRole == UserRole.student) {
      throw const RecordsPermissionException();
    }
    _attendance.removeWhere(
      (item) =>
          item.classId == classId &&
          item.studentId == studentId &&
          dateKey(item.date) == dateKey(date) &&
          item.subjectId == subjectId &&
          item.period == period,
    );
  }

  @override
  Future<List<GradeRecord>> grades({
    required String userId,
    required UserRole role,
  }) async {
    final result =
        _grades
            .where((record) => _canRead(userId, role, record.studentId))
            .toList()
          ..sort((a, b) => a.subjectId.compareTo(b.subjectId));
    return result;
  }

  @override
  Future<void> saveGrade({
    required GradeRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    if (actorRole == UserRole.student) {
      throw const RecordsPermissionException();
    }
    validateGradeRecord(record);
    final index = _grades.indexWhere(
      (item) =>
          item.classId == record.classId &&
          item.studentId == record.studentId &&
          item.subjectId == record.subjectId &&
          sameGradeTerm(item.term, record.term),
    );
    final value = GradeRecord(
      id: index >= 0 ? _grades[index].id : _nextId++,
      classId: record.classId,
      studentId: record.studentId,
      subjectId: record.subjectId,
      term: record.term,
      score: record.score,
      recordedBy: actorId,
      note: record.note,
    );
    if (index >= 0) {
      _grades[index] = value;
    } else {
      _grades.add(value);
    }
  }
}
