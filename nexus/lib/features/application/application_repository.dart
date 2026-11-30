import 'application.dart';

class ApplicationPermissionException implements Exception {
  const ApplicationPermissionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 承認ルートの次数ごとのロール [stepRoles] が正しいか検査する（保存先を問わず共通）。
/// 次数は1つ以上で [kMaxApprovalSteps] 以下、各次数にロールを1つ以上、ロールは [kApprovalRouteRoles] のもの。
void validateApprovalRouteSteps(List<List<String>> stepRoles) {
  if (stepRoles.isEmpty) {
    throw const ApplicationPermissionException('承認の次数は1つ以上必要です');
  }
  if (stepRoles.length > kMaxApprovalSteps) {
    throw const ApplicationPermissionException(
      '承認の次数は$kMaxApprovalSteps次までです',
    );
  }
  final allowed = {for (final role in kApprovalRouteRoles) role.dbValue};
  for (final roles in stepRoles) {
    if (roles.isEmpty) {
      throw const ApplicationPermissionException(
        '各次数に、承認できるロールを1つ以上選んでください',
      );
    }
    if (roles.any((role) => !allowed.contains(role))) {
      throw const ApplicationPermissionException('承認ルートに設定できないロールが含まれています');
    }
  }
}

abstract interface class ApplicationRepository {
  Future<List<ApplicationClassroom>> classrooms({bool enabledOnly = true});

  Future<ApplicationClassroom> addClassroom({
    required String name,
    required String createdBy,
  });

  /// 教室の利用を止める（以後、申請フォームの選択肢に出ない）。承認済みの予約は残る
  Future<void> disableClassroom(String classroomId);

  Future<List<StudentApplication>> find({
    String? applicantUserId,
    bool pendingOnly = false,
  });

  Future<StudentApplication?> findById(String id);

  Future<StudentApplication> submit({
    required String applicantUserId,
    required String type,
    required Map<String, String> payload,
    String? applicationId,
  });

  /// 本人が、申請中・却下済みの申請を取り下げる（削除する）。承認済みは取り下げられない
  Future<void> withdraw({
    required String applicationId,
    required String applicantUserId,
  });

  /// 申請種別 [typeId] の現在の承認ルート（次数ごとの承認できるロール）
  Future<ApprovalRoute> approvalRoute(String typeId);

  /// 申請種別 [typeId] の承認ルートを変える（管理者だけ）。[stepRoles] は次数の順（1次, 2次, …）に、
  /// その次数を承認できるロールの一覧。新しい版として保存し、提出済みの申請は提出時の版のまま進む。
  /// 次数は1つ以上、各次数にロールは1つ以上が必要
  Future<void> saveApprovalRoute({
    required String typeId,
    required List<List<String>> stepRoles,
    required String actorUserId,
  });

  /// 承認する。多段承認では「次の次数」を担当するロールの人だけが承認でき、
  /// 必要な次数がすべて承認されると承認済みになる。同じ人は2つの次数を続けて承認できない
  Future<void> approve({
    required String applicationId,
    required String reviewerUserId,
  });

  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  });
}
