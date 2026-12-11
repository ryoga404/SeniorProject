import '../features/application/application.dart';
import '../features/application/application_repository.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [ApplicationRepository] 実装。
class ApiApplicationRepository implements ApplicationRepository {
  ApiApplicationRepository(this._client);

  final ApiClient _client;

  Never _rethrowApplication(ApiException e) {
    throw ApplicationPermissionException(e.message);
  }

  @override
  Future<List<ApplicationClassroom>> classrooms({
    bool enabledOnly = true,
  }) async {
    try {
      final data = await _client.getJson(
        '/applications/classrooms',
        query: {'enabledOnly': '$enabledOnly'},
      );
      final list = data['classrooms'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          ApplicationClassroom(
            id: item['id'] as String,
            name: item['name'] as String,
            enabled: item['enabled'] as bool? ?? true,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<ClassroomUsage> classroomUsage() async {
    try {
      final data = await _client.getJson('/applications/classroom-slots');
      return ClassroomUsage(
        approvedSlots: [
          for (final item
              in (data['approvedSlots'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>())
            _parseClassroomSlot(item),
        ],
        blockedSlots: [
          for (final item
              in (data['blockedSlots'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>())
            _parseClassroomSlot(item),
        ],
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<void> saveClassroomBlockedSlots({
    required List<ClassroomTimeSlot> slots,
    required String actorUserId,
  }) async {
    try {
      await _client.putJson(
        '/applications/classroom-slots',
        body: {
          'blockedSlots': [
            for (final slot in slots)
              {
                'classroomId': slot.classroomId,
                'usageDate': slot.usageDate,
                'startMinute': slot.startMinute,
                'endMinute': slot.endMinute,
              },
          ],
        },
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  ClassroomTimeSlot _parseClassroomSlot(Map<String, dynamic> item) =>
      ClassroomTimeSlot(
        classroomId: item['classroomId'] as String,
        usageDate: item['usageDate'] as String,
        startMinute: (item['startMinute'] as num).toInt(),
        endMinute: (item['endMinute'] as num).toInt(),
      );

  @override
  Future<ApplicationClassroom> addClassroom({
    required String name,
    required String createdBy,
  }) async {
    validateApplicationClassroomName(name);
    try {
      final data = await _client.postJson(
        '/applications/classrooms',
        body: {'name': name},
      );
      final c = data['classroom'] as Map<String, dynamic>;
      return ApplicationClassroom(
        id: c['id'] as String,
        name: c['name'] as String,
        enabled: c['enabled'] as bool? ?? true,
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<void> disableClassroom(String classroomId) async {
    try {
      await _client.deleteJson(
        '/applications/classrooms/${Uri.encodeComponent(classroomId)}',
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  }) async {
    try {
      final params = <String, String>{
        'applicantUserId': ?applicantUserId,
        if (pendingOnly) 'pendingOnly': 'true',
      };
      final data = await _client.getJson('/applications', query: params);
      final list = data['applications'] as List<dynamic>? ?? const [];
      return [for (final item in list.cast<Map<String, dynamic>>()) _parse(item)];
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<StudentApplication?> findById(String id) async {
    try {
      final data = await _client.getJson(
        '/applications/${Uri.encodeComponent(id)}',
      );
      final app = data['application'] as Map<String, dynamic>?;
      return app == null ? null : _parse(app);
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<StudentApplication> submit({
    required String applicantUserId,
    required String type,
    required Map<String, String> payload,
    String? applicationId,
  }) async {
    validateApplicationPayload(payload);
    try {
      final data = await _client.postJson(
        '/applications',
        body: {
          'type': type,
          'payload': payload,
          'applicationId': ?applicationId,
        },
      );
      return _parse(data['application'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<void> withdraw({
    required String applicationId,
    required String applicantUserId,
  }) async {
    try {
      await _client.postJson(
        '/applications/${Uri.encodeComponent(applicationId)}/withdraw',
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<ApprovalRoute> approvalRoute(String typeId) async {
    try {
      final data = await _client.getJson(
        '/applications/routes/${Uri.encodeComponent(typeId)}',
      );
      final r = data['route'] as Map<String, dynamic>;
      final steps = (r['steps'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(
            (s) => ApprovalRouteStep(
              step: (s['step'] as num).toInt(),
              roleIds: [
                for (final rid in (s['roleIds'] as List<dynamic>? ?? const []))
                  rid as String,
              ],
            ),
          )
          .toList();
      return ApprovalRoute(
        typeId: r['typeId'] as String,
        version: (r['version'] as num).toInt(),
        steps: steps,
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<void> saveApprovalRoute({
    required String typeId,
    required List<List<String>> stepRoles,
    required String actorUserId,
  }) async {
    try {
      await _client.putJson(
        '/applications/routes/${Uri.encodeComponent(typeId)}',
        body: {'stepRoles': stepRoles},
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<int?> approve({
    required String applicationId,
    required String reviewerUserId,
  }) async {
    try {
      final data = await _client.postJson(
        '/applications/${Uri.encodeComponent(applicationId)}/approve',
      );
      final sync = data['attendanceSync'];
      if (sync is Map<String, dynamic>) {
        return (sync['updatedCount'] as num?)?.toInt();
      }
      return null;
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  @override
  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  }) async {
    validateRejectionReason(reason);
    try {
      await _client.postJson(
        '/applications/${Uri.encodeComponent(applicationId)}/reject',
        body: {'reason': reason},
      );
    } on ApiException catch (e) {
      _rethrowApplication(e);
    }
  }

  static StudentApplication _parse(Map<String, dynamic> map) {
    final rawPayload = map['payload'] as Map<String, dynamic>? ?? const {};
    final nextRolesRaw = map['nextStepRoleIds'] as List<dynamic>?;
    final reviewedAtRaw = map['reviewedAt'] as String?;
    return StudentApplication(
      id: map['id'] as String,
      applicantUserId: map['applicantUserId'] as String,
      type: map['type'] as String,
      payload: rawPayload.map((k, v) => MapEntry(k, '$v')),
      status: ApplicationStatus.fromDbValue(map['status'] as String),
      submittedAt: parseApiDateTime(map['submittedAt'] as String),
      updatedAt: parseApiDateTime(map['updatedAt'] as String),
      reviewerUserId: map['reviewerUserId'] as String?,
      reviewedAt:
          reviewedAtRaw == null ? null : parseApiDateTime(reviewedAtRaw),
      rejectionReason: (map['rejectionReason'] as String?) ?? '',
      approvedSteps: (map['approvedSteps'] as num?)?.toInt() ?? 0,
      requiredSteps: (map['requiredSteps'] as num?)?.toInt() ?? 1,
      revision: (map['revision'] as num?)?.toInt() ?? 1,
      nextStepRoleIds:
          nextRolesRaw == null ? null : {for (final r in nextRolesRaw) '$r'},
      approverUserIds: [
        for (final u in (map['approverUserIds'] as List<dynamic>? ?? const []))
          '$u',
      ],
    );
  }
}
