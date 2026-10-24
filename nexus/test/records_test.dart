import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/records/records_repository.dart';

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
}
