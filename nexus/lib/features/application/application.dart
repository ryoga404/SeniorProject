import 'dart:convert';

import '../auth/user.dart';

enum ApplicationStatus {
  pending('pending', '申請中'),
  approved('approved', '承認'),
  rejected('rejected', '却下');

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
  ];

  static ApplicationType fromValue(String value) => all.firstWhere(
    (type) => type.value == value,
    orElse: () => const ApplicationType('other', 'その他の申請'),
  );
}

/// 申請の種類ごとの承認担当（職種）。
///
/// 管理者と、教員（上位・通常）はすべての申請を承認できる。就職・事務・広報の教員は、
/// ここに書かれた種類だけを承認できる。担当を変えるときはこの表だけを直す。
///
/// ※ 就職・事務・広報の担当分けは仮の割り当て（学校の運用に合わせて調整すること）。
const Map<TeacherLine, Set<String>> kApplicationReviewScope = {
  TeacherLine.career: {'certificate', 'company_event', 'resume'},
  TeacherLine.clerk: {'certificate', 'commuting_pass', 'bicycle', 'name_tag', 'classroom'},
  TeacherLine.publicity: {'classroom'},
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

  String get typeLabel => ApplicationType.fromValue(type).label;
  String get title => payload['title']?.trim() ?? '';
  bool get canApplicantEdit =>
      status == ApplicationStatus.pending ||
      status == ApplicationStatus.rejected;

  String get payloadJson => jsonEncode(payload);
}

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
