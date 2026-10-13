/// 年度の入力範囲（入力チェック用）
const int kMinSchoolYear = 2000;
const int kMaxSchoolYear = 2100;

/// 今の年度。4月始まりなので、1〜3月は前の年の年度になる。
int currentSchoolYear([DateTime? now]) {
  final date = now ?? DateTime.now();
  return date.month >= 4 ? date.year : date.year - 1;
}

/// クラス（ER図: クラス）
///
/// 在籍する学生との紐づけ（所属）は別エンティティのため、ここには含めない。
class SchoolClass {
  const SchoolClass({
    required this.id,
    required this.year,
    required this.courseId,
    required this.grade,
    required this.name,
    this.createdBy,
  });

  /// クラスID
  final String id;

  /// 年度（西暦）
  final int year;

  /// 学科ID
  final String courseId;

  /// 学年
  final int grade;

  /// クラス名
  final String name;

  /// クラスを作成した教員のユーザーID。旧データでは null。
  final String? createdBy;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SchoolClass &&
            other.id == id &&
            other.year == year &&
            other.courseId == courseId &&
            other.grade == grade &&
            other.name == name &&
            other.createdBy == createdBy;
  }

  @override
  int get hashCode => Object.hash(id, year, courseId, grade, name, createdBy);

  @override
  String toString() =>
      'SchoolClass(id: $id, year: $year, courseId: $courseId, grade: $grade, name: $name)';
}

/// クラスの検索条件。未指定（null）の項目は絞り込みに使わない。
class ClassQuery {
  const ClassQuery({this.year, this.courseId, this.grade});

  final int? year;
  final String? courseId;
  final int? grade;

  ClassQuery withYear(int? value) =>
      ClassQuery(year: value, courseId: courseId, grade: grade);

  ClassQuery withCourseId(String? value) =>
      ClassQuery(year: year, courseId: value, grade: grade);

  ClassQuery withGrade(int? value) =>
      ClassQuery(year: year, courseId: courseId, grade: value);

  bool matches(SchoolClass schoolClass) {
    if (year != null && schoolClass.year != year) return false;
    if (courseId != null && schoolClass.courseId != courseId) return false;
    if (grade != null && schoolClass.grade != grade) return false;
    return true;
  }
}
