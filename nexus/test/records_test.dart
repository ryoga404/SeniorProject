import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/records/records_repository.dart';
import 'package:nexus/features/records/records_screen.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';

void main() {
  test('教員は登録済みの出席を「未登録」に戻せるが、学生は戻せない', () async {
    final repo = InMemoryAcademicRecordsRepository();
    final date = DateTime(2026, 10, 10);
    await repo.saveAttendance(
      record: AttendanceRecord(
        id: 0,
        classId: 'A',
        studentId: 'student-1',
        date: date,
        subjectId: 'MATH',
        period: 1,
        status: AttendanceStatus.absent,
        recordedBy: 'teacher-1',
      ),
      actorId: 'teacher-1',
      actorRole: UserRole.teacher,
    );

    await expectLater(
      repo.deleteAttendance(
        classId: 'A',
        studentId: 'student-1',
        date: date,
        subjectId: 'MATH',
        period: 1,
        actorRole: UserRole.student,
      ),
      throwsA(isA<RecordsPermissionException>()),
    );

    await repo.deleteAttendance(
      classId: 'A',
      studentId: 'student-1',
      date: date,
      subjectId: 'MATH',
      period: 1,
      actorRole: UserRole.teacher,
    );
    expect(
      await repo.attendance(userId: 'teacher-1', role: UserRole.teacher),
      isEmpty,
    );
  });

  test('学生は自分の出席・成績だけを閲覧でき、登録はできない', () async {
    final repo = InMemoryAcademicRecordsRepository();
    final date = DateTime(2026, 10, 10);

    await repo.saveAttendance(
      record: AttendanceRecord(
        id: 0,
        classId: 'A',
        studentId: 'student-1',
        date: date,
        subjectId: 'MATH',
        period: 1,
        status: AttendanceStatus.present,
        recordedBy: 'teacher-1',
      ),
      actorId: 'teacher-1',
      actorRole: UserRole.teacher,
    );
    await repo.saveGrade(
      record: GradeRecord(
        id: 0,
        classId: 'A',
        studentId: 'student-2',
        subjectId: 'MATH',
        term: '前期',
        score: 80,
        recordedBy: 'teacher-1',
      ),
      actorId: 'teacher-1',
      actorRole: UserRole.teacher,
    );

    final attendance = await repo.attendance(
      userId: 'student-1',
      role: UserRole.student,
    );
    final grades = await repo.grades(
      userId: 'student-1',
      role: UserRole.student,
    );
    expect(attendance, hasLength(1));
    expect(attendance.single.studentId, 'student-1');
    expect(grades, isEmpty);

    await expectLater(
      repo.saveGrade(
        record: GradeRecord(
          id: 0,
          classId: 'A',
          studentId: 'student-1',
          subjectId: 'MATH',
          term: '前期',
          score: 90,
          recordedBy: 'student-1',
        ),
        actorId: 'student-1',
        actorRole: UserRole.student,
      ),
      throwsA(isA<RecordsPermissionException>()),
    );
  });

  group('学生向け 出席・成績画面', () {
    const student = AppUser(
      id: 'student-1',
      email: 's1@example.com',
      displayName: '学生1',
      role: UserRole.student,
      number: 'S001',
    );
    const teacher = AppUser(
      id: 'teacher-1',
      email: 't1@example.com',
      displayName: '教員1',
      role: UserRole.teacher,
    );

    late InMemoryAcademicRecordsRepository repo;
    late InMemorySubjectRepository subjects;

    setUp(() {
      repo = InMemoryAcademicRecordsRepository();
      subjects = InMemorySubjectRepository(
        seed: const [
          Subject(
            id: 'MATH',
            name: '数学',
            term: Term.firstHalf,
            grade: 1,
            department: '情報',
            absenceLimit: 5,
            credits: 2,
          ),
          Subject(
            id: 'ENG',
            name: '英語',
            term: Term.secondHalf,
            grade: 1,
            department: '情報',
            absenceLimit: 2,
            credits: 2,
          ),
        ],
      );
    });

    testWidgets('記録が空のときは空状態の案内を表示する', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AcademicRecordsScreen(
            repository: repo,
            user: student,
            subjects: subjects,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('出席の記録はまだありません'), findsOneWidget);

      await tester.tap(find.text('成績'));
      await tester.pumpAndSettle();
      expect(find.text('成績はまだ登録されていません'), findsOneWidget);
    });

    testWidgets('出席タブにサマリー・残日数・内訳を表示し、タップで履歴を確認できる', (tester) async {
      await repo.saveAttendance(
        record: AttendanceRecord(
          id: 0,
          classId: 'A',
          studentId: student.id,
          date: DateTime(2026, 5, 1),
          subjectId: 'MATH',
          period: 1,
          status: AttendanceStatus.absent,
          note: '体調不良',
          recordedBy: teacher.id,
        ),
        actorId: teacher.id,
        actorRole: teacher.role,
      );
      await repo.saveAttendance(
        record: AttendanceRecord(
          id: 0,
          classId: 'A',
          studentId: student.id,
          date: DateTime(2026, 5, 2),
          subjectId: 'MATH',
          period: 2,
          status: AttendanceStatus.present,
          recordedBy: teacher.id,
        ),
        actorId: teacher.id,
        actorRole: teacher.role,
      );
      for (var p = 1; p <= 2; p++) {
        await repo.saveAttendance(
          record: AttendanceRecord(
            id: 0,
            classId: 'A',
            studentId: student.id,
            date: DateTime(2026, 5, 3),
            subjectId: 'ENG',
            period: p,
            status: AttendanceStatus.absent,
            recordedBy: teacher.id,
          ),
          actorId: teacher.id,
          actorRole: teacher.role,
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          home: AcademicRecordsScreen(
            repository: repo,
            user: student,
            subjects: subjects,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2科目 ・ 4回'), findsOneWidget);
      expect(find.text('評価不可 1科目'), findsOneWidget);
      expect(find.text('残り 4日'), findsOneWidget);
      expect(find.text('評価不可'), findsOneWidget);

      await tester.tap(find.text('数学'));
      await tester.pumpAndSettle();
      expect(find.text('数学 の出欠履歴'), findsOneWidget);
      expect(find.text('体調不良'), findsOneWidget);
    });

    testWidgets('成績タブで学期絞り込み・サマリー・評価バッジを表示する', (tester) async {
      await repo.saveGrade(
        record: GradeRecord(
          id: 0,
          classId: 'A',
          studentId: student.id,
          subjectId: 'MATH',
          term: '前期',
          score: 92,
          recordedBy: teacher.id,
        ),
        actorId: teacher.id,
        actorRole: teacher.role,
      );
      await repo.saveGrade(
        record: GradeRecord(
          id: 0,
          classId: 'A',
          studentId: student.id,
          subjectId: 'ENG',
          term: '後期',
          score: 50,
          recordedBy: teacher.id,
        ),
        actorId: teacher.id,
        actorRole: teacher.role,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AcademicRecordsScreen(
            repository: repo,
            user: student,
            subjects: subjects,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('成績'));
      await tester.pumpAndSettle();

      expect(find.text('2件'), findsWidgets);
      expect(find.text('71.0点'), findsOneWidget);
      expect(find.text('2単位'), findsWidgets);
      expect(find.text('秀'), findsOneWidget);
      expect(find.text('不可'), findsOneWidget);

      // 前期だけで絞り込む
      await tester.tap(find.widgetWithText(ChoiceChip, '前期'));
      await tester.pumpAndSettle();
      expect(find.text('92.0点'), findsOneWidget);
      expect(find.text('英語'), findsNothing);
    });
  });
}
