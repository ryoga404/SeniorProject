import 'package:sqflite/sqflite.dart';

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
          item.term == record.term,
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

class SqfliteAcademicRecordsRepository implements AcademicRecordsRepository {
  SqfliteAcademicRecordsRepository(this._db);

  final Database _db;

  void _requireStaff(UserRole role) {
    if (role == UserRole.student) throw const RecordsPermissionException();
  }

  @override
  Future<List<AttendanceRecord>> attendance({
    required String userId,
    required UserRole role,
  }) async {
    final rows = await _db.query(
      'attendance_records',
      where: role == UserRole.student ? 'student_id = ?' : null,
      whereArgs: role == UserRole.student ? [userId] : null,
      orderBy: 'date DESC, period ASC, attendance_id DESC',
    );
    return [for (final row in rows) _attendanceFromRow(row)];
  }

  @override
  Future<void> saveAttendance({
    required AttendanceRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    _requireStaff(actorRole);
    await _db.insert(
      'attendance_records',
      {
        'class_id': record.classId,
        'student_id': record.studentId,
        'date': dateKey(record.date),
        'subject_id': record.subjectId,
        'period': record.period,
        'status': record.status.name,
        'note': record.note,
        'recorded_by': actorId,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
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
    _requireStaff(actorRole);
    await _db.delete(
      'attendance_records',
      where:
          'class_id = ? AND student_id = ? AND date = ? AND subject_id = ? AND period = ?',
      whereArgs: [classId, studentId, dateKey(date), subjectId, period],
    );
  }

  @override
  Future<List<GradeRecord>> grades({
    required String userId,
    required UserRole role,
  }) async {
    final rows = await _db.query(
      'grade_records',
      where: role == UserRole.student ? 'student_id = ?' : null,
      whereArgs: role == UserRole.student ? [userId] : null,
      orderBy: 'subject_id ASC, term ASC',
    );
    return [for (final row in rows) _gradeFromRow(row)];
  }

  @override
  Future<void> saveGrade({
    required GradeRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    _requireStaff(actorRole);
    if (record.score < 0 || record.score > 100) {
      throw const RecordsPermissionException();
    }
    await _db.insert(
      'grade_records',
      {
        'class_id': record.classId,
        'student_id': record.studentId,
        'subject_id': record.subjectId,
        'term': record.term,
        'score': record.score,
        'note': record.note,
        'recorded_by': actorId,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static AttendanceRecord _attendanceFromRow(Map<String, Object?> row) =>
      AttendanceRecord(
        id: row['attendance_id']! as int,
        classId: row['class_id']! as String,
        studentId: row['student_id']! as String,
        date: DateTime.parse(row['date']! as String),
        subjectId: row['subject_id']! as String,
        period: row['period']! as int,
        status: AttendanceStatus.values.byName(row['status']! as String),
        note: row['note']! as String,
        recordedBy: row['recorded_by']! as String,
      );

  static GradeRecord _gradeFromRow(Map<String, Object?> row) => GradeRecord(
        id: row['grade_id']! as int,
        classId: row['class_id']! as String,
        studentId: row['student_id']! as String,
        subjectId: row['subject_id']! as String,
        term: row['term']! as String,
        score: row['score']! as int,
        note: row['note']! as String,
        recordedBy: row['recorded_by']! as String,
      );
}
