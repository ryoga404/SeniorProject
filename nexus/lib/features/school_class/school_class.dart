/// 年度の入力範囲（入力チェック用）
const int kMinSchoolYear = 2000;
const int kMaxSchoolYear = 2100;

/// 今の年度。4月始まりなので、1〜3月は前の年の年度になる。
int currentSchoolYear([DateTime? now]) {
  final date = now ?? DateTime.now();
  return date.month >= 4 ? date.year : date.year - 1;
}

/// 追加の学年（[SchoolClass.extraGrades]）を DB の文字列（カンマ区切り。無ければ空文字）にする
String encodeExtraGrades(Iterable<int> grades) =>
    (grades.toSet().toList()..sort()).join(',');

/// [encodeExtraGrades] の逆。壊れた値は無視する
List<int> decodeExtraGrades(String? value) {
  if (value == null || value.trim().isEmpty) return const [];
  return [
    for (final part in value.split(','))
      if (int.tryParse(part.trim()) case final grade?) grade,
  ]..sort();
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
    this.extraGrades = const [],
  });

  /// クラスID
  final String id;

  /// 年度（西暦）
  final int year;

  /// 学科ID
  final String courseId;

  /// 学年。複数学年のクラス（学科混合）では、その中でいちばん小さい学年
  final int grade;

  /// [grade] のほかに、このクラスに含まれる学年。学科混合のクラスだけが持つ（普通は空）
  final List<int> extraGrades;

  /// このクラスに含まれるすべての学年（小さい順）
  List<int> get grades => ({grade, ...extraGrades}.toList()..sort());

  /// 学年の表示（例: 「1年」「1・2年」）
  String get gradesLabel => '${grades.join('・')}年';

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
            other.createdBy == createdBy &&
            encodeExtraGrades(other.extraGrades) == encodeExtraGrades(extraGrades);
  }

  @override
  int get hashCode => Object.hash(
        id,
        year,
        courseId,
        grade,
        name,
        createdBy,
        encodeExtraGrades(extraGrades),
      );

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
    if (grade != null && !schoolClass.grades.contains(grade)) return false;
    return true;
  }
}
