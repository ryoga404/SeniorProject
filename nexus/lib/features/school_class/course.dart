/// 修業年限の上限（入力チェック用の暫定値）
const int kMaxCourseYears = 6;

/// 「学科混合」のクラス（複数の学科の学生が混ざるクラス）に使う、決まった学科ID・学科名。
/// クラス作成で選んだときに、学科として自動で登録される
const String kMixedCourseId = 'MIXED';
const String kMixedCourseName = '学科混合';

/// 学科（ER図: 学科）
class Course {
  const Course({required this.id, required this.name, required this.years});

  /// 学科ID
  final String id;

  /// 学科名
  final String name;

  /// 修業年限（年）。クラスの学年は 1 〜 この値の範囲になる
  final int years;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Course &&
            other.id == id &&
            other.name == name &&
            other.years == years;
  }

  @override
  int get hashCode => Object.hash(id, name, years);

  @override
  String toString() => 'Course(id: $id, name: $name, years: $years)';
}
