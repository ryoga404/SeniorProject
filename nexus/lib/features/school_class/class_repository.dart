import 'course.dart';
import 'school_class.dart';
import '../auth/user.dart';

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class ClassRepositoryException implements Exception {
  const ClassRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 同じ学科IDが既に存在する
class DuplicateCourseException extends ClassRepositoryException {
  const DuplicateCourseException(String id)
      : super('学科ID「$id」は既に登録されています');
}

/// 指定した学科が存在しない
class CourseNotFoundException extends ClassRepositoryException {
  const CourseNotFoundException(String id)
      : super('学科ID「$id」の学科が見つかりません');
}

/// 同じクラスIDが既に存在する
class DuplicateClassException extends ClassRepositoryException {
  const DuplicateClassException(String id)
      : super('クラスID「$id」は既に登録されています');
}

/// 同じ年度・学科・学年に、同じ名前のクラスが既に存在する
class DuplicateClassNameException extends ClassRepositoryException {
  DuplicateClassNameException(SchoolClass schoolClass)
      : super('同じ年度・学科・学年に「${schoolClass.name}」というクラスが既にあります');
}

/// 学年が学科の修業年限の範囲外
class InvalidGradeException extends ClassRepositoryException {
  InvalidGradeException(Course course)
      : super(
          '学科「${course.name}」は${course.years}年制のため、'
          '学年は1〜${course.years}で指定してください',
        );
}

class ClassCreationPermissionException extends ClassRepositoryException {
  const ClassCreationPermissionException() : super('クラスを作成できるのは教員だけです');
}

/// クラス・学科の保存先。
///
/// 通常は [SqfliteClassRepository]（端末内のSQLite）を使い、
/// テストではメモリ上の [InMemoryClassRepository] を使う。
/// どちらも同じ規則で動く:
/// 作成時は 学科が存在する → 学年が範囲内 → クラスIDが未使用 →
/// 年度・学科・学年・クラス名が未使用、の順に確認する。
abstract class ClassRepository {
  /// 登録済みの学科を、学科ID順で返す
  Future<List<Course>> courses();

  /// 学科を追加。同じIDがあれば [DuplicateCourseException]
  Future<void> addCourse(Course course);

  /// 条件に一致するクラスを、年度（新しい順）→ 学年 → 学科ID → クラス名順で返す
  Future<List<SchoolClass>> search(ClassQuery query);

  /// クラスIDで1件取得。存在しなければ null
  Future<SchoolClass?> findById(String id);

  /// クラスを作成する。
  /// - 学科が無ければ [CourseNotFoundException]
  /// - 学年が 1〜修業年限 の範囲外なら [InvalidGradeException]
  /// - 同じクラスIDがあれば [DuplicateClassException]
  /// - 同じ年度・学科・学年・クラス名があれば [DuplicateClassNameException]
  Future<void> create(
    SchoolClass schoolClass, {
    String? createdBy,
    UserRole? creatorRole,
  });

  /// クラスが登録されている年度の一覧（新しい順・重複なし）。絞り込み用
  Future<List<int>> years();
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemoryClassRepository implements ClassRepository {
  InMemoryClassRepository({
    Iterable<Course> courses = const [],
    Iterable<SchoolClass> classes = const [],
  }) {
    for (final course in courses) {
      _courses[course.id] = course;
    }
    for (final schoolClass in classes) {
      _classes[schoolClass.id] = schoolClass;
    }
  }

  final Map<String, Course> _courses = {};
  final Map<String, SchoolClass> _classes = {};

  @override
  Future<List<Course>> courses() async {
    return _courses.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  @override
  Future<void> addCourse(Course course) async {
    if (_courses.containsKey(course.id)) {
      throw DuplicateCourseException(course.id);
    }
    _courses[course.id] = course;
  }

  @override
  Future<List<SchoolClass>> search(ClassQuery query) async {
    return _classes.values.where(query.matches).toList()..sort(_compare);
  }

  @override
  Future<SchoolClass?> findById(String id) async => _classes[id];

  @override
  Future<void> create(
    SchoolClass schoolClass, {
    String? createdBy,
    UserRole? creatorRole,
  }) async {
    if (creatorRole != null && !creatorRole.isTeacher) {
      throw const ClassCreationPermissionException();
    }
    final course = _courses[schoolClass.courseId];
    if (course == null) throw CourseNotFoundException(schoolClass.courseId);
    if (schoolClass.grade < 1 || schoolClass.grade > course.years) {
      throw InvalidGradeException(course);
    }
    if (_classes.containsKey(schoolClass.id)) {
      throw DuplicateClassException(schoolClass.id);
    }
    final sameName = _classes.values.any(
      (other) =>
          other.year == schoolClass.year &&
          other.courseId == schoolClass.courseId &&
          other.grade == schoolClass.grade &&
          other.name == schoolClass.name,
    );
    if (sameName) throw DuplicateClassNameException(schoolClass);
    _classes[schoolClass.id] = SchoolClass(
      id: schoolClass.id,
      year: schoolClass.year,
      courseId: schoolClass.courseId,
      grade: schoolClass.grade,
      name: schoolClass.name,
      createdBy: createdBy ?? schoolClass.createdBy,
    );
  }

  @override
  Future<List<int>> years() async {
    return _classes.values.map((c) => c.year).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
  }

  static int _compare(SchoolClass a, SchoolClass b) {
    final byYear = b.year.compareTo(a.year);
    if (byYear != 0) return byYear;
    final byGrade = a.grade.compareTo(b.grade);
    if (byGrade != 0) return byGrade;
    final byCourse = a.courseId.compareTo(b.courseId);
    if (byCourse != 0) return byCourse;
    return a.name.compareTo(b.name);
  }
}
