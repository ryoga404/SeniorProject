import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/application/application_repository.dart';
import 'package:nexus/features/application/sqflite_application_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  Future<(SqfliteApplicationRepository, Database)> createRepository() async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    await db.insert('users', {
      'user_id': 'student-1',
      'email': 'student@example.com',
      'password_hash': 'hash',
      'role': 'student',
      'created_at': DateTime(2026).toIso8601String(),
    });
    await db.insert('users', {
      'user_id': 'teacher-1',
      'email': 'teacher@example.com',
      'password_hash': 'hash',
      'role': 'teacher',
      'created_at': DateTime(2026).toIso8601String(),
    });
    return (SqfliteApplicationRepository(db), db);
  }

  tearDown(() async {
    // 各テストはインメモリDBを使うため、個別のクローズはテスト本体で行う。
  });

  test('申請中と却下後は同じ申請を編集して再提出できる', () async {
    final (repository, db) = await createRepository();
    final created = await repository.submit(
      applicantUserId: 'student-1',
      type: 'absence',
      payload: {'title': '欠席', 'details': '午前'},
    );

    final edited = await repository.submit(
      applicantUserId: 'student-1',
      type: 'absence',
      applicationId: created.id,
      payload: {'title': '欠席', 'details': '終日'},
    );
    expect(edited.id, created.id);
    expect(edited.status, ApplicationStatus.pending);
    expect(edited.payload['details'], '終日');

    await repository.reject(
      applicationId: created.id,
      reviewerUserId: 'teacher-1',
      reason: '内容を確認してください',
    );
    final rejected = await repository.findById(created.id);
    expect(rejected!.status, ApplicationStatus.rejected);

    final resubmitted = await repository.submit(
      applicantUserId: 'student-1',
      type: 'absence',
      applicationId: created.id,
      payload: {'title': '欠席', 'details': '修正済み'},
    );
    expect(resubmitted.status, ApplicationStatus.pending);
    expect(resubmitted.rejectionReason, isEmpty);
    await db.close();
  });

  test('承認後は編集できず、教師だけが審査できる', () async {
    final (repository, db) = await createRepository();
    final created = await repository.submit(
      applicantUserId: 'student-1',
      type: 'late',
      payload: {'title': '遅刻', 'details': '電車遅延'},
    );
    await repository.approve(
      applicationId: created.id,
      reviewerUserId: 'teacher-1',
    );
    final approved = await repository.findById(created.id);
    expect(approved!.status, ApplicationStatus.approved);

    await expectLater(
      () => repository.submit(
        applicantUserId: 'student-1',
        type: 'late',
        applicationId: created.id,
        payload: {'title': '遅刻', 'details': '変更'},
      ),
      throwsA(isA<ApplicationPermissionException>()),
    );
    await db.close();
  });

  test('教室使用は承認済みの時間帯だけ重複を拒否する', () async {
    final (repository, db) = await createRepository();
    final classroom = await repository.addClassroom(
      name: 'A-101',
      createdBy: 'teacher-1',
    );
    final first = await repository.submit(
      applicantUserId: 'student-1',
      type: 'classroom',
      payload: {
        'classroomId': classroom.id,
        'usageDate': '2026-10-15',
        'startHour': '10',
        'endHour': '12',
      },
    );
    final pendingSecond = await repository.submit(
      applicantUserId: 'student-1',
      type: 'classroom',
      payload: {
        'classroomId': classroom.id,
        'usageDate': '2026-10-15',
        'startHour': '11',
        'endHour': '13',
      },
    );
    expect(pendingSecond.status, ApplicationStatus.pending);

    await repository.approve(
      applicationId: first.id,
      reviewerUserId: 'teacher-1',
    );
    await expectLater(
      () => repository.submit(
        applicantUserId: 'student-1',
        type: 'classroom',
        payload: {
          'classroomId': classroom.id,
          'usageDate': '2026-10-15',
          'startHour': '11',
          'endHour': '13',
        },
      ),
      throwsA(isA<ApplicationPermissionException>()),
    );
    await db.close();
  });
}
