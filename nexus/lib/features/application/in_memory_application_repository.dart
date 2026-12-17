import 'application.dart';
import 'application_repository.dart';

/// メモリ上に保持するだけの申請の保存先（アプリ終了でデータは消える）。
///
/// 多段承認に対応する。承認ルートは種別ごとに持ち、提出した時点のルートを申請ごとに固定する。
/// 審査者のロールはこの保存先では分からないので、承認できる人の絞り込みは
/// 申請の [StudentApplication.nextStepRoleIds]（画面側で判定）に任せる。
/// 管理者だけがルートを変えられる、という検査もできない（AWS API 版で行う）。
class InMemoryApplicationRepository implements ApplicationRepository {
  InMemoryApplicationRepository({this.onApproved});

  /// 最終承認（[ApplicationStatus.approved]）になったときに呼ばれるフック。
  /// 欠席届・遅刻届・早退届の出席管理への反映件数を返す。
  final Future<int?> Function(
    StudentApplication approved,
    String reviewerUserId,
  )?
  onApproved;

  final List<StudentApplication> _items = [];
  final List<ApplicationClassroom> _classrooms = [];
  final List<ClassroomTimeSlot> _blockedClassroomSlots = [];

  /// 種別ごとの承認ルート（次数ごとのロールID）。無い種別は既定のルート（1段階）
  final Map<String, List<List<String>>> _routes = {};
  final Map<String, int> _routeVersions = {};

  /// 提出時点のルート（申請ID → 次数ごとのロールID）
  final Map<String, List<List<String>>> _submittedRoutes = {};
  var _nextId = 1;

  static const Set<String> _twoStepStudentStatusTypes = {
    'leave_of_absence',
    'return_to_school',
    'withdrawal',
  };

  /// 既定の承認ルート: 休学・復学・退学は 2 段階、その他は 1 段階
  List<List<String>> _defaultSteps(String type) {
    if (_twoStepStudentStatusTypes.contains(type)) {
      return const [
        ['admin', 'teacher_senior', 'teacher'],
        ['admin', 'teacher_senior'],
      ];
    }
    return [
      [
        for (final role in kApprovalRouteRoles)
          if (canReviewApplication(role, type)) role.dbValue,
      ],
    ];
  }

  List<List<String>> _stepsFor(String type) =>
      _routes[type] ?? _defaultSteps(type);

  @override
  Future<ApprovalRoute> approvalRoute(String typeId) async {
    final steps = _stepsFor(typeId);
    return ApprovalRoute(
      typeId: typeId,
      version: _routeVersions[typeId] ?? 1,
      steps: [
        for (var i = 0; i < steps.length; i++)
          ApprovalRouteStep(step: i + 1, roleIds: List.of(steps[i])),
      ],
    );
  }

  @override
  Future<void> saveApprovalRoute({
    required String typeId,
    required List<List<String>> stepRoles,
    required String actorUserId,
  }) async {
    validateApprovalRouteSteps(stepRoles);
    _routes[typeId] = [for (final roles in stepRoles) roles.toSet().toList()];
    _routeVersions[typeId] = (_routeVersions[typeId] ?? 1) + 1;
  }

  @override
  Future<List<ApplicationClassroom>> classrooms({
    bool enabledOnly = true,
  }) async => [
    for (final classroom in _classrooms)
      if (!enabledOnly || classroom.enabled) classroom,
  ];

  @override
  Future<ClassroomUsage> classroomUsage() async {
    final approvedSlots = <ClassroomTimeSlot>[];
    for (final item in _items) {
      if (item.type != 'classroom' ||
          item.status != ApplicationStatus.approved) {
        continue;
      }
      final classroomId = item.payload['classroomId'];
      final usageDate = item.payload['usageDate'];
      final start = _startMinute(item.payload);
      final end = _endMinute(item.payload);
      if (classroomId == null ||
          usageDate == null ||
          start == null ||
          end == null ||
          end <= start) {
        continue;
      }
      approvedSlots.add(
        ClassroomTimeSlot(
          classroomId: classroomId,
          usageDate: usageDate,
          startMinute: start,
          endMinute: end,
        ),
      );
    }
    return ClassroomUsage(
      approvedSlots: approvedSlots,
      blockedSlots: List.unmodifiable(_blockedClassroomSlots),
    );
  }

  @override
  Future<void> saveClassroomBlockedSlots({
    required List<ClassroomTimeSlot> slots,
    required String actorUserId,
  }) async {
    final approved = (await classroomUsage()).approvedSlots;
    for (var index = 0; index < slots.length; index++) {
      final slot = slots[index];
      validateApplicationPayload({
        'classroomId': slot.classroomId,
        'usageDate': slot.usageDate,
        'startMinute': '${slot.startMinute}',
        'endMinute': '${slot.endMinute}',
      });
      if (!_classrooms.any((classroom) => classroom.id == slot.classroomId)) {
        throw const ApplicationPermissionException('教室が見つかりません');
      }
      if (approved.any(slot.overlaps)) {
        throw const ApplicationPermissionException('承認済みの利用時間には使用禁止枠を設定できません');
      }
      for (var other = index + 1; other < slots.length; other++) {
        if (slot.overlaps(slots[other])) {
          throw const ApplicationPermissionException('使用禁止枠の時間帯が重複しています');
        }
      }
    }
    _blockedClassroomSlots
      ..clear()
      ..addAll(slots);
  }

  @override
  Future<ApplicationClassroom> addClassroom({
    required String name,
    required String createdBy,
  }) async {
    validateApplicationClassroomName(name);
    final trimmed = name.trim();
    if (_classrooms.any((classroom) => classroom.name == trimmed)) {
      throw ApplicationPermissionException('教室「$trimmed」は既に登録されています');
    }
    final classroom = ApplicationClassroom(
      id: 'classroom-${_classrooms.length + 1}',
      name: trimmed,
    );
    _classrooms.add(classroom);
    return classroom;
  }

  @override
  Future<void> disableClassroom(String classroomId) async {
    final index = _classrooms.indexWhere((c) => c.id == classroomId);
    if (index < 0) {
      throw const ApplicationPermissionException('教室が見つかりません');
    }
    final current = _classrooms[index];
    _classrooms[index] = ApplicationClassroom(
      id: current.id,
      name: current.name,
      enabled: false,
    );
  }

  @override
  Future<void> withdraw({
    required String applicationId,
    required String applicantUserId,
  }) async {
    final index = _items.indexWhere((item) => item.id == applicationId);
    if (index < 0) {
      throw const ApplicationPermissionException('申請が見つかりません');
    }
    final current = _items[index];
    if (current.applicantUserId != applicantUserId) {
      throw const ApplicationPermissionException('本人の申請だけ取り下げられます');
    }
    if (!current.canApplicantEdit) {
      throw const ApplicationPermissionException('承認済みの申請は取り下げられません');
    }
    // ER図どおり、行は消さずに取り下げ済みにする（一覧には出さない）
    _items[index] = StudentApplication(
      id: current.id,
      applicantUserId: current.applicantUserId,
      type: current.type,
      payload: current.payload,
      status: ApplicationStatus.withdrawn,
      submittedAt: current.submittedAt,
      updatedAt: DateTime.now(),
      approvedSteps: current.approvedSteps,
      requiredSteps: current.requiredSteps,
      revision: current.revision,
      approverUserIds: current.approverUserIds,
    );
  }

  @override
  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  }) async => [
    for (final item in _items.reversed)
      if (item.status != ApplicationStatus.withdrawn &&
          (applicantUserId == null ||
              item.applicantUserId == applicantUserId) &&
          (!pendingOnly || item.status == ApplicationStatus.pending))
        item,
  ];

  @override
  Future<StudentApplication?> findById(String id) async {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<StudentApplication> submit({
    required String applicantUserId,
    required String type,
    required Map<String, String> payload,
    String? applicationId,
  }) async {
    final now = DateTime.now();
    validateApplicationPayload(payload);
    _ensureClassroomSlotAvailable(payload, applicationId);
    // 提出（再提出）の時点の承認ルートを、この申請に固定する
    final steps = _stepsFor(type);
    final index = _items.indexWhere((item) => item.id == applicationId);
    if (index >= 0) {
      final current = _items[index];
      if (current.applicantUserId != applicantUserId ||
          !current.canApplicantEdit) {
        throw const ApplicationPermissionException('この申請は編集できません');
      }
      _submittedRoutes[current.id] = steps;
      // 編集して再提出すると版が上がり、承認はやり直し
      return _items[index] = StudentApplication(
        id: current.id,
        applicantUserId: applicantUserId,
        type: type,
        payload: payload,
        status: ApplicationStatus.pending,
        submittedAt: current.submittedAt,
        updatedAt: now,
        approvedSteps: 0,
        requiredSteps: steps.length,
        revision: current.revision + 1,
        nextStepRoleIds: steps.first.toSet(),
      );
    }
    final item = StudentApplication(
      id: 'application-${_nextId++}',
      applicantUserId: applicantUserId,
      type: type,
      payload: payload,
      status: ApplicationStatus.pending,
      submittedAt: now,
      updatedAt: now,
      requiredSteps: steps.length,
      nextStepRoleIds: steps.first.toSet(),
    );
    _submittedRoutes[item.id] = steps;
    _items.add(item);
    return item;
  }

  void _ensureClassroomSlotAvailable(
    Map<String, String> payload,
    String? applicationId,
  ) {
    if (payload['classroomId'] == null) return;
    final classroomId = payload['classroomId']!;
    final date = payload['usageDate'];
    final start = _startMinute(payload);
    final end = _endMinute(payload);
    if (date == null || start == null || end == null || end <= start) {
      throw const ApplicationPermissionException('教室使用日時と時間帯を正しく入力してください');
    }
    if (!_classrooms.any(
      (classroom) => classroom.id == classroomId && classroom.enabled,
    )) {
      throw const ApplicationPermissionException('利用できる教室を選択してください');
    }
    final requested = ClassroomTimeSlot(
      classroomId: classroomId,
      usageDate: date,
      startMinute: start,
      endMinute: end,
    );
    if (_blockedClassroomSlots.any(requested.overlaps)) {
      throw const ApplicationPermissionException('指定した教室の時間帯は使用禁止に設定されています');
    }
    for (final item in _items) {
      if (item.id == applicationId ||
          item.type != 'classroom' ||
          item.status != ApplicationStatus.approved ||
          item.payload['classroomId'] != classroomId ||
          item.payload['usageDate'] != date) {
        continue;
      }
      final otherStart = _startMinute(item.payload);
      final otherEnd = _endMinute(item.payload);
      if (otherStart != null &&
          otherEnd != null &&
          requested.overlaps(
            ClassroomTimeSlot(
              classroomId: classroomId,
              usageDate: date,
              startMinute: otherStart,
              endMinute: otherEnd,
            ),
          )) {
        throw const ApplicationPermissionException('指定した教室の時間帯は予約済みです');
      }
    }
  }

  int? _startMinute(Map<String, String> payload) {
    final minute = int.tryParse(payload['startMinute'] ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['startHour'] ?? '');
    return hour == null ? null : hour * 60;
  }

  int? _endMinute(Map<String, String> payload) {
    final minute = int.tryParse(payload['endMinute'] ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload['endHour'] ?? '');
    return hour == null ? null : hour * 60;
  }

  @override
  Future<int?> approve({
    required String applicationId,
    required String reviewerUserId,
  }) => _review(applicationId, reviewerUserId, true, '');

  @override
  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  }) async {
    validateRejectionReason(reason);
    await _review(applicationId, reviewerUserId, false, reason);
  }

  Future<int?> _review(
    String id,
    String reviewer,
    bool approve,
    String reason,
  ) async {
    final index = _items.indexWhere((item) => item.id == id);
    if (index < 0 || _items[index].status != ApplicationStatus.pending) {
      throw const ApplicationPermissionException('申請中の申請だけを審査できます');
    }
    final current = _items[index];
    if (current.approverUserIds.contains(reviewer)) {
      throw const ApplicationPermissionException(
        'この申請はすでにあなたが承認しています。次の次数は別の人が審査してください',
      );
    }
    final now = DateTime.now();
    if (!approve) {
      _items[index] = StudentApplication(
        id: current.id,
        applicantUserId: current.applicantUserId,
        type: current.type,
        payload: current.payload,
        status: ApplicationStatus.rejected,
        submittedAt: current.submittedAt,
        updatedAt: now,
        reviewerUserId: reviewer,
        reviewedAt: now,
        rejectionReason: reason,
        approvedSteps: current.approvedSteps,
        requiredSteps: current.requiredSteps,
        revision: current.revision,
        approverUserIds: current.approverUserIds,
      );
      return null;
    }
    final steps = current.approvedSteps + 1;
    final done = steps >= current.requiredSteps;
    final route = _submittedRoutes[id] ?? _stepsFor(current.type);
    final updated = StudentApplication(
      id: current.id,
      applicantUserId: current.applicantUserId,
      type: current.type,
      payload: current.payload,
      status: done ? ApplicationStatus.approved : ApplicationStatus.pending,
      submittedAt: current.submittedAt,
      updatedAt: now,
      reviewerUserId: reviewer,
      reviewedAt: now,
      approvedSteps: steps,
      requiredSteps: current.requiredSteps,
      revision: current.revision,
      // 次の次数を担当するロール（承認が出そろったら null）
      nextStepRoleIds: !done && steps < route.length
          ? route[steps].toSet()
          : null,
      approverUserIds: [...current.approverUserIds, reviewer],
    );
    _items[index] = updated;
    if (done) {
      final hook = onApproved;
      if (hook != null) {
        return await hook(updated, reviewer);
      }
    }
    return null;
  }
}
