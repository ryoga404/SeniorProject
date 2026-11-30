import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/subject/sqflite_subject_repository.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  Future<void> addTeacher(Database db, String userId, String number) async {
    await db.insert('users', {
      'user_id': userId,
      'email': '$userId@example.com',
      'password_hash': 'hash',
      'role': 'teacher',
      'created_at': DateTime(2026).toIso8601String(),
    });
    await db.insert('teacher_masters', {
      'user_id': userId,
      'last_name': '山田',
      'first_name': userId,
    });
    await db.insert('teachers', {
      'user_id': userId,
      'last_name': '山田',
      'first_name': userId,
      'teacher_number': number,
    });
  }

  Future<(SqfliteSubjectRepository, Database)> createRepository() async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    for (var i = 1; i <= 4; i++) {
      await addTeacher(db, 'teacher-$i', 'T00$i');
    }
    return (SqfliteSubjectRepository(db), db);
  }

  const base = Subject(
    id: 'M1',
    name: '数学',
    term: Term.firstHalf,
    grade: 1,
    department: '共通',
  );

  group('SqfliteSubjectRepository の担当教員（複数登録）', () {
    test('担当教員を3人まで登録でき、登録順に取り出せる', () async {
      final (repository, db) = await createRepository();
      await repository.create(
        base.copyWith(teacherNumbers: ['T003', 'T001', 'T002']),
      );
      final saved = await repository.findById('M1');
      expect(saved!.teacherNumbers, ['T003', 'T001', 'T002']);
      await db.close();
    });

    test('担当教員を後から増やす・減らす・外すことができる', () async {
      final (repository, db) = await createRepository();
      await repository.create(base);
      expect((await repository.findById('M1'))!.teacherNumbers, isEmpty);

      await repository.update(base.copyWith(teacherNumbers: ['T001', 'T002']));
      expect((await repository.findById('M1'))!.teacherNumbers, [
        'T001',
        'T002',
      ]);

      await repository.update(base.copyWith(teacherNumbers: ['T002']));
      expect((await repository.findById('M1'))!.teacherNumbers, ['T002']);

      await repository.update(base.copyWith(teacherNumbers: const []));
      expect((await repository.findById('M1'))!.teacherNumbers, isEmpty);
      await db.close();
    });

    test('4人以上は登録できない', () async {
      final (repository, db) = await createRepository();
      await expectLater(
        () => repository.create(
          base.copyWith(teacherNumbers: ['T001', 'T002', 'T003', 'T004']),
        ),
        throwsA(isA<SubjectRepositoryException>()),
      );
      expect(await repository.findById('M1'), isNull);
      await db.close();
    });

    test('同じ教員の重複登録・未登録の教員番号は登録できない', () async {
      final (repository, db) = await createRepository();
      await expectLater(
        () => repository.create(
          base.copyWith(teacherNumbers: ['T001', 'T001']),
        ),
        throwsA(isA<SubjectRepositoryException>()),
      );
      await expectLater(
        () => repository.create(
          base.copyWith(teacherNumbers: ['T001', 'T999']),
        ),
        throwsA(isA<SubjectRepositoryException>()),
      );
      expect(await repository.findById('M1'), isNull);
      await db.close();
    });

    test('担当教員が退職などで消えても、科目は残り担当だけが外れる', () async {
      final (repository, db) = await createRepository();
      await repository.create(
        base.copyWith(teacherNumbers: ['T001', 'T002']),
      );
      // ON DELETE SET NULL: 教員の行を消すと、その枠だけが NULL になる
      await db.delete('teacher_role_grants',
          where: 'teacher_user_id = ?', whereArgs: ['teacher-1']);
      await db.delete('teachers', where: 'user_id = ?', whereArgs: ['teacher-1']);
      final saved = await repository.findById('M1');
      expect(saved, isNotNull);
      expect(saved!.teacherNumbers, ['T002']);
      await db.close();
    });
  });
}
