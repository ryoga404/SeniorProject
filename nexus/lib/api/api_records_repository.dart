import '../features/auth/user.dart';
import '../features/records/records.dart';
import '../features/records/records_repository.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [AcademicRecordsRepository] 実装。
class ApiAcademicRecordsRepository implements AcademicRecordsRepository {
  ApiAcademicRecordsRepository(this._client);

  final ApiClient _client;

  Never _rethrowRecords(ApiException e) {
    if (e.code == 'RECORDS_PERMISSION_DENIED' || e.statusCode == 403) {
      throw const RecordsPermissionException();
    }
    throw e;
  }

  @override
  Future<List<AttendanceRecord>> attendance({
    required String userId,
    required UserRole role,
  }) async {
    try {
      final data = await _client.getJson('/records/attendance');
      final list = data['records'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          AttendanceRecord(
            id: (item['id'] as num).toInt(),
            classId: item['classId'] as String,
            studentId: item['studentId'] as String,
            date: parseApiDate(item['date'] as String),
            subjectId: item['subjectId'] as String,
            period: (item['period'] as num).toInt(),
            status: AttendanceStatus.values.byName(item['status'] as String),
            note: (item['note'] as String?) ?? '',
            recordedBy: item['recordedBy'] as String,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRecords(e);
    }
  }

  @override
  Future<void> saveAttendance({
    required AttendanceRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    try {
      validateAttendanceRecord(record);
      await _client.putJson(
        '/records/attendance',
        body: {
          'classId': record.classId,
          'studentId': record.studentId,
          'date': formatApiDate(record.date),
          'subjectId': record.subjectId,
          'period': record.period,
          'status': record.status.name,
          'note': record.note,
        },
      );
    } on ApiException catch (e) {
      _rethrowRecords(e);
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
    try {
      await _client.deleteJson(
        '/records/attendance',
        query: {
          'classId': classId,
          'studentId': studentId,
          'date': formatApiDate(date),
          'subjectId': subjectId,
          'period': '$period',
        },
      );
    } on ApiException catch (e) {
      _rethrowRecords(e);
    }
  }

  @override
  Future<List<GradeRecord>> grades({
    required String userId,
    required UserRole role,
  }) async {
    try {
      final data = await _client.getJson('/records/grades');
      final list = data['records'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          GradeRecord(
            id: (item['id'] as num).toInt(),
            classId: item['classId'] as String,
            studentId: item['studentId'] as String,
            subjectId: item['subjectId'] as String,
            term: item['term'] as String,
            score: (item['score'] as num).toInt(),
            note: (item['note'] as String?) ?? '',
            recordedBy: item['recordedBy'] as String,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowRecords(e);
    }
  }

  @override
  Future<void> saveGrade({
    required GradeRecord record,
    required String actorId,
    required UserRole actorRole,
  }) async {
    try {
      validateGradeRecord(record);
      await _client.putJson(
        '/records/grades',
        body: {
          'classId': record.classId,
          'studentId': record.studentId,
          'subjectId': record.subjectId,
          'term': record.term,
          'score': record.score,
          'note': record.note,
        },
      );
    } on ApiException catch (e) {
      _rethrowRecords(e);
    }
  }
}
