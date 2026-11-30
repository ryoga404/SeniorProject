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
    await _checkTeachers(subject);
    final row = _toRow(subject);
    row['course_id'] = await _courseIdFor(subject.department);
    await _db.insert(_table, row);
  }

  /// 担当教員が最大人数以内で重複せず、登録済みの教員番号であること
  Future<void> _checkTeachers(Subject subject) async {
    final numbers = subject.teacherNumbers;
    if (numbers.length > kMaxSubjectTeachers) {
      throw const SubjectRepositoryException(
        '担当教員は$kMaxSubjectTeachers人までです',
      );
    }
    if (numbers.toSet().length != numbers.length) {
      throw const SubjectRepositoryException('同じ教員を重複して登録できません');
    }
    for (final number in numbers) {
      final rows = await _db.query(
        'teachers',
        columns: ['teacher_number'],
        where: 'teacher_number = ?',
        whereArgs: [number],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw SubjectRepositoryException('教員番号「$number」の教員は登録されていません');
      }
    }
  }

  /// 学科名に対応する学科ID（ER図の科目の「学科ID」）。「共通」など学科に対応しない科目は NULL
  Future<String?> _courseIdFor(String department) async {
    if (department.isEmpty) return null;
    final rows = await _db.query(
      'courses',
      columns: ['course_id'],
      where: 'name = ?',
      whereArgs: [department],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['course_id'] as String?;
  }

  @override
  Future<void> update(Subject subject) async {
    await _checkTeachers(subject);
    final row = _toRow(subject)..remove('subject_id');
    row['course_id'] = await _courseIdFor(subject.department);
    final count = await _db.update(
      _table,
      row,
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
    // 担当教員番号①〜③。足りない分は NULL
    'teacher_number1': s.teacherNumbers.isNotEmpty ? s.teacherNumbers[0] : null,
    'teacher_number2': s.teacherNumbers.length > 1 ? s.teacherNumbers[1] : null,
    'teacher_number3': s.teacherNumbers.length > 2 ? s.teacherNumbers[2] : null,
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
    teacherNumbers: [
      for (final key in const [
        'teacher_number1',
        'teacher_number2',
        'teacher_number3',
      ])
        if (row[key] != null) row[key]! as String,
    ],
  );

  static int _compare(Subject a, Subject b) {
    final byGrade = a.grade.compareTo(b.grade);
    if (byGrade != 0) return byGrade;
    final byTerm = a.term.index.compareTo(b.term.index);
    if (byTerm != 0) return byTerm;
    return a.id.compareTo(b.id);
  }
}
