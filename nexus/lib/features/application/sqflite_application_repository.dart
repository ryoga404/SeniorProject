import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../features/auth/user.dart';
import 'application.dart';
import 'application_repository.dart';

class SqfliteApplicationRepository implements ApplicationRepository {
  SqfliteApplicationRepository(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  @override
  Future<List<ApplicationClassroom>> classrooms({
    bool enabledOnly = true,
  }) async {
    final rows = await _db.query(
      'application_classrooms',
      where: enabledOnly ? 'enabled = 1' : null,
      orderBy: 'name',
    );
    return [
      for (final row in rows)
        ApplicationClassroom(
          id: row['classroom_id']! as String,
          name: row['name']! as String,
          enabled: row['enabled']! as int == 1,
        ),
    ];
  }

  @override
  Future<ApplicationClassroom> addClassroom({
    required String name,
    required String createdBy,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ApplicationPermissionException('教室名を入力してください');
    }
    final id = 'classroom-${_now().microsecondsSinceEpoch}';
    try {
      await _db.insert('application_classrooms', {
        'classroom_id': id,
        'name': trimmed,
        'enabled': 1,
        'created_at': _now().toIso8601String(),
        'created_by': createdBy,
      });
    } on DatabaseException catch (error) {
      if (error.toString().contains('UNIQUE')) {
        throw ApplicationPermissionException('教室「$trimmed」は既に登録されています');
      }
      rethrow;
    }
    return ApplicationClassroom(id: id, name: trimmed);
  }

  @override
  Future<void> disableClassroom(String classroomId) async {
    final updated = await _db.update(
      'application_classrooms',
      {'enabled': 0},
      where: 'classroom_id = ?',
      whereArgs: [classroomId],
    );
    if (updated == 0) {
      throw const ApplicationPermissionException('教室が見つかりません');
    }
  }

  @override
  Future<void> withdraw({
    required String applicationId,
    required String applicantUserId,
  }) async {
    final current = await findById(applicationId);
    if (current == null) {
      throw const ApplicationPermissionException('申請が見つかりません');
    }
    if (current.applicantUserId != applicantUserId) {
      throw const ApplicationPermissionException('本人の申請だけ取り下げられます');
    }
    if (!current.canApplicantEdit) {
      throw const ApplicationPermissionException('承認済みの申請は取り下げられません');
    }
    await _db.delete(
      'applications',
      where: 'application_id = ?',
      whereArgs: [applicationId],
    );
  }

  @override
  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  }) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (applicantUserId != null) {
      clauses.add('applicant_user_id = ?');
      args.add(applicantUserId);
    }
    if (pendingOnly) {
      clauses.add("status = 'pending'");
    }
    final rows = await _db.query(
      'applications',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'updated_at DESC',
    );
    return rows.map(_fromRow).toList();
  }

  @override
  Future<StudentApplication?> findById(String id) async {
    final rows = await _db.query(
      'applications',
      where: 'application_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  @override
  Future<StudentApplication> submit({
    required String applicantUserId,
    required String type,
    required Map<String, String> payload,
    String? applicationId,
  }) async {
    final now = _now();
    final id = applicationId ?? _newId(now);
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'applications',
        where: 'application_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isEmpty) {
        await _ensureClassroomSlotAvailable(txn, payload, id);
        await txn.insert('applications', {
          'application_id': id,
          'applicant_user_id': applicantUserId,
          'type': type,
          'payload': jsonEncode(payload),
          'status': ApplicationStatus.pending.dbValue,
          'submitted_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
          'rejection_reason': '',
        });
        return;
      }
      final current = _fromRow(existing.first);
      if (current.applicantUserId != applicantUserId) {
        throw const ApplicationPermissionException('本人の申請だけ編集できます');
      }
      if (!current.canApplicantEdit) {
        throw const ApplicationPermissionException('承認済みの申請は編集できません');
      }
      await _ensureClassroomSlotAvailable(txn, payload, id);
      await txn.update(
        'applications',
        {
          'type': type,
          'payload': jsonEncode(payload),
          'status': ApplicationStatus.pending.dbValue,
          'updated_at': now.toIso8601String(),
          'reviewer_user_id': null,
          'reviewed_at': null,
          'rejection_reason': '',
        },
        where: 'application_id = ?',
        whereArgs: [id],
      );
    });
    return (await findById(id))!;
  }

  Future<void> _ensureClassroomSlotAvailable(
    DatabaseExecutor db,
    Map<String, String> payload,
    String applicationId,
  ) async {
    if (payload['classroomId'] == null) return;
    final classroomId = payload['classroomId']!;
    final date = payload['usageDate'];
    final start = _startMinute(payload);
    final end = _endMinute(payload);
    if (date == null || start == null || end == null || end <= start) {
      throw const ApplicationPermissionException('教室使用日時と時間帯を正しく入力してください');
    }
    final classroom = await db.query(
      'application_classrooms',
      columns: ['classroom_id'],
      where: 'classroom_id = ? AND enabled = 1',
      whereArgs: [classroomId],
      limit: 1,
    );
    if (classroom.isEmpty) {
      throw const ApplicationPermissionException('利用できる教室を選択してください');
    }
    final rows = await db.query(
      'applications',
      columns: ['application_id', 'payload'],
      where:
          "type = 'classroom' AND status = 'approved' AND application_id != ?",
      whereArgs: [applicationId],
    );
    for (final row in rows) {
      final other =
          jsonDecode(row['payload']! as String) as Map<String, dynamic>;
      if (other['classroomId'] != classroomId || other['usageDate'] != date) {
        continue;
      }
      final otherStart = _startMinute(other);
      final otherEnd = _endMinute(other);
      if (otherStart != null &&
          otherEnd != null &&
          start < otherEnd &&
          end > otherStart) {
        throw const ApplicationPermissionException('指定した教室の時間帯は予約済みです');
      }
    }
  }

  int? _startMinute(Map<String, dynamic> payload) {
    final minute = int.tryParse(payload['startMinute']?.toString() ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['startHour']?.toString() ?? '');
    return hour == null ? null : hour * 60;
  }

  int? _endMinute(Map<String, dynamic> payload) {
    final minute = int.tryParse(payload['endMinute']?.toString() ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['endHour']?.toString() ?? '');
    return hour == null ? null : hour * 60;
  }

  @override
  Future<void> approve({
    required String applicationId,
    required String reviewerUserId,
  }) => _review(
    applicationId: applicationId,
    reviewerUserId: reviewerUserId,
    status: ApplicationStatus.approved,
  );

  @override
  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  }) => _review(
    applicationId: applicationId,
    reviewerUserId: reviewerUserId,
    status: ApplicationStatus.rejected,
    reason: reason,
  );

  Future<void> _review({
    required String applicationId,
    required String reviewerUserId,
    required ApplicationStatus status,
    String reason = '',
  }) async {
    final reviewers = await _db.query(
      'users',
      columns: ['role'],
      where: 'user_id = ?',
      whereArgs: [reviewerUserId],
      limit: 1,
    );
    if (reviewers.isEmpty) {
      throw const ApplicationPermissionException('教師以上の権限が必要です');
    }
    final UserRole role;
    try {
      role = UserRole.fromDbValue(reviewers.first['role']! as String);
    } on ArgumentError {
      throw const ApplicationPermissionException('教師以上の権限が必要です');
    }
    if (role.isStudent) {
      throw const ApplicationPermissionException('教師以上の権限が必要です');
    }
    // 申請の種類ごとの担当（就職・事務・広報）に合っているかを確認する
    final target = await findById(applicationId);
    if (target != null && !canReviewApplication(role, target.type)) {
      throw const ApplicationPermissionException('この種類の申請を審査する権限がありません');
    }
    final updated = await _db.update(
      'applications',
      {
        'status': status.dbValue,
        'reviewer_user_id': reviewerUserId,
        'reviewed_at': _now().toIso8601String(),
        'updated_at': _now().toIso8601String(),
        'rejection_reason': status == ApplicationStatus.rejected
            ? reason.trim()
            : '',
      },
      where: "application_id = ? AND status = 'pending'",
      whereArgs: [applicationId],
    );
    if (updated == 0) {
      throw const ApplicationPermissionException('申請中の申請だけを審査できます');
    }
  }

  StudentApplication _fromRow(Map<String, Object?> row) {
    final rawPayload =
        jsonDecode(row['payload']! as String) as Map<String, dynamic>;
    return StudentApplication(
      id: row['application_id']! as String,
      applicantUserId: row['applicant_user_id']! as String,
      type: row['type']! as String,
      payload: rawPayload.map((key, value) => MapEntry(key, value.toString())),
      status: ApplicationStatus.fromDbValue(row['status']! as String),
      submittedAt: DateTime.parse(row['submitted_at']! as String),
      updatedAt: DateTime.parse(row['updated_at']! as String),
      reviewerUserId: row['reviewer_user_id'] as String?,
      reviewedAt: row['reviewed_at'] == null
          ? null
          : DateTime.parse(row['reviewed_at']! as String),
      rejectionReason: row['rejection_reason']! as String,
    );
  }

  String _newId(DateTime now) => 'application-${now.microsecondsSinceEpoch}';
}
