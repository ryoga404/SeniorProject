import 'subject.dart';

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class SubjectRepositoryException implements Exception {
  const SubjectRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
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
    if (_items.containsKey(subject.id)) {
      throw DuplicateSubjectException(subject.id);
    }
    _items[subject.id] = subject;
  }

  @override
  Future<void> update(Subject subject) async {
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
