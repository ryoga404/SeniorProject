import 'package:sqflite/sqflite.dart';

import '../subject/subject_repository.dart';
import 'timetable_entry.dart';
import 'timetable_repository.dart';

/// 端末内のSQLite（sqflite）に保存する時間割の実装。
///
/// テーブルの定義は AppDatabase.schema の timetable_entries を参照。
/// クラスID は classes への外部キーで、保存時にも登録済みか確認するため、
/// クラス機能で登録していないクラスの時間割は作れない。
/// 科目はまだ DB にない（[SubjectRepository]）ので外部キーにできず、
/// 保存時に登録済みか確認する。科目が DB に移ったら外部キーを追加する。
class SqfliteTimetableRepository implements TimetableRepository {
  SqfliteTimetableRepository(this._db, this._subjectRepository);

  final Database _db;
  final SubjectRepository _subjectRepository;

  static const String _table = 'timetable_entries';
  static const String _eventTable = 'timetable_events';

  @override
  Future<List<TimetableEntry>> findAll({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    final where = <String>[];
    final whereArgs = <Object?>[];
    if (classId != null) {
      where.add('class_id = ?');
      whereArgs.add(classId);
    }
    if (from != null) {
      where.add('date >= ?');
      whereArgs.add(_dateKey(from));
    }
    if (to != null) {
      where.add('date <= ?');
      whereArgs.add(_dateKey(to));
    }

    final rows = await _db.query(
      _table,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'class_id ASC, date ASC, period ASC',
    );
    return [for (final row in rows) _fromRow(row)];
  }

  @override
  Future<TimetableEntry?> find(
    String classId,
    DateTime date,
    int period,
  ) async {
    final rows = await _db.query(
      _table,
      where: 'class_id = ? AND date = ? AND period = ?',
      whereArgs: [classId, _dateKey(date), period],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  @override
  Future<void> save(TimetableEntry entry) async {
    if (entry.period < 1 || entry.period > kPeriodCount) {
      throw InvalidTimetablePeriodException(entry.period);
    }
    if (await _subjectRepository.findById(entry.subjectId) == null) {
      throw TimetableSubjectNotFoundException(entry.subjectId);
    }
    await _db.transaction((txn) async {
      final classRows = await txn.query(
        'classes',
        columns: ['class_id'],
        where: 'class_id = ?',
        whereArgs: [entry.classId],
        limit: 1,
      );
      if (classRows.isEmpty) {
        throw TimetableClassNotFoundException(entry.classId);
      }
      await txn.insert(
        _table,
        {
          'class_id': entry.classId,
          'date': _dateKey(entry.date),
          'period': entry.period,
          'subject_id': entry.subjectId,
          'subject_name': entry.subjectName,
          'teacher': entry.teacher,
          'room': entry.room,
          'notice': entry.notice,
          'is_exam': entry.isExam ? 1 : 0,
        },
        // 同じクラス・日付・時限は上書き
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<void> delete(String classId, DateTime date, int period) async {
    final count = await _db.delete(
      _table,
      where: 'class_id = ? AND date = ? AND period = ?',
      whereArgs: [classId, _dateKey(date), period],
    );
    if (count == 0) throw TimetableEntryNotFoundException(date, period);
  }

  @override
  Future<List<TimetableEvent>> findEvents({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    final where = <String>[];
    final whereArgs = <Object?>[];
    if (classId != null) {
      where.add('class_id = ?');
      whereArgs.add(classId);
    }
    if (from != null) {
      where.add('date >= ?');
      whereArgs.add(_dateKey(from));
    }
    if (to != null) {
      where.add('date <= ?');
      whereArgs.add(_dateKey(to));
    }

    final rows = await _db.query(
      _eventTable,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'class_id ASC, date ASC',
    );
    return [
      for (final row in rows)
        TimetableEvent(
          classId: row['class_id']! as String,
          date: _parseDate(row['date']! as String),
          title: row['title']! as String,
          note: row['note']! as String,
        ),
    ];
  }

  @override
  Future<void> saveEvent(TimetableEvent event) async {
    final valid = validatedTimetableEvent(event);
    await _db.transaction((txn) async {
      final classRows = await txn.query(
        'classes',
        columns: ['class_id'],
        where: 'class_id = ?',
        whereArgs: [valid.classId],
        limit: 1,
      );
      if (classRows.isEmpty) {
        throw TimetableClassNotFoundException(valid.classId);
      }
      await txn.insert(
        _eventTable,
        {
          'class_id': valid.classId,
          'date': _dateKey(valid.date),
          'title': valid.title,
          'note': valid.note,
        },
        // 同じクラス・日付は上書き
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<void> deleteEvent(String classId, DateTime date) async {
    final count = await _db.delete(
      _eventTable,
      where: 'class_id = ? AND date = ?',
      whereArgs: [classId, _dateKey(date)],
    );
    if (count == 0) throw TimetableEventNotFoundException(date);
  }

  /// 日付は時刻を落とした `yyyy-MM-dd` の文字列で保存する（並べ替えもそのまま日付順になる）
  static String _dateKey(DateTime value) {
    final m = value.month.toString().padLeft(2, '0');
    final d = value.day.toString().padLeft(2, '0');
    return '${value.year.toString().padLeft(4, '0')}-$m-$d';
  }

  /// `yyyy-MM-dd` の文字列から日付（その日の0時）を作る
  static DateTime _parseDate(String value) {
    final parts = value.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  static TimetableEntry _fromRow(Map<String, Object?> row) {
    return TimetableEntry(
      classId: row['class_id']! as String,
      date: _parseDate(row['date']! as String),
      period: row['period']! as int,
      subjectId: row['subject_id']! as String,
      subjectName: row['subject_name']! as String,
      teacher: row['teacher']! as String,
      room: row['room']! as String,
      notice: row['notice']! as String,
      isExam: (row['is_exam']! as int) == 1,
    );
  }
}
