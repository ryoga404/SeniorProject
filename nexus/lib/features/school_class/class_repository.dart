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

/// 学科・クラスのID・名前の最大文字数
const int kMaxCourseIdLength = 30;
const int kMaxCourseNameLength = 50;
const int kMaxClassIdLength = 30;
const int kMaxClassNameLength = 50;

/// 学科・クラスの入力が正しくない（空・長すぎる・範囲外の数値など）
class InvalidClassInputException extends ClassRepositoryException {
  const InvalidClassInputException(super.message);
}

void _requireClassText(String value, String label, int max) {
  if (value.trim().isEmpty) {
    throw InvalidClassInputException('$labelを入力してください');
  }
  if (value.trim().length > max) {
    throw InvalidClassInputException('$labelは$max文字以内で入力してください');
  }
}

/// 学科の入力チェック。InMemory と API の両方のリポジトリが保存前に呼ぶ
void validateCourse(Course course) {
  _requireClassText(course.id, '学科ID', kMaxCourseIdLength);
  _requireClassText(course.name, '学科名', kMaxCourseNameLength);
  if (course.years < 1 || course.years > kMaxCourseYears) {
    throw const InvalidClassInputException(
      '修業年限は1〜$kMaxCourseYears年で入力してください',
    );
  }
  // 学科混合のIDは予約済み
  if (course.id == kMixedCourseId && course.name != kMixedCourseName) {
    throw const InvalidClassInputException('学科ID「$kMixedCourseId」は使えません');
  }
}

/// 新しく作るクラスの入力チェック（学年は学科の修業年限と照らして別に確認する）
void validateNewSchoolClass(SchoolClass schoolClass) {
  _requireClassText(schoolClass.id, 'クラスID', kMaxClassIdLength);
  validateClassName(schoolClass.name);
  if (schoolClass.year < kMinSchoolYear || schoolClass.year > kMaxSchoolYear) {
    throw const InvalidClassInputException(
      '年度は$kMinSchoolYear〜$kMaxSchoolYearの西暦で入力してください',
    );
  }
}

void validateClassName(String name) =>
    _requireClassText(name, 'クラス名', kMaxClassNameLength);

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

/// クラスを編集・削除する権限がない
class ClassEditPermissionException extends ClassRepositoryException {
  const ClassEditPermissionException()
      : super('クラスを編集・削除できるのは、作成した教員か管理者だけです');
}

/// 指定したクラスが存在しない
class ClassNotFoundException extends ClassRepositoryException {
  ClassNotFoundException(String id) : super('クラスID「$id」のクラスが見つかりません');
}

/// 時間割・連絡事項・ファイル・出席・成績のいずれかが登録されているクラスは削除できない
class ClassInUseException extends ClassRepositoryException {
  const ClassInUseException()
      : super('時間割・連絡事項・ファイル・出席・成績が登録されているクラスは削除できません');
}

/// クラスがある学科は削除できない
class CourseInUseException extends ClassRepositoryException {
  CourseInUseException(Course course)
      : super('学科「${course.name}」にはクラスがあるため削除できません');
}

/// 修業年限を、既存クラスの学年より小さくはできない
class CourseYearsConflictException extends ClassRepositoryException {
  CourseYearsConflictException(Course course, int maxGrade)
      : super(
          '学科「${course.name}」には$maxGrade年のクラスがあるため、'
          '修業年限を$maxGrade年未満にはできません',
        );
}

/// [schoolClass] を編集・削除できるか。
///
/// 管理者と、そのクラスを作成した教員だけ（作成者が記録されていない古いクラスは、どの教員でも）。
/// [actorRole] が null（ログインなしで動かしている開発時など）のときは制限しない。
bool canManageClass(
  SchoolClass schoolClass, {
  String? actorId,
  UserRole? actorRole,
}) {
  if (actorRole == null) return true;
  if (actorRole.isAdmin) return true;
  if (!actorRole.isTeacher) return false;
  return schoolClass.createdBy == null || schoolClass.createdBy == actorId;
}

/// クラス・学科の保存先。
///
/// 通常は `ApiClassRepository`（AWS バックエンド）を使い、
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

  /// クラスの名前と学年を変更する。ID・年度・学科は変えられない（[schoolClass] のそれらは無視する）。
  /// - クラスが無ければ [ClassNotFoundException]
  /// - [canManageClass] でなければ [ClassEditPermissionException]
  /// - 学年が 1〜修業年限 の範囲外なら [InvalidGradeException]
  /// - 同じ年度・学科・学年・クラス名があれば [DuplicateClassNameException]
  Future<void> update(
    SchoolClass schoolClass, {
    String? actorId,
    UserRole? actorRole,
  });

  /// クラスを削除する。クラス所属のメンバーは一緒に消える。
  /// - クラスが無ければ [ClassNotFoundException]
  /// - [canManageClass] でなければ [ClassEditPermissionException]
  /// - 時間割・連絡事項・ファイル・出席・成績があれば [ClassInUseException]
  ///   （これを確かめられるのは `ApiClassRepository` 側。メモリ上の実装は他のデータを知らない）
  Future<void> delete(
    String id, {
    String? actorId,
    UserRole? actorRole,
  });

  /// 学科の名前と修業年限を変更する。
  /// - 学科が無ければ [CourseNotFoundException]
  /// - 修業年限を既存クラスの学年より小さくすると [CourseYearsConflictException]
  Future<void> updateCourse(Course course);

  /// 学科を削除する。クラスがある学科は [CourseInUseException]、無ければ [CourseNotFoundException]
  Future<void> deleteCourse(String id);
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
    validateCourse(course);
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
    validateNewSchoolClass(schoolClass);
    final course = _courses[schoolClass.courseId];
    if (course == null) throw CourseNotFoundException(schoolClass.courseId);
    if (schoolClass.grades.any((g) => g < 1 || g > course.years)) {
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
      extraGrades:
          schoolClass.extraGrades.where((g) => g != schoolClass.grade).toList(),
    );
  }

  @override
  Future<void> update(
    SchoolClass schoolClass, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final current = _classes[schoolClass.id];
    if (current == null) throw ClassNotFoundException(schoolClass.id);
    if (!canManageClass(current, actorId: actorId, actorRole: actorRole)) {
      throw const ClassEditPermissionException();
    }
    validateClassName(schoolClass.name);
    final course = _courses[current.courseId];
    if (course != null &&
        schoolClass.grades.any((g) => g < 1 || g > course.years)) {
      throw InvalidGradeException(course);
    }
    final edited = SchoolClass(
      id: current.id,
      year: current.year,
      courseId: current.courseId,
      grade: schoolClass.grade,
      name: schoolClass.name,
      createdBy: current.createdBy,
      extraGrades:
          schoolClass.extraGrades.where((g) => g != schoolClass.grade).toList(),
    );
    final sameName = _classes.values.any(
      (other) =>
          other.id != current.id &&
          other.year == edited.year &&
          other.courseId == edited.courseId &&
          other.grade == edited.grade &&
          other.name == edited.name,
    );
    if (sameName) throw DuplicateClassNameException(edited);
    _classes[current.id] = edited;
  }

  @override
  Future<void> delete(
    String id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    final current = _classes[id];
    if (current == null) throw ClassNotFoundException(id);
    if (!canManageClass(current, actorId: actorId, actorRole: actorRole)) {
      throw const ClassEditPermissionException();
    }
    _classes.remove(id);
  }

  @override
  Future<void> updateCourse(Course course) async {
    validateCourse(course);
    if (!_courses.containsKey(course.id)) throw CourseNotFoundException(course.id);
    final maxGrade = _classes.values
        .where((c) => c.courseId == course.id)
        // 追加の学年（学科混合）も含めた最大の学年
        .fold<int>(0, (m, c) => c.grades.last > m ? c.grades.last : m);
    if (course.years < maxGrade) {
      throw CourseYearsConflictException(course, maxGrade);
    }
    _courses[course.id] = course;
  }

  @override
  Future<void> deleteCourse(String id) async {
    final course = _courses[id];
    if (course == null) throw CourseNotFoundException(id);
    if (_classes.values.any((c) => c.courseId == id)) {
      throw CourseInUseException(course);
    }
    _courses.remove(id);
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
