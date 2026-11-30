import 'package:sqflite/sqflite.dart';

import '../../database/application_detail_mapper.dart';
import 'application.dart';
import 'application_repository.dart';

/// 申請を端末内のSQLite（sqflite）に保存する実装。ER図（ER_v6）の構成で持つ。
///
/// - applications（申請(基幹)）: 種類に関係ない共通項目と、状態・承認次数
/// - 入力値は種類ごとの明細テーブル（[ApplicationDetailMapper] が `Map<String, String>` と行き来させる）
/// - application_approvals（次数ごとの承認）/ application_history（追記のみの履歴）
///
/// 承認は多段。必要次数・ルート版は提出時に固定し、承認できるのは「次の次数」のロールを持つ人だけ。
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

  /// 取り下げ。ER図どおり行は消さず、状態を withdrawn にして履歴に残す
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
    final now = _now().toIso8601String();
    await _db.transaction((txn) async {
      await txn.update(
        'applications',
        {'status': ApplicationStatus.withdrawn.dbValue, 'updated_at': now},
        where: 'application_id = ?',
        whereArgs: [applicationId],
      );
      await _addHistory(
        txn,
        applicationId: applicationId,
        action: 'withdraw',
        actorUserId: applicantUserId,
        revision: current.revision,
        at: now,
      );
    });
  }

  /// 一覧。取り下げた申請は出さない（[findById] では読める）
  @override
  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  }) async {
    final clauses = <String>["status <> 'withdrawn'"];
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
      where: clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'updated_at DESC',
    );
    return [for (final row in rows) await _fromRow(_db, row)];
  }

  @override
  Future<StudentApplication?> findById(String id) async {
    final rows = await _db.query(
      'applications',
      where: 'application_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(_db, rows.first);
  }

  @override
  Future<StudentApplication> submit({
    required String applicantUserId,
    required String type,
    required Map<String, String> payload,
    String? applicationId,
  }) async {
    final now = _now().toIso8601String();
    final id = applicationId ?? _newId(_now());
    await _db.transaction((txn) async {
      final typeId = await _resolveType(txn, type);
      final existing = await txn.query(
        'applications',
        where: 'application_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isEmpty) {
        await _ensureClassroomSlotAvailable(txn, payload, id);
        final route = await _currentRoute(txn, typeId);
        await txn.insert('applications', {
          'application_id': id,
          'type_id': typeId,
          'applicant_user_id': applicantUserId,
          'class_id': await _classOf(txn, applicantUserId),
          'status': ApplicationStatus.pending.dbValue,
          'approved_steps': 0,
          'required_steps': route.requiredSteps,
          'route_version': route.version,
          'revision': 1,
          'created_at': now,
          'submitted_at': now,
          'updated_at': now,
        });
        await ApplicationDetailMapper.write(
          txn,
          applicationId: id,
          type: typeId,
          payload: payload,
        );
        await _addHistory(
          txn,
          applicationId: id,
          action: 'submit',
          actorUserId: applicantUserId,
          revision: 1,
          at: now,
        );
        return;
      }
      final current = await _fromRow(txn, existing.first);
      if (current.applicantUserId != applicantUserId) {
        throw const ApplicationPermissionException('本人の申請だけ編集できます');
      }
      if (!current.canApplicantEdit) {
        throw const ApplicationPermissionException('承認済みの申請は編集できません');
      }
      await _ensureClassroomSlotAvailable(txn, payload, id);
      // 編集して再提出すると版が上がり、承認はやり直し（必要次数・ルート版は、再提出の時点のものに固定し直す）
      final route = await _currentRoute(txn, typeId);
      final revision = current.revision + 1;
      await txn.delete(
        'application_approvals',
        where: 'application_id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'applications',
        {
          'type_id': typeId,
          'status': ApplicationStatus.pending.dbValue,
          'approved_steps': 0,
          'required_steps': route.requiredSteps,
          'route_version': route.version,
          'revision': revision,
          'submitted_at': now,
          'updated_at': now,
        },
        where: 'application_id = ?',
        whereArgs: [id],
      );
      await ApplicationDetailMapper.write(
        txn,
        applicationId: id,
        type: typeId,
        payload: payload,
      );
      await _addHistory(
        txn,
        applicationId: id,
        action: 'edit',
        actorUserId: applicantUserId,
        revision: revision,
        at: now,
      );
    });
    return (await findById(id))!;
  }

  /// 申請種別マスタにある種別ID。無い種類は「その他」にする
  Future<String> _resolveType(DatabaseExecutor db, String type) async {
    final rows = await db.query(
      'application_types',
      columns: ['type_id'],
      where: 'type_id = ?',
      whereArgs: [type],
      limit: 1,
    );
    return rows.isEmpty ? 'other' : type;
  }

  /// 種別の現在の承認ルート（版と必要次数）。無ければ1段階
  Future<({int version, int requiredSteps})> _currentRoute(
    DatabaseExecutor db,
    String typeId,
  ) async {
    final rows = await db.rawQuery(
      'SELECT t.current_route_version AS version, v.required_steps AS required_steps '
      'FROM application_types t '
      'LEFT JOIN approval_route_versions v '
      'ON v.type_id = t.type_id AND v.route_version = t.current_route_version '
      'WHERE t.type_id = ?',
      [typeId],
    );
    if (rows.isEmpty) return (version: 1, requiredSteps: 1);
    return (
      version: rows.first['version']! as int,
      requiredSteps: (rows.first['required_steps'] as int?) ?? 1,
    );
  }

  /// 申請時のクラス。クラスのメンバー（学生）なら、その（先頭の）クラス。無ければ NULL
  Future<String?> _classOf(DatabaseExecutor db, String userId) async {
    final rows = await db.query(
      'class_members',
      columns: ['class_id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'added_at',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['class_id'] as String?;
  }

  Future<void> _addHistory(
    DatabaseExecutor db, {
    required String applicationId,
    required String action,
    required String actorUserId,
    required int revision,
    required String at,
    int? step,
    String comment = '',
  }) async {
    await db.insert('application_history', {
      'application_id': applicationId,
      'action': action,
      'actor_user_id': actorUserId,
      'step': step,
      'revision': revision,
      'comment': comment,
      'recorded_at': at,
    });
  }

  /// 教室使用届は、同じ教室・日付で承認済みの時間帯と重ならないこと
  Future<void> _ensureClassroomSlotAvailable(
    DatabaseExecutor db,
    Map<String, String> payload,
    String applicationId,
  ) async {
    if (payload['classroomId'] == null) return;
    final classroomId = payload['classroomId']!;
    final date = payload['usageDate'];
    final start = ApplicationDetailMapper.startMinute(payload);
    final end = ApplicationDetailMapper.endMinute(payload);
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
    final conflicts = await db.rawQuery(
      'SELECT 1 FROM classroom_requests c '
      'JOIN applications a ON a.application_id = c.application_id '
      "WHERE a.type_id = 'classroom' AND a.status = 'approved' "
      'AND a.application_id <> ? AND c.classroom_id = ? AND c.usage_date = ? '
      'AND c.start_minute < ? AND c.end_minute > ? LIMIT 1',
      [applicationId, classroomId, date, end, start],
    );
    if (conflicts.isNotEmpty) {
      throw const ApplicationPermissionException('指定した教室の時間帯は予約済みです');
    }
  }

  @override
  Future<void> approve({
    required String applicationId,
    required String reviewerUserId,
  }) => _review(
    applicationId: applicationId,
    reviewerUserId: reviewerUserId,
    approve: true,
  );

  @override
  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  }) => _review(
    applicationId: applicationId,
    reviewerUserId: reviewerUserId,
    approve: false,
    reason: reason,
  );

  Future<void> _review({
    required String applicationId,
    required String reviewerUserId,
    required bool approve,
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
    final roleId = reviewers.first['role']! as String;
    if (roleId == 'student') {
      throw const ApplicationPermissionException('教師以上の権限が必要です');
    }
    final now = _now().toIso8601String();
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'applications',
        where: 'application_id = ?',
        whereArgs: [applicationId],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['status'] != 'pending') {
        throw const ApplicationPermissionException('申請中の申請だけを審査できます');
      }
      final row = rows.first;
      final step = (row['approved_steps']! as int) + 1;
      final revision = row['revision']! as int;
      // 次の次数を担当するロールか（承認ルートの定義）
      final allowed = await txn.query(
        'approval_route_steps',
        columns: ['role_id'],
        where: 'type_id = ? AND route_version = ? AND step = ? AND role_id = ?',
        whereArgs: [row['type_id'], row['route_version'], step, roleId],
        limit: 1,
      );
      if (allowed.isEmpty) {
        throw const ApplicationPermissionException('この種類の申請を審査する権限がありません');
      }
      // 同じ人が、この申請の別の次数をすでに承認しているときは、次の次数を審査できない
      final already = await txn.query(
        'application_approvals',
        columns: ['step'],
        where: 'application_id = ? AND approver_user_id = ?',
        whereArgs: [applicationId, reviewerUserId],
        limit: 1,
      );
      if (already.isNotEmpty) {
        throw const ApplicationPermissionException(
          'この申請はすでにあなたが承認しています。次の次数は別の人が審査してください',
        );
      }
      if (approve) {
        await txn.insert('application_approvals', {
          'application_id': applicationId,
          'step': step,
          'approver_user_id': reviewerUserId,
          'approved_revision': revision,
          'approved_at': now,
          'comment': '',
        });
        final done = step >= (row['required_steps']! as int);
        await txn.update(
          'applications',
          {
            'approved_steps': step,
            'status': (done ? ApplicationStatus.approved : ApplicationStatus.pending)
                .dbValue,
            'updated_at': now,
          },
          where: 'application_id = ?',
          whereArgs: [applicationId],
        );
      } else {
        await txn.update(
          'applications',
          {'status': ApplicationStatus.rejected.dbValue, 'updated_at': now},
          where: 'application_id = ?',
          whereArgs: [applicationId],
        );
      }
      await _addHistory(
        txn,
        applicationId: applicationId,
        action: approve ? 'approve' : 'reject',
        actorUserId: reviewerUserId,
        step: step,
        revision: revision,
        comment: approve ? '' : reason.trim(),
        at: now,
      );
    });
  }

  /// 申請種別 [typeId] の現在の承認ルート（次数ごとの承認できるロール）
  @override
  Future<ApprovalRoute> approvalRoute(String typeId) async {
    final types = await _db.query(
      'application_types',
      columns: ['current_route_version'],
      where: 'type_id = ?',
      whereArgs: [typeId],
      limit: 1,
    );
    if (types.isEmpty) {
      throw const ApplicationPermissionException('申請種別が見つかりません');
    }
    final version = types.first['current_route_version']! as int;
    final rows = await _db.query(
      'approval_route_steps',
      where: 'type_id = ? AND route_version = ?',
      whereArgs: [typeId, version],
      orderBy: 'step, role_id',
    );
    final byStep = <int, List<String>>{};
    for (final row in rows) {
      byStep
          .putIfAbsent(row['step']! as int, () => <String>[])
          .add(row['role_id']! as String);
    }
    final steps = [
      for (final step in (byStep.keys.toList()..sort()))
        ApprovalRouteStep(step: step, roleIds: byStep[step]!),
    ];
    return ApprovalRoute(typeId: typeId, version: version, steps: steps);
  }

  /// 承認ルートを変える（管理者だけ）。新しい版として保存し、提出済みの申請は提出時の版のまま進む
  @override
  Future<void> saveApprovalRoute({
    required String typeId,
    required List<List<String>> stepRoles,
    required String actorUserId,
  }) async {
    final actors = await _db.query(
      'users',
      columns: ['role'],
      where: 'user_id = ?',
      whereArgs: [actorUserId],
      limit: 1,
    );
    if (actors.isEmpty || actors.first['role'] != 'admin') {
      throw const ApplicationPermissionException('承認ルートを変更できるのは管理者だけです');
    }
    validateApprovalRouteSteps(stepRoles);
    final now = _now();
    await _db.transaction((txn) async {
      final types = await txn.query(
        'application_types',
        columns: ['type_id'],
        where: 'type_id = ?',
        whereArgs: [typeId],
        limit: 1,
      );
      if (types.isEmpty) {
        throw const ApplicationPermissionException('申請種別が見つかりません');
      }
      final latest = await txn.rawQuery(
        'SELECT MAX(route_version) AS version FROM approval_route_versions '
        'WHERE type_id = ?',
        [typeId],
      );
      final version = ((latest.first['version'] as int?) ?? 0) + 1;
      await txn.insert('approval_route_versions', {
        'type_id': typeId,
        'route_version': version,
        'required_steps': stepRoles.length,
        'effective_from': now.toIso8601String().substring(0, 10),
      });
      for (var i = 0; i < stepRoles.length; i++) {
        for (final roleId in stepRoles[i].toSet()) {
          await txn.insert('approval_route_steps', {
            'type_id': typeId,
            'route_version': version,
            'step': i + 1,
            'role_id': roleId,
            'scope': 'ALL',
          });
        }
      }
      await txn.update(
        'application_types',
        {'current_route_version': version},
        where: 'type_id = ?',
        whereArgs: [typeId],
      );
    });
  }

  /// 行から申請を作る。入力値は明細テーブルから、確認者・却下理由は、現在の版の最後の承認・却下の履歴から求める
  Future<StudentApplication> _fromRow(
    DatabaseExecutor db,
    Map<String, Object?> row,
  ) async {
    final id = row['application_id']! as String;
    final type = row['type_id']! as String;
    final revision = row['revision']! as int;
    final status = ApplicationStatus.fromDbValue(row['status']! as String);
    final payload = await ApplicationDetailMapper.read(
      db,
      applicationId: id,
      type: type,
    );
    final reviews = await db.query(
      'application_history',
      where: "application_id = ? AND revision = ? AND action IN ('approve', 'reject')",
      whereArgs: [id, revision],
      orderBy: 'history_id DESC',
      limit: 1,
    );
    final review = reviews.isEmpty ? null : reviews.first;
    final rejected = status == ApplicationStatus.rejected;
    final approvedSteps = row['approved_steps']! as int;
    // 申請中のときだけ、次の次数を承認できるロール（提出時のルート版の定義）
    Set<String>? nextStepRoleIds;
    if (status == ApplicationStatus.pending) {
      final nextRoles = await db.query(
        'approval_route_steps',
        columns: ['role_id'],
        where: 'type_id = ? AND route_version = ? AND step = ?',
        whereArgs: [type, row['route_version'], approvedSteps + 1],
      );
      nextStepRoleIds = {for (final r in nextRoles) r['role_id']! as String};
    }
    // これまでに承認した人（承認した次数の順）。編集して再提出すると承認は消える
    final approvals = await db.query(
      'application_approvals',
      columns: ['approver_user_id'],
      where: 'application_id = ?',
      whereArgs: [id],
      orderBy: 'step',
    );
    return StudentApplication(
      id: id,
      applicantUserId: row['applicant_user_id']! as String,
      type: type,
      payload: payload,
      status: status,
      submittedAt: DateTime.parse(
        (row['submitted_at'] ?? row['created_at'])! as String,
      ),
      updatedAt: DateTime.parse(row['updated_at']! as String),
      reviewerUserId: review?['actor_user_id'] as String?,
      reviewedAt: review == null
          ? null
          : DateTime.parse(review['recorded_at']! as String),
      rejectionReason: rejected && review != null
          ? (review['comment'] as String?) ?? ''
          : '',
      approvedSteps: approvedSteps,
      requiredSteps: row['required_steps']! as int,
      revision: revision,
      nextStepRoleIds: nextStepRoleIds,
      approverUserIds: [
        for (final a in approvals) a['approver_user_id']! as String,
      ],
    );
  }

  String _newId(DateTime now) => 'application-${now.microsecondsSinceEpoch}';
}
