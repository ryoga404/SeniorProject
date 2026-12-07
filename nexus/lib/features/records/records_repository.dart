import '../auth/user.dart';
import 'records.dart';

class RecordsPermissionException implements Exception {
  const RecordsPermissionException();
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
    final result = _attendance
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
    final result = _grades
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
    if (actorRole == UserRole.student || record.score < 0 || record.score > 100) {
      throw const RecordsPermissionException();
    }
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
