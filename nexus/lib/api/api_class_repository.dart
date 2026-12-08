import '../features/auth/user.dart';
import '../features/school_class/class_repository.dart';
import '../features/school_class/course.dart';
import '../features/school_class/school_class.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [ClassRepository] 実装。
class ApiClassRepository implements ClassRepository {
  ApiClassRepository(this._client);

  final ApiClient _client;

  Never _rethrowClass(ApiException e) {
    switch (e.code) {
      case 'DUPLICATE_COURSE':
        throw DuplicateCourseException((e.details['courseId'] as String?) ?? '');
      case 'COURSE_NOT_FOUND':
        throw CourseNotFoundException((e.details['courseId'] as String?) ?? '');
      case 'COURSE_YEARS_CONFLICT':
        final c = e.details['course'] as Map<String, dynamic>?;
        final maxGrade = (e.details['maxGrade'] as num?)?.toInt() ?? 1;
        if (c != null) {
          throw CourseYearsConflictException(_parseCourse(c), maxGrade);
        }
        throw ClassRepositoryException(e.message);
      case 'COURSE_IN_USE':
        final c = e.details['course'] as Map<String, dynamic>?;
        if (c != null) throw CourseInUseException(_parseCourse(c));
        throw ClassRepositoryException(e.message);
      case 'DUPLICATE_CLASS':
        throw DuplicateClassException((e.details['classId'] as String?) ?? '');
      case 'DUPLICATE_CLASS_NAME':
        final sc = e.details['schoolClass'] as Map<String, dynamic>?;
        if (sc != null) throw DuplicateClassNameException(_parseClass(sc));
        throw ClassRepositoryException(e.message);
      case 'INVALID_GRADE':
        final c = e.details['course'] as Map<String, dynamic>?;
        if (c != null) throw InvalidGradeException(_parseCourse(c));
        throw ClassRepositoryException(e.message);
      case 'CLASS_CREATION_PERMISSION':
        throw const ClassCreationPermissionException();
      case 'CLASS_EDIT_PERMISSION':
        throw const ClassEditPermissionException();
      case 'CLASS_NOT_FOUND':
        throw ClassNotFoundException((e.details['classId'] as String?) ?? '');
      case 'CLASS_IN_USE':
        throw const ClassInUseException();
      default:
        throw ClassRepositoryException(e.message);
    }
  }

  @override
  Future<List<Course>> courses() async {
    try {
      final data = await _client.getJson('/courses');
      final list = data['courses'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseCourse(item),
      ];
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> addCourse(Course course) async {
    validateCourse(course);
    try {
      await _client.postJson(
        '/courses',
        body: {'id': course.id, 'name': course.name, 'years': course.years},
      );
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> updateCourse(Course course) async {
    validateCourse(course);
    try {
      await _client.putJson(
        '/courses/${Uri.encodeComponent(course.id)}',
        body: {'name': course.name, 'years': course.years},
      );
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> deleteCourse(String id) async {
    try {
      await _client.deleteJson('/courses/${Uri.encodeComponent(id)}');
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<List<SchoolClass>> search(ClassQuery query) async {
    try {
      final params = <String, String>{
        if (query.year != null) 'year': '${query.year}',
        if (query.courseId != null) 'courseId': query.courseId!,
        if (query.grade != null) 'grade': '${query.grade}',
      };
      final data = await _client.getJson('/classes', query: params);
      final list = data['classes'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseClass(item),
      ];
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<SchoolClass?> findById(String id) async {
    try {
      final data = await _client.getJson('/classes/${Uri.encodeComponent(id)}');
      final sc = data['schoolClass'] as Map<String, dynamic>?;
      return sc == null ? null : _parseClass(sc);
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> create(
    SchoolClass schoolClass, {
    String? createdBy,
    UserRole? creatorRole,
  }) async {
    validateNewSchoolClass(schoolClass);
    try {
      await _client.postJson(
        '/classes',
        body: {
          'id': schoolClass.id,
          'year': schoolClass.year,
          'courseId': schoolClass.courseId,
          'grade': schoolClass.grade,
          'name': schoolClass.name,
          'extraGrades': schoolClass.extraGrades,
        },
      );
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> update(
    SchoolClass schoolClass, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    validateClassName(schoolClass.name);
    try {
      await _client.putJson(
        '/classes/${Uri.encodeComponent(schoolClass.id)}',
        body: {
          'grade': schoolClass.grade,
          'name': schoolClass.name,
          'extraGrades': schoolClass.extraGrades,
        },
      );
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<void> delete(
    String id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    try {
      await _client.deleteJson('/classes/${Uri.encodeComponent(id)}');
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  @override
  Future<List<int>> years() async {
    try {
      final data = await _client.getJson('/classes/years');
      final list = data['years'] as List<dynamic>? ?? const [];
      return [for (final item in list) (item as num).toInt()];
    } on ApiException catch (e) {
      _rethrowClass(e);
    }
  }

  static Course _parseCourse(Map<String, dynamic> map) => Course(
        id: map['id'] as String,
        name: map['name'] as String,
        years: (map['years'] as num).toInt(),
      );

  static SchoolClass _parseClass(Map<String, dynamic> map) => SchoolClass(
        id: map['id'] as String,
        year: (map['year'] as num).toInt(),
        courseId: map['courseId'] as String,
        grade: (map['grade'] as num).toInt(),
        name: map['name'] as String,
        createdBy: map['createdBy'] as String?,
        extraGrades: [
          for (final g in (map['extraGrades'] as List<dynamic>? ?? const []))
            (g as num).toInt(),
        ],
      );
}
