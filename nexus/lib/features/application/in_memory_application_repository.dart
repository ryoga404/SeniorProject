import 'application.dart';
import 'application_repository.dart';

class InMemoryApplicationRepository implements ApplicationRepository {
  final List<StudentApplication> _items = [];
  final List<ApplicationClassroom> _classrooms = [];
  var _nextId = 1;

  @override
  Future<List<ApplicationClassroom>> classrooms({
    bool enabledOnly = true,
  }) async => [
    for (final classroom in _classrooms)
      if (!enabledOnly || classroom.enabled) classroom,
  ];

  @override
  Future<ApplicationClassroom> addClassroom({
    required String name,
    required String createdBy,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ApplicationPermissionException('教室名を入力してください');
    }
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
    _items.removeAt(index);
  }

  @override
  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  }) async => [
    for (final item in _items.reversed)
      if ((applicantUserId == null ||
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
    _ensureClassroomSlotAvailable(payload, applicationId);
    final index = _items.indexWhere((item) => item.id == applicationId);
    if (index >= 0) {
      final current = _items[index];
      if (current.applicantUserId != applicantUserId ||
          !current.canApplicantEdit) {
        throw const ApplicationPermissionException('この申請は編集できません');
      }
      return _items[index] = StudentApplication(
        id: current.id,
        applicantUserId: applicantUserId,
        type: type,
        payload: payload,
        status: ApplicationStatus.pending,
        submittedAt: current.submittedAt,
        updatedAt: now,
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
    );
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
          start < otherEnd &&
          end > otherStart) {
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
  Future<void> approve({
    required String applicationId,
    required String reviewerUserId,
  }) => _review(applicationId, reviewerUserId, ApplicationStatus.approved, '');

  @override
  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  }) => _review(
    applicationId,
    reviewerUserId,
    ApplicationStatus.rejected,
    reason,
  );

  Future<void> _review(
    String id,
    String reviewer,
    ApplicationStatus status,
    String reason,
  ) async {
    final index = _items.indexWhere((item) => item.id == id);
    if (index < 0 || _items[index].status != ApplicationStatus.pending) {
      throw const ApplicationPermissionException('申請中の申請だけを審査できます');
    }
    final current = _items[index];
    _items[index] = StudentApplication(
      id: current.id,
      applicantUserId: current.applicantUserId,
      type: current.type,
      payload: current.payload,
      status: status,
      submittedAt: current.submittedAt,
      updatedAt: DateTime.now(),
      reviewerUserId: reviewer,
      reviewedAt: DateTime.now(),
      rejectionReason: reason,
    );
  }
}
