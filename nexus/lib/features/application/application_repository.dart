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
