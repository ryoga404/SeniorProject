import 'dart:convert';

import '../auth/user.dart';

/// 申請の状態（ER図の申請(基幹)の状態。7種類）。
///
/// 提出すると [pending]。承認は多段で、必要な次数がすべて承認されると [approved]。
/// 本人が取り下げると [withdrawn]（行は消さず、状態だけ変える）。承認後に発行・受取がある種別は、
/// 発行で [issued]、受取で [received] になる。
enum ApplicationStatus {
  draft('draft', '下書き'),
  pending('pending', '申請中'),
  approved('approved', '承認'),
  rejected('rejected', '却下'),
  withdrawn('withdrawn', '取り下げ'),
  issued('issued', '発行済'),
  received('received', '受取済');

  const ApplicationStatus(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static ApplicationStatus fromDbValue(String value) =>
      ApplicationStatus.values.firstWhere((status) => status.dbValue == value);
}

class ApplicationType {
  const ApplicationType(this.value, this.label);

  final String value;
  final String label;

  static const all = [
    ApplicationType('late', '遅刻届'),
    ApplicationType('absence', '欠席届'),
    ApplicationType('early_leave', '早退届'),
    ApplicationType('classroom', '教室使用届'),
    ApplicationType('certificate', '各種証明書発行届'),
    ApplicationType('commuting_pass', '学割申請書'),
    ApplicationType('company_event', '会社説明会・受験希望申込書'),
    ApplicationType('bicycle', '自転車登録届'),
    ApplicationType('resume', '履歴書購入申込書'),
    ApplicationType('name_tag', '在校生名札再発行申込書'),
    ApplicationType('leave_of_absence', '休学届'),
    ApplicationType('return_to_school', '復学届'),
    ApplicationType('withdrawal', '退学届'),
  ];

  static ApplicationType fromValue(String value) => all.firstWhere(
    (type) => type.value == value,
    orElse: () => const ApplicationType('other', 'その他の申請'),
  );
}

/// 申請の種類ごとの承認担当（職種）。
///
/// 管理者と、教員（上位・通常）はすべての申請を承認できる。就職・事務の教員は、
/// ここに書かれた種類だけを承認できる。教員（広報）は申請を承認できない。
///
/// ※ 就職・事務の担当分けは仮の割り当て（学校の運用に合わせて調整すること）。
const Map<TeacherLine, Set<String>> kApplicationReviewScope = {
  TeacherLine.career: {'certificate', 'company_event', 'resume'},
  TeacherLine.clerk: {'classroom'},
  TeacherLine.publicity: {},
};

/// [role] の人が、種類 [type] の申請を承認・却下できるか
bool canReviewApplication(UserRole role, String type) {
  if (role.isStudent) return false;
  if (role.isAdmin) return true;
  final line = role.line;
  if (line == null || line == TeacherLine.main) return true;
  return kApplicationReviewScope[line]?.contains(type) ?? false;
}

class StudentApplication {
  const StudentApplication({
    required this.id,
    required this.applicantUserId,
    required this.type,
    required this.payload,
    required this.status,
    required this.submittedAt,
    required this.updatedAt,
    this.reviewerUserId,
    this.reviewedAt,
    this.rejectionReason = '',
    this.approvedSteps = 0,
    this.requiredSteps = 1,
    this.revision = 1,
    this.nextStepRoleIds,
    this.approverUserIds = const [],
  });

  final String id;
  final String applicantUserId;
  final String type;
  final Map<String, String> payload;
  final ApplicationStatus status;
  final DateTime submittedAt;
  final DateTime updatedAt;
  final String? reviewerUserId;
  final DateTime? reviewedAt;
  final String rejectionReason;

  /// 承認済次数（0=未承認）と必要次数。必要次数は提出時に固定される
  final int approvedSteps;
  final int requiredSteps;

  /// 版番号（編集して再提出するごとに +1）
  final int revision;

  /// 次に承認する次数を担当するロール（`UserRole.dbValue`）。申請中でないとき、または承認ルートを
  /// 持たない保存先（メモリ上の実装）では null（そのときは [canReviewApplication] で判断する）
  final Set<String>? nextStepRoleIds;

  /// これまでに承認した人（承認した次数の順）。同じ人が別の次数を続けて承認することはできない
  final List<String> approverUserIds;

  /// 多段承認か（必要次数が2以上）
  bool get isMultiStep => requiredSteps > 1;

  /// 承認の進み具合の表示（例: 「承認 1/2次」）。1段階だけの申請は空文字
  String get approvalProgressLabel =>
      isMultiStep ? '承認 $approvedSteps/$requiredSteps次' : '';

  /// [userId]・[role] の人が、いま（次の次数を）承認・却下できるか
  bool canBeReviewedBy(String userId, UserRole role) {
    if (status != ApplicationStatus.pending) return false;
    if (approverUserIds.contains(userId)) return false;
    // 個別の承認ルートに広報ロールが残っていても、承認不可の方針を優先する。
    if (!canReviewApplication(role, type)) return false;
    final roles = nextStepRoleIds;
    if (roles != null) return roles.contains(role.dbValue);
    return canReviewApplication(role, type);
  }

  String get typeLabel => ApplicationType.fromValue(type).label;
  String get title => payload['title']?.trim() ?? '';
  bool get canApplicantEdit =>
      status == ApplicationStatus.draft ||
      status == ApplicationStatus.pending ||
      status == ApplicationStatus.rejected;

  String get payloadJson => jsonEncode(payload);
}

/// 承認ルートの1つの次数。[roleIds] のいずれかのロールの人が承認できる
class ApprovalRouteStep {
  const ApprovalRouteStep({required this.step, required this.roleIds});

  /// 次数（1から）
  final int step;

  /// この次数を承認できるロール（`UserRole.dbValue`）
  final List<String> roleIds;
}

/// 申請種別の現在の承認ルート（ER図の承認ルート版・定義）。次数の数が必要次数になる。
///
/// ルートを変えると新しい版ができる。すでに提出された申請は、提出時の版のまま進む。
class ApprovalRoute {
  const ApprovalRoute({
    required this.typeId,
    required this.version,
    required this.steps,
  });

  final String typeId;
  final int version;
  final List<ApprovalRouteStep> steps;

  int get requiredSteps => steps.length;
}

/// 承認ルートに設定できるロール（管理者と教員の各職種）
const List<UserRole> kApprovalRouteRoles = [
  UserRole.admin,
  UserRole.seniorTeacher,
  UserRole.teacher,
  UserRole.careerTeacher,
  UserRole.clerkTeacher,
];

/// 承認ルートに設定できる次数の上限（1次〜この次数まで）
const int kMaxApprovalSteps = 5;

class ApplicationClassroom {
  const ApplicationClassroom({
    required this.id,
    required this.name,
    this.enabled = true,
  });

  final String id;
  final String name;
  final bool enabled;
}

/// 教室の承認済み利用または管理者が設定した使用禁止枠。
/// APIでは申請者の情報を含めず、この日時情報だけを共有する。
class ClassroomTimeSlot {
  const ClassroomTimeSlot({
    required this.classroomId,
    required this.usageDate,
    required this.startMinute,
    required this.endMinute,
  });

  final String classroomId;
  final String usageDate;
  final int startMinute;
  final int endMinute;

  bool overlaps(ClassroomTimeSlot other) =>
      classroomId == other.classroomId &&
      usageDate == other.usageDate &&
      startMinute < other.endMinute &&
      endMinute > other.startMinute;
}

class ClassroomUsage {
  const ClassroomUsage({
    this.approvedSlots = const [],
    this.blockedSlots = const [],
  });

  final List<ClassroomTimeSlot> approvedSlots;
  final List<ClassroomTimeSlot> blockedSlots;
}
