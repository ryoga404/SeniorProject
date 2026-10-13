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
      where.add('grade = ?');
      args.add(query.grade);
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
      if (schoolClass.grade < 1 || schoolClass.grade > course.years) {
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
        'name': schoolClass.name,
        'created_by': createdBy ?? schoolClass.createdBy,
      });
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
    );
  }
}
