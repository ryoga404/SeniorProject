import 'application.dart';

class ApplicationPermissionException implements Exception {
  const ApplicationPermissionException(this.message);

  final String message;

  @override
  String toString() => message;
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
