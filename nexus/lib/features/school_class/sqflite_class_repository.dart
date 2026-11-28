import 'package:sqflite/sqflite.dart';

import '../auth/user.dart';
import 'class_repository.dart';
import 'course.dart';
import 'school_class.dart';

/// 端末内のSQLite（sqflite）に保存する実装。
///
/// テーブルの定義は AppDatabase.schema を参照。
class SqfliteClassRepository implements ClassRepository {
  SqfliteClassRepository(this._db);

  final Database _db;

  static const String _coursesTable = 'courses';
  static const String _classesTable = 'classes';

  @override
  Future<List<Course>> courses() async {
    final rows = await _db.query(_coursesTable, orderBy: 'course_id ASC');
    return [for (final row in rows) _courseFromRow(row)];
  }

  @override
  Future<void> addCourse(Course course) async {
    await _db.transaction((txn) async {
      final exists = await txn.query(
        _coursesTable,
        columns: ['course_id'],
        where: 'course_id = ?',
        whereArgs: [course.id],
        limit: 1,
      );
      if (exists.isNotEmpty) throw DuplicateCourseException(course.id);

      await txn.insert(_coursesTable, {
        'course_id': course.id,
        'name': course.name,
        'years': course.years,
      });
    });
  }

  @override
  Future<List<SchoolClass>> search(ClassQuery query) async {
    final where = <String>[];
    final args = <Object?>[];
    if (query.year != null) {
      where.add('school_year = ?');
      args.add(query.year);
    }
    if (query.courseId != null) {
      where.add('course_id = ?');
      args.add(query.courseId);
    }
    if (query.grade != null) {
      // 複数学年のクラス（学科混合）は、追加の学年にも一致させる
      where.add("(grade = ? OR (',' || extra_grades || ',') LIKE ?)");
      args.add(query.grade);
      args.add('%,${query.grade},%');
    }

    final rows = await _db.query(
      _classesTable,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'school_year DESC, grade ASC, course_id ASC, name ASC',
    );
    return [for (final row in rows) _classFromRow(row)];
  }

  @override
  Future<SchoolClass?> findById(String id) async {
    final rows = await _db.query(
      _classesTable,
      where: 'class_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _classFromRow(rows.first);
  }

  @override
  Future<void> create(
    SchoolClass schoolClass, {
    String? createdBy,
    UserRole? creatorRole,
  }) async {
    if (creatorRole != null && !creatorRole.isTeacher) {
      throw const ClassCreationPermissionException();
    }
    // 確認から登録までを1つのトランザクションにして、確認後に割り込まれないようにする
    await _db.transaction((txn) async {
      final courseRows = await txn.query(
        _coursesTable,
        where: 'course_id = ?',
        whereArgs: [schoolClass.courseId],
        limit: 1,
      );
      if (courseRows.isEmpty) {
        throw CourseNotFoundException(schoolClass.courseId);
      }
      final course = _courseFromRow(courseRows.first);
      if (schoolClass.grades.any((g) => g < 1 || g > course.years)) {
        throw InvalidGradeException(course);
      }

      final sameId = await txn.query(
        _classesTable,
        columns: ['class_id'],
        where: 'class_id = ?',
        whereArgs: [schoolClass.id],
        limit: 1,
      );
      if (sameId.isNotEmpty) throw DuplicateClassException(schoolClass.id);

      final sameName = await txn.query(
        _classesTable,
        columns: ['class_id'],
        where: 'school_year = ? AND course_id = ? AND grade = ? AND name = ?',
        whereArgs: [
          schoolClass.year,
          schoolClass.courseId,
          schoolClass.grade,
          schoolClass.name,
        ],
        limit: 1,
      );
      if (sameName.isNotEmpty) throw DuplicateClassNameException(schoolClass);

      await txn.insert(_classesTable, {
        'class_id': schoolClass.id,
        'school_year': schoolClass.year,
        'course_id': schoolClass.courseId,
        'grade': schoolClass.grade,
        'extra_grades': encodeExtraGrades(
          schoolClass.extraGrades.where((g) => g != schoolClass.grade),
        ),
        'name': schoolClass.name,
        'created_by': createdBy ?? schoolClass.createdBy,
      });
    });
  }

  @override
  Future<void> update(
    SchoolClass schoolClass, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    await _db.transaction((txn) async {
      final current = await _findClass(txn, schoolClass.id);
      if (current == null) throw ClassNotFoundException(schoolClass.id);
      if (!canManageClass(current, actorId: actorId, actorRole: actorRole)) {
        throw const ClassEditPermissionException();
      }
      final courseRows = await txn.query(
        _coursesTable,
        where: 'course_id = ?',
        whereArgs: [current.courseId],
        limit: 1,
      );
      if (courseRows.isNotEmpty) {
        final course = _courseFromRow(courseRows.first);
        if (schoolClass.grades.any((g) => g < 1 || g > course.years)) {
          throw InvalidGradeException(course);
        }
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
      final sameName = await txn.query(
        _classesTable,
        columns: ['class_id'],
        where: 'school_year = ? AND course_id = ? AND grade = ? AND name = ? '
            'AND class_id != ?',
        whereArgs: [
          edited.year,
          edited.courseId,
          edited.grade,
          edited.name,
          edited.id,
        ],
        limit: 1,
      );
      if (sameName.isNotEmpty) throw DuplicateClassNameException(edited);

      await txn.update(
        _classesTable,
        {
          'grade': edited.grade,
          'extra_grades': encodeExtraGrades(edited.extraGrades),
          'name': edited.name,
        },
        where: 'class_id = ?',
        whereArgs: [edited.id],
      );
    });
  }

  /// クラスを削除する。これだけで消えてよいもの（所属メンバー）以外のデータがあれば断る。
  static const List<String> _tablesBlockingClassDelete = [
    'timetable_entries',
    'class_posts',
    'class_files',
    'attendance_records',
    'grade_records',
  ];

  @override
  Future<void> delete(
    String id, {
    String? actorId,
    UserRole? actorRole,
  }) async {
    await _db.transaction((txn) async {
      final current = await _findClass(txn, id);
      if (current == null) throw ClassNotFoundException(id);
      if (!canManageClass(current, actorId: actorId, actorRole: actorRole)) {
        throw const ClassEditPermissionException();
      }
      for (final table in _tablesBlockingClassDelete) {
        final rows = await txn.query(
          table,
          columns: ['class_id'],
          where: 'class_id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isNotEmpty) throw const ClassInUseException();
      }
      // class_members は ON DELETE CASCADE で一緒に消える
      await txn.delete(_classesTable, where: 'class_id = ?', whereArgs: [id]);
    });
  }

  Future<SchoolClass?> _findClass(DatabaseExecutor db, String id) async {
    final rows = await db.query(
      _classesTable,
      where: 'class_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _classFromRow(rows.first);
  }

  @override
  Future<void> updateCourse(Course course) async {
    await _db.transaction((txn) async {
      final exists = await txn.query(
        _coursesTable,
        columns: ['course_id'],
        where: 'course_id = ?',
        whereArgs: [course.id],
        limit: 1,
      );
      if (exists.isEmpty) throw CourseNotFoundException(course.id);
      final maxRows = await txn.rawQuery(
        'SELECT MAX(grade) AS max_grade FROM $_classesTable WHERE course_id = ?',
        [course.id],
      );
      final maxGrade = (maxRows.first['max_grade'] as int?) ?? 0;
      if (course.years < maxGrade) {
        throw CourseYearsConflictException(course, maxGrade);
      }
      await txn.update(
        _coursesTable,
        {'name': course.name, 'years': course.years},
        where: 'course_id = ?',
        whereArgs: [course.id],
      );
    });
  }

  @override
  Future<void> deleteCourse(String id) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        _coursesTable,
        where: 'course_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) throw CourseNotFoundException(id);
      final used = await txn.query(
        _classesTable,
        columns: ['class_id'],
        where: 'course_id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (used.isNotEmpty) {
        throw CourseInUseException(_courseFromRow(rows.first));
      }
      await txn.delete(_coursesTable, where: 'course_id = ?', whereArgs: [id]);
    });
  }

  @override
  Future<List<int>> years() async {
    final rows = await _db.rawQuery(
      'SELECT DISTINCT school_year FROM $_classesTable '
      'ORDER BY school_year DESC',
    );
    return [for (final row in rows) row['school_year']! as int];
  }

  static Course _courseFromRow(Map<String, Object?> row) {
    return Course(
      id: row['course_id']! as String,
      name: row['name']! as String,
      years: row['years']! as int,
    );
  }

  static SchoolClass _classFromRow(Map<String, Object?> row) {
    return SchoolClass(
      id: row['class_id']! as String,
      year: row['school_year']! as int,
      courseId: row['course_id']! as String,
      grade: row['grade']! as int,
      name: row['name']! as String,
      createdBy: row['created_by'] as String?,
      extraGrades: decodeExtraGrades(row['extra_grades'] as String?),
    );
  }
}
