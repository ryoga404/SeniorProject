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

/// 申請の1項目、却下理由、教室名の最大文字数
const int kMaxApplicationFieldLength = 1000;
const int kMaxRejectionReasonLength = 500;
const int kMaxApplicationClassroomNameLength = 50;

/// 'yyyy-MM-dd' 形式の実在する日付（2000〜2100年）か
bool _isRealDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return false;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  // DateTime は 2月30日などを繰り上げるので、元の値と比べる
  final date = DateTime.utc(year, month, day);
  return year >= 2000 &&
      year <= 2100 &&
      date.month == month &&
      date.day == day;
}

/// 申請内容の入力チェック。教室を指定した申請は、使用日と時間帯も確認する
void validateApplicationPayload(Map<String, String> payload) {
  if (payload.values.any((v) => v.length > kMaxApplicationFieldLength)) {
    throw const ApplicationPermissionException(
      '各項目は$kMaxApplicationFieldLength文字以内で入力してください',
    );
  }
  if (payload['classroomId'] == null) return;
  int? minutes(String minuteKey, String hourKey) {
    final minute = int.tryParse(payload[minuteKey] ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload[hourKey] ?? '');
    return hour == null ? null : hour * 60;
  }

  final start = minutes('startMinute', 'startHour');
  final end = minutes('endMinute', 'endHour');
  if (!_isRealDate(payload['usageDate'] ?? '') ||
      start == null ||
      end == null ||
      start < 0 ||
      end > 24 * 60 ||
      end <= start) {
    throw const ApplicationPermissionException('教室使用日時と時間帯を正しく入力してください');
  }
}

void validateApplicationClassroomName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) {
    throw const ApplicationPermissionException('教室名を入力してください');
  }
  if (trimmed.length > kMaxApplicationClassroomNameLength) {
    throw const ApplicationPermissionException(
      '教室名は$kMaxApplicationClassroomNameLength文字以内で入力してください',
    );
  }
}

void validateRejectionReason(String reason) {
  if (reason.length > kMaxRejectionReasonLength) {
    throw const ApplicationPermissionException(
      '却下理由は$kMaxRejectionReasonLength文字以内で入力してください',
    );
  }
}

abstract interface class ApplicationRepository {
  Future<List<ApplicationClassroom>> classrooms({bool enabledOnly = true});

  /// 申請者情報を除いた、承認済み枠と管理者設定の使用禁止枠
  Future<ClassroomUsage> classroomUsage();

  /// 管理者が設定する使用禁止枠をまとめて保存する
  Future<void> saveClassroomBlockedSlots({
    required List<ClassroomTimeSlot> slots,
    required String actorUserId,
  });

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
  /// 必要な次数がすべて承認されると承認済みになる。同じ人は2つの次数を続けて承認できない。
  ///
  /// 欠席届・遅刻届・早退届が最終承認された場合は、出席管理へ反映した件数を返す（それ以外は null）。
  Future<int?> approve({
    required String applicationId,
    required String reviewerUserId,
  });

  Future<void> reject({
    required String applicationId,
    required String reviewerUserId,
    String reason = '',
  });
}
