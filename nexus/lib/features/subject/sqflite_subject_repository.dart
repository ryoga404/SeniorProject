import 'package:sqflite/sqflite.dart';

import 'subject.dart';
import 'subject_repository.dart';

/// 端末内のSQLite（sqflite）に保存する授業科目の実装。再起動しても科目が残る。
///
/// テーブルの定義は AppDatabase の subjects を参照。
class SqfliteSubjectRepository implements SubjectRepository {
  SqfliteSubjectRepository(this._db);

  final Database _db;

  static const String _table = 'subjects';

  @override
  Future<List<Subject>> search(SubjectQuery query) async {
    final rows = await _db.query(_table);
    final results = [
      for (final row in rows) _fromRow(row),
    ].where(query.matches).toList()
      ..sort(_compare);
    return results;
  }

  @override
  Future<Subject?> findById(String id) async {
    final rows = await _db.query(
      _table,
      where: 'subject_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  @override
  Future<void> create(Subject subject) async {
    if (await findById(subject.id) != null) {
      throw DuplicateSubjectException(subject.id);
    }
    await _db.insert(_table, _toRow(subject));
  }

  @override
  Future<void> update(Subject subject) async {
    final count = await _db.update(
      _table,
      _toRow(subject)..remove('subject_id'),
      where: 'subject_id = ?',
      whereArgs: [subject.id],
    );
    if (count == 0) throw SubjectNotFoundException(subject.id);
  }

  @override
  Future<void> delete(String id) async {
    final count = await _db.delete(
      _table,
      where: 'subject_id = ?',
      whereArgs: [id],
    );
    if (count == 0) throw SubjectNotFoundException(id);
  }

  @override
  Future<List<String>> departments() async {
    final rows = await _db.rawQuery(
      "SELECT DISTINCT department FROM $_table WHERE department <> '' "
      'ORDER BY department ASC',
    );
    return [for (final row in rows) row['department']! as String];
  }

  static Map<String, Object?> _toRow(Subject s) => {
    'subject_id': s.id,
    'name': s.name,
    'term': s.term.name,
    'grade': s.grade,
    'department': s.department,
    'absence_limit': s.absenceLimit,
  };

  static Subject _fromRow(Map<String, Object?> row) => Subject(
    id: row['subject_id']! as String,
    name: row['name']! as String,
    term: Term.values.firstWhere(
      (t) => t.name == row['term'],
      orElse: () => Term.firstHalf,
    ),
    grade: row['grade']! as int,
    department: (row['department'] as String?) ?? '',
    absenceLimit: row['absence_limit'] as int?,
  );

  static int _compare(Subject a, Subject b) {
    final byGrade = a.grade.compareTo(b.grade);
    if (byGrade != 0) return byGrade;
    final byTerm = a.term.index.compareTo(b.term.index);
    if (byTerm != 0) return byTerm;
    return a.id.compareTo(b.id);
  }
}
