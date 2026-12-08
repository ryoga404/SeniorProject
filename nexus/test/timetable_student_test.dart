import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';

void main() {
  final date = DateTime(2026, 12, 7);
  final entry = TimetableEntry(
    classId: 'A',
    date: date,
    period: 1,
    subjectId: 'NW',
    subjectName: 'ネットワーク',
  );

  /// 操作中の学生。null は教員
  String? student;
  late InMemoryTimetableRepository repository;

  setUp(() {
    student = null;
    repository = InMemoryTimetableRepository(
      classRepository: InMemoryClassRepository(
        courses: [const Course(id: 'IS', name: '情報システム科', years: 3)],
        classes: [
          SchoolClass(
            id: 'A',
            year: 2026,
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ],
      ),
      subjectRepository: InMemorySubjectRepository(
        seed: const [
          Subject(
            id: 'NW',
            name: 'ネットワーク',
            term: Term.firstHalf,
            grade: 1,
            department: '情報システム科',
          ),
        ],
      ),
      studentId: () => student,
    );
  });

  test('学生が登録したコマは、本人にしか見えない', () async {
    student = 's1';
    await repository.save(entry);
    expect((await repository.findAll()).single.isPersonal, isTrue);

    student = 's2';
    expect(await repository.findAll(), isEmpty);

    student = null;
    expect(await repository.findAll(), isEmpty);
  });

  test('教員が設定したマスは、学生が上書き・削除できない', () async {
    await repository.save(entry);
    student = 's1';

    await expectLater(
      repository.save(entry.copyWith(room: 'X')),
      throwsA(isA<TimetableCellLockedException>()),
    );
    await expectLater(
      repository.delete('A', date, 1),
      throwsA(isA<TimetableCellLockedException>()),
    );
  });

  test('あとから教員が設定したマスは、教員の内容が表示される', () async {
    student = 's1';
    await repository.save(entry.copyWith(room: '自分用'));
    student = null;
    await repository.save(entry.copyWith(room: 'A101'));
    student = 's1';

    final shown = (await repository.findAll()).single;
    expect(shown.room, 'A101');
    expect(shown.isPersonal, isFalse);
  });
}
