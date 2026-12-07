import '../settings/academic_config.dart';

/// 「共通」科目の学年の値。どの学年でも使う科目（学年に属さない）を表す。
/// 学年の数と名前は、管理者が設定画面で決める（[AcademicConfig]）
const int kCommonGrade = 0;

/// 学年の表示名。共通は「共通」、それ以外は設定した学年名（1年・初級など）
String subjectGradeLabel(int grade) =>
    AcademicSettings.current.gradeLabel(grade);

/// 設定した学年の数（1から数える。「共通」は含まない）
int get subjectGradeCount => AcademicSettings.current.gradeCount;

/// 学科名が「共通」の科目は、どの学科でも使う科目を表す
const String kCommonDepartment = '共通';

/// 科目の「評価不可になる欠席日数」に設定できる上限
const int kMaxSubjectAbsenceLimit = 99;

/// 科目の単位数に設定できる上限
const int kMaxSubjectCredits = 99;

/// 1つの科目に登録できる担当教員の人数（ER図の担当教員番号①〜③）
const int kMaxSubjectTeachers = 3;

/// 開講学期。管理者が設定画面で決めた学期のどれか（前期・後期、夏期・冬期など）。
///
/// 保存するのは固定のキー [name]（term1・term2…）で、画面には [label] を出す。
/// 名前を変えても、保存済みの科目は壊れない。
class Term {
  const Term._(this.name);

  /// 学期のキー（term1・term2…）
  final String name;

  /// 1番目・2番目の学期（既存データの前期・後期にあたる）
  static const Term firstHalf = Term._(kTermId1);
  static const Term secondHalf = Term._(kTermId2);

  /// 設定されている学期を、学期の順に返す
  static List<Term> get values => [
        for (final t in AcademicSettings.current.terms) Term._(t.id),
      ];

  /// 保存された値（term1・firstHalf・前期など）から学期を作る。空なら1番目の学期
  factory Term.fromKey(String? raw) =>
      Term._(AcademicSettings.current.normalizeTermKey(raw ?? ''));

  /// 画面表示用の名称
  String get label => AcademicSettings.current.termLabel(name);

  /// 学期の順番（設定に無い学期は最後）
  int get index => AcademicSettings.current.termIndex(name);

  @override
  bool operator ==(Object other) => other is Term && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'Term($name)';
}

/// 授業科目（ER図: Subject）
///
/// 担当教員は教員番号で最大 [kMaxSubjectTeachers] 人まで複数登録できる（[teacherNumbers]）。
class Subject {
  const Subject({
    required this.id,
    required this.name,
    required this.term,
    required this.grade,
    required this.department,
    this.absenceLimit,
    this.credits,
    this.teacherNumbers = const [],
  });

  /// 科目ID（SubjectID）
  final String id;

  /// 科目名
  final String name;

  /// 前期/後期
  final Term term;

  /// 学年（1〜設定した学年の数、または共通の [kCommonGrade]）
  final int grade;

  /// 学科名
  final String department;

  /// 欠席がこの日数に達したら、この科目の評価を不可にする。null なら評価不可にはしない。
  /// 科目を作成した教員が科目の編集画面で設定する。
  /// 欠席は出席設定の換算（遅刻・早退→欠課→欠席）を含めた日数で、公欠は数えない
  final int? absenceLimit;

  /// 単位数（1〜[kMaxSubjectCredits]）。成績表に出す。null なら未登録
  final int? credits;

  /// 担当教員の教員番号（登録順。最大 [kMaxSubjectTeachers] 人、重複なし）。未登録は空
  final List<String> teacherNumbers;

  bool get isCommon => grade == kCommonGrade;

  /// 科目IDは変更できないため、IDを除く項目のみコピー可能。
  /// [absenceLimit] を null に戻す（評価不可にしない）ときは [clearAbsenceLimit] を、
  /// [credits] を null に戻す（単位未登録）ときは [clearCredits] を true にする。
  Subject copyWith({
    String? name,
    Term? term,
    int? grade,
    String? department,
    int? absenceLimit,
    bool clearAbsenceLimit = false,
    int? credits,
    bool clearCredits = false,
    List<String>? teacherNumbers,
  }) {
    return Subject(
      id: id,
      name: name ?? this.name,
      term: term ?? this.term,
      grade: grade ?? this.grade,
      department: department ?? this.department,
      absenceLimit: clearAbsenceLimit ? null : (absenceLimit ?? this.absenceLimit),
      credits: clearCredits ? null : (credits ?? this.credits),
      teacherNumbers: teacherNumbers ?? this.teacherNumbers,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Subject &&
            other.id == id &&
            other.name == name &&
            other.term == term &&
            other.grade == grade &&
            other.department == department &&
            other.absenceLimit == absenceLimit &&
            other.credits == credits &&
            _sameList(other.teacherNumbers, teacherNumbers);
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        term,
        grade,
        department,
        absenceLimit,
        credits,
        Object.hashAll(teacherNumbers),
      );

  @override
  String toString() =>
      'Subject(id: $id, name: $name, term: ${term.label}, grade: ${subjectGradeLabel(grade)}, department: $department, absenceLimit: $absenceLimit, credits: $credits, teachers: $teacherNumbers)';
}

/// 授業科目の検索条件。未指定（null / 空文字）の項目は絞り込みに使わない。
class SubjectQuery {
  const SubjectQuery({
    this.keyword = '',
    this.term,
    this.grade,
    this.department,
  });

  /// 科目ID・科目名・学科名のいずれかに部分一致（大文字小文字は区別しない）
  final String keyword;
  final Term? term;
  final int? grade;
  final String? department;

  SubjectQuery withKeyword(String value) => SubjectQuery(
        keyword: value,
        term: term,
        grade: grade,
        department: department,
      );

  SubjectQuery withTerm(Term? value) => SubjectQuery(
        keyword: keyword,
        term: value,
        grade: grade,
        department: department,
      );

  SubjectQuery withGrade(int? value) => SubjectQuery(
        keyword: keyword,
        term: term,
        grade: value,
        department: department,
      );

  SubjectQuery withDepartment(String? value) => SubjectQuery(
        keyword: keyword,
        term: term,
        grade: grade,
        department: value,
      );

  bool matches(Subject subject) {
    if (term != null && subject.term != term) return false;
    if (grade != null && subject.grade != grade) return false;
    if (department != null && subject.department != department) return false;

    final word = keyword.trim().toLowerCase();
    if (word.isEmpty) return true;
    return subject.id.toLowerCase().contains(word) ||
        subject.name.toLowerCase().contains(word) ||
        subject.department.toLowerCase().contains(word);
  }
}
