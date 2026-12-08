import '../settings/academic_config.dart' show kMaxAcademicGrades;
import 'subject.dart';

/// 科目のID・名前・学科名の最大文字数
const int kMaxSubjectIdLength = 30;
const int kMaxSubjectNameLength = 100;
const int kMaxSubjectDepartmentLength = 50;

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class SubjectRepositoryException implements Exception {
  const SubjectRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 科目の入力内容が正しくない（空・長すぎ・範囲外の数値など）
class InvalidSubjectException extends SubjectRepositoryException {
  const InvalidSubjectException(super.message);
}

/// 科目の入力チェック。問題があれば [InvalidSubjectException]。
/// 画面を通らない経路でも守るため、InMemory と API の両方のリポジトリが保存前に呼ぶ。
///
/// - 学年: 共通（0）か 1〜[kMaxAcademicGrades]（設定を減らす前からある科目も保存できるよう、上限は設定でもつ最大値）
/// - 評価不可になる欠席日数: 未設定か 1〜[kMaxSubjectAbsenceLimit]
/// - 単位数: 未登録か 1〜[kMaxSubjectCredits]
/// - 担当教員: 最大 [kMaxSubjectTeachers] 人、空・重複なし
void validateSubject(Subject subject) {
  final id = subject.id.trim();
  if (id.isEmpty) {
    throw const InvalidSubjectException('科目IDを入力してください');
  }
  if (id.length > kMaxSubjectIdLength) {
    throw const InvalidSubjectException(
      '科目IDは$kMaxSubjectIdLength文字以内で入力してください',
    );
  }
  final name = subject.name.trim();
  if (name.isEmpty) {
    throw const InvalidSubjectException('科目名を入力してください');
  }
  if (name.length > kMaxSubjectNameLength) {
    throw const InvalidSubjectException(
      '科目名は$kMaxSubjectNameLength文字以内で入力してください',
    );
  }
  if (subject.department.trim().length > kMaxSubjectDepartmentLength) {
    throw const InvalidSubjectException(
      '学科名は$kMaxSubjectDepartmentLength文字以内で入力してください',
    );
  }
  if (subject.grade < kCommonGrade || subject.grade > kMaxAcademicGrades) {
    throw const InvalidSubjectException(
      '学年は共通か1〜$kMaxAcademicGradesで指定してください',
    );
  }
  final limit = subject.absenceLimit;
  if (limit != null && (limit < 1 || limit > kMaxSubjectAbsenceLimit)) {
    throw const InvalidSubjectException(
      '評価不可になる欠席日数は1〜$kMaxSubjectAbsenceLimitの整数で入力してください',
    );
  }
  final credits = subject.credits;
  if (credits != null && (credits < 1 || credits > kMaxSubjectCredits)) {
    throw const InvalidSubjectException(
      '単位数は1〜$kMaxSubjectCreditsの整数で入力してください',
    );
  }
  final teachers = subject.teacherNumbers;
  if (teachers.length > kMaxSubjectTeachers) {
    throw const InvalidSubjectException(
      '担当教員は$kMaxSubjectTeachers人まで登録できます',
    );
  }
  if (teachers.any((number) => number.trim().isEmpty)) {
    throw const InvalidSubjectException('担当教員の教員番号が空です');
  }
  if (teachers.toSet().length != teachers.length) {
    throw const InvalidSubjectException('同じ教員を担当教員に重複して登録できません');
  }
}

/// 同じ科目IDが既に存在する
class DuplicateSubjectException extends SubjectRepositoryException {
  const DuplicateSubjectException(String id)
      : super('科目ID「$id」は既に登録されています');
}

/// 対象の科目が存在しない
class SubjectNotFoundException extends SubjectRepositoryException {
  const SubjectNotFoundException(String id)
      : super('科目ID「$id」の科目が見つかりません');
}

/// 授業科目の保存先。
///
/// DB（XAMPP / PostgreSQL）が決まったら、このインターフェースを実装した
/// クラスに差し替えるだけで画面側は変更不要。
abstract class SubjectRepository {
  /// 条件に一致する科目を、学年 → 学期 → 科目ID順で返す
  Future<List<Subject>> search(SubjectQuery query);

  /// 科目IDで1件取得。存在しなければ null
  Future<Subject?> findById(String id);

  /// 新規登録。同じIDがあれば [DuplicateSubjectException]
  Future<void> create(Subject subject);

  /// 更新。存在しなければ [SubjectNotFoundException]
  Future<void> update(Subject subject);

  /// 削除。存在しなければ [SubjectNotFoundException]
  Future<void> delete(String id);

  /// 登録済みの学科名一覧（重複なし・昇順）。絞り込み用
  Future<List<String>> departments();
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemorySubjectRepository implements SubjectRepository {
  InMemorySubjectRepository({Iterable<Subject> seed = const []}) {
    for (final subject in seed) {
      _items[subject.id] = subject;
    }
  }

  final Map<String, Subject> _items = {};

  @override
  Future<List<Subject>> search(SubjectQuery query) async {
    final results = _items.values.where(query.matches).toList()
      ..sort(_compare);
    return results;
  }

  @override
  Future<Subject?> findById(String id) async => _items[id];

  @override
  Future<void> create(Subject subject) async {
    validateSubject(subject);
    if (_items.containsKey(subject.id)) {
      throw DuplicateSubjectException(subject.id);
    }
    _items[subject.id] = subject;
  }

  @override
  Future<void> update(Subject subject) async {
    validateSubject(subject);
    if (!_items.containsKey(subject.id)) {
      throw SubjectNotFoundException(subject.id);
    }
    _items[subject.id] = subject;
  }

  @override
  Future<void> delete(String id) async {
    if (_items.remove(id) == null) {
      throw SubjectNotFoundException(id);
    }
  }

  @override
  Future<List<String>> departments() async {
    final names = _items.values
        .map((s) => s.department)
        .where((d) => d.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return names;
  }

  static int _compare(Subject a, Subject b) {
    final byGrade = a.grade.compareTo(b.grade);
    if (byGrade != 0) return byGrade;
    final byTerm = a.term.index.compareTo(b.term.index);
    if (byTerm != 0) return byTerm;
    return a.id.compareTo(b.id);
  }
}
