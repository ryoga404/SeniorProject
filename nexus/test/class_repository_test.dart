import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/school_class/sqflite_class_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const infoSystem = Course(id: 'IS', name: '情報システム科', years: 3);
const infoProcessing = Course(id: 'IP', name: '情報処理科', years: 2);

const is1a = SchoolClass(
  id: 'IS1A-2026',
  year: 2026,
  courseId: 'IS',
  grade: 1,
  name: '1年A組',
);

/// メモリ版とSQLite版が同じ規則で動くことを、同じテストで確かめる
void classRepositoryContract(
  String label,
  Future<ClassRepository> Function() open,
) {
  group(label, () {
    late ClassRepository repo;

    setUp(() async {
      repo = await open();
      await repo.addCourse(infoSystem);
      await repo.addCourse(infoProcessing);
    });

    test('学科は学科ID順に取得できる', () async {
      expect(await repo.courses(), [infoProcessing, infoSystem]);
    });

    test('同じ学科IDは追加できない', () async {
      await expectLater(
        repo.addCourse(const Course(id: 'IS', name: '別の学科', years: 2)),
        throwsA(isA<DuplicateCourseException>()),
      );
      expect(await repo.courses(), hasLength(2));
    });

    test('クラスを作成すると取得できる', () async {
      await repo.create(is1a);

      expect(await repo.findById('IS1A-2026'), is1a);
      expect(await repo.search(const ClassQuery()), [is1a]);
    });

    test('学生はクラスを作成できない', () async {
      await expectLater(
        repo.create(is1a, createdBy: 'student-1', creatorRole: UserRole.student),
        throwsA(isA<ClassCreationPermissionException>()),
      );
    });

    test('存在しないクラスIDは null', () async {
      expect(await repo.findById('NONE'), isNull);
    });

    test('同じクラスIDは作成できない', () async {
      await repo.create(is1a);

      await expectLater(
        repo.create(
          const SchoolClass(
            id: 'IS1A-2026',
            year: 2027,
            courseId: 'IP',
            grade: 2,
            name: '別のクラス',
          ),
        ),
        throwsA(isA<DuplicateClassException>()),
      );
      expect(await repo.search(const ClassQuery()), [is1a]);
    });

    test('同じ年度・学科・学年・クラス名は、クラスIDが違っても作成できない', () async {
      await repo.create(is1a);

      await expectLater(
        repo.create(
          const SchoolClass(
            id: 'OTHER',
            year: 2026,
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ),
        throwsA(isA<DuplicateClassNameException>()),
      );
    });

    test('年度・学科・学年のどれかが違えば、同じクラス名でも作成できる', () async {
      await repo.create(is1a);

      await repo.create(
        const SchoolClass(
            id: 'A', year: 2027, courseId: 'IS', grade: 1, name: '1年A組'),
      );
      await repo.create(
        const SchoolClass(
            id: 'B', year: 2026, courseId: 'IP', grade: 1, name: '1年A組'),
      );
      await repo.create(
        const SchoolClass(
            id: 'C', year: 2026, courseId: 'IS', grade: 2, name: '1年A組'),
      );

      expect(await repo.search(const ClassQuery()), hasLength(4));
    });

    test('存在しない学科のクラスは作成できない', () async {
      await expectLater(
        repo.create(
          const SchoolClass(
            id: 'X',
            year: 2026,
            courseId: 'NONE',
            grade: 1,
            name: '1年A組',
          ),
        ),
        throwsA(isA<CourseNotFoundException>()),
      );
    });

    test('学年は 1 〜 学科の修業年限 の範囲でしか作成できない', () async {
      SchoolClass withGrade(String id, String courseId, int grade) =>
          SchoolClass(
            id: id,
            year: 2026,
            courseId: courseId,
            grade: grade,
            name: 'クラス$id',
          );

      // 情報システム科は3年制
      await repo.create(withGrade('a', 'IS', 3));
      await expectLater(
        repo.create(withGrade('b', 'IS', 4)),
        throwsA(isA<InvalidGradeException>()),
      );
      await expectLater(
        repo.create(withGrade('c', 'IS', 0)),
        throwsA(isA<InvalidGradeException>()),
      );

      // 情報処理科は2年制
      await repo.create(withGrade('d', 'IP', 2));
      await expectLater(
        repo.create(withGrade('e', 'IP', 3)),
        throwsA(isA<InvalidGradeException>()),
      );
    });

    test('検索結果は 年度（新しい順）→ 学年 → 学科ID → クラス名 の順', () async {
      const items = [
        SchoolClass(
            id: '1', year: 2025, courseId: 'IS', grade: 1, name: '1年A組'),
        SchoolClass(
            id: '2', year: 2026, courseId: 'IS', grade: 2, name: '2年A組'),
        SchoolClass(
            id: '3', year: 2026, courseId: 'IS', grade: 1, name: '1年B組'),
        SchoolClass(
            id: '4', year: 2026, courseId: 'IP', grade: 1, name: '1年A組'),
        SchoolClass(
            id: '5', year: 2026, courseId: 'IS', grade: 1, name: '1年A組'),
      ];
      for (final item in items) {
        await repo.create(item);
      }

      final ids = [
        for (final c in await repo.search(const ClassQuery())) c.id,
      ];
      expect(ids, ['4', '5', '3', '2', '1']);
    });

    test('年度・学科・学年で絞り込める', () async {
      const items = [
        SchoolClass(
            id: '1', year: 2025, courseId: 'IS', grade: 1, name: '1年A組'),
        SchoolClass(
            id: '2', year: 2026, courseId: 'IS', grade: 2, name: '2年A組'),
        SchoolClass(
            id: '3', year: 2026, courseId: 'IP', grade: 1, name: '1年A組'),
      ];
      for (final item in items) {
        await repo.create(item);
      }

      Future<List<String>> ids(ClassQuery query) async =>
          [for (final c in await repo.search(query)) c.id];

      expect(await ids(const ClassQuery(year: 2026)), ['3', '2']);
      expect(await ids(const ClassQuery(courseId: 'IS')), ['2', '1']);
      expect(await ids(const ClassQuery(grade: 1)), ['3', '1']);
      expect(
        await ids(const ClassQuery(year: 2026, courseId: 'IS', grade: 2)),
        ['2'],
      );
      expect(await ids(const ClassQuery(year: 2030)), isEmpty);
    });

    test('クラスのある年度は新しい順・重複なしで取得できる', () async {
      expect(await repo.years(), isEmpty);

      const items = [
        SchoolClass(
            id: '1', year: 2025, courseId: 'IS', grade: 1, name: '1年A組'),
        SchoolClass(
            id: '2', year: 2026, courseId: 'IS', grade: 1, name: '1年A組'),
        SchoolClass(
            id: '3', year: 2026, courseId: 'IS', grade: 1, name: '1年B組'),
      ];
      for (final item in items) {
        await repo.create(item);
      }

      expect(await repo.years(), [2026, 2025]);
    });
  });
}

void main() {
  setUpAll(sqfliteFfiInit);

  classRepositoryContract(
    'InMemoryClassRepository',
    () async => InMemoryClassRepository(),
  );

  group('SqfliteClassRepository', () {
    final opened = <Database>[];

    Future<Database> openMemory() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      opened.add(db);
      return db;
    }

    tearDown(() async {
      for (final db in opened) {
        await db.close();
      }
      opened.clear();
    });

    classRepositoryContract(
      'クラスの規則',
      () async => SqfliteClassRepository(await openMemory()),
    );

    test('学科とクラスのテーブルが作られる', () async {
      final db = await openMemory();

      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('courses', 'classes')",
      );
      expect({for (final row in rows) row['name']}, {'courses', 'classes'});
    });

    test('外部キー制約が有効で、存在しない学科のクラスは直接でも登録できない', () async {
      final db = await openMemory();

      await expectLater(
        db.insert('classes', {
          'class_id': 'X',
          'school_year': 2026,
          'course_id': 'NONE',
          'grade': 1,
          'name': '1年A組',
        }),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('データベースを開き直しても、登録した内容が残っている', () async {
      final dir = Directory.systemTemp.createTempSync('nexus_db_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/test.db';

      var db = await AppDatabase.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      final first = SqfliteClassRepository(db);
      await first.addCourse(infoSystem);
      await first.create(is1a);
      await db.close();

      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final second = SqfliteClassRepository(db);

      expect(await second.courses(), [infoSystem]);
      expect(await second.findById('IS1A-2026'), is1a);
    });
  });
}
