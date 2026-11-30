import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/application/application_repository.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';
import 'package:nexus/features/application/sqflite_application_repository.dart';
import 'package:nexus/features/auth/user.dart';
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
    const users = [
      ('student-1', 'student'),
      ('teacher-1', 'teacher'),
      ('teacher-2', 'teacher'),
      ('admin-1', 'admin'),
    ];
    for (final (id, role) in users) {
      await db.insert('users', {
        'user_id': id,
        'email': '$id@example.com',
        'password_hash': 'hash',
        'role': role,
        'created_at': DateTime(2026).toIso8601String(),
      });
    }
    return (SqfliteApplicationRepository(db), db);
  }

  Future<StudentApplication> submitAbsence(
    SqfliteApplicationRepository repository, {
    String? applicationId,
  }) => repository.submit(
    applicantUserId: 'student-1',
    type: 'absence',
    applicationId: applicationId,
    payload: {'title': '欠席'},
  );

  group('SqfliteApplicationRepository の多段承認', () {
    test('初期の承認ルートは1段階', () async {
      final (repository, db) = await createRepository();
      final route = await repository.approvalRoute('absence');
      expect(route.requiredSteps, 1);
      expect(route.version, 1);
      expect(route.steps.single.roleIds, containsAll(['admin', 'teacher']));
      await db.close();
    });

    test('2次承認まで終わって初めて承認済みになる', () async {
      final (repository, db) = await createRepository();
      await repository.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['admin'],
        ],
        actorUserId: 'admin-1',
      );
      final route = await repository.approvalRoute('absence');
      expect(route.version, 2);
      expect(route.requiredSteps, 2);

      final created = await submitAbsence(repository);
      expect(created.requiredSteps, 2);
      expect(created.isMultiStep, isTrue);
      expect(created.nextStepRoleIds, {'teacher'});
      expect(created.canBeReviewedBy('teacher-1', UserRole.teacher), isTrue);
      expect(created.canBeReviewedBy('admin-1', UserRole.admin), isFalse);

      // 2次の担当は、1次を飛ばして承認できない
      await expectLater(
        () => repository.approve(
          applicationId: created.id,
          reviewerUserId: 'admin-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );

      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'teacher-1',
      );
      final afterFirst = (await repository.findById(created.id))!;
      expect(afterFirst.status, ApplicationStatus.pending);
      expect(afterFirst.approvedSteps, 1);
      expect(afterFirst.approvalProgressLabel, '承認 1/2次');
      expect(afterFirst.approverUserIds, ['teacher-1']);
      expect(afterFirst.nextStepRoleIds, {'admin'});
      expect(afterFirst.canBeReviewedBy('admin-1', UserRole.admin), isTrue);
      expect(afterFirst.canBeReviewedBy('teacher-2', UserRole.teacher), isFalse);

      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'admin-1',
      );
      final approved = (await repository.findById(created.id))!;
      expect(approved.status, ApplicationStatus.approved);
      expect(approved.approvedSteps, 2);
      expect(approved.approverUserIds, ['teacher-1', 'admin-1']);
      expect(approved.nextStepRoleIds, isNull);
      await db.close();
    });

    test('同じ人は2つの次数を続けて承認できない', () async {
      final (repository, db) = await createRepository();
      await repository.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['teacher'],
        ],
        actorUserId: 'admin-1',
      );
      final created = await submitAbsence(repository);
      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'teacher-1',
      );
      final afterFirst = (await repository.findById(created.id))!;
      expect(afterFirst.canBeReviewedBy('teacher-1', UserRole.teacher), isFalse);
      await expectLater(
        () => repository.approve(
          applicationId: created.id,
          reviewerUserId: 'teacher-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );

      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'teacher-2',
      );
      expect(
        (await repository.findById(created.id))!.status,
        ApplicationStatus.approved,
      );
      await db.close();
    });

    test('ルートを変えても、提出済みの申請は提出時のルートで進む', () async {
      final (repository, db) = await createRepository();
      final before = await submitAbsence(repository);
      expect(before.requiredSteps, 1);

      await repository.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['admin'],
        ],
        actorUserId: 'admin-1',
      );
      await repository.approve(
        applicationId: before.id,
        reviewerUserId: 'teacher-1',
      );
      expect(
        (await repository.findById(before.id))!.status,
        ApplicationStatus.approved,
      );

      final after = await submitAbsence(repository);
      expect(after.requiredSteps, 2);
      await db.close();
    });

    test('2次で却下すると、再提出で承認がやり直しになる', () async {
      final (repository, db) = await createRepository();
      await repository.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['admin'],
        ],
        actorUserId: 'admin-1',
      );
      final created = await submitAbsence(repository);
      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'teacher-1',
      );
      await repository.reject(
        applicationId: created.id,
        reviewerUserId: 'admin-1',
        reason: '日付を確認してください',
      );
      final rejected = (await repository.findById(created.id))!;
      expect(rejected.status, ApplicationStatus.rejected);
      expect(rejected.rejectionReason, '日付を確認してください');

      final resubmitted = await submitAbsence(
        repository,
        applicationId: created.id,
      );
      expect(resubmitted.status, ApplicationStatus.pending);
      expect(resubmitted.approvedSteps, 0);
      expect(resubmitted.approverUserIds, isEmpty);
      expect(resubmitted.nextStepRoleIds, {'teacher'});
      expect(resubmitted.revision, 2);
      await db.close();
    });

    test('承認ルートを変えられるのは管理者だけで、内容も検査される', () async {
      final (repository, db) = await createRepository();
      await expectLater(
        () => repository.saveApprovalRoute(
          typeId: 'absence',
          stepRoles: [
            ['teacher'],
          ],
          actorUserId: 'teacher-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );
      await expectLater(
        () => repository.saveApprovalRoute(
          typeId: 'absence',
          stepRoles: const [],
          actorUserId: 'admin-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );
      await expectLater(
        () => repository.saveApprovalRoute(
          typeId: 'absence',
          stepRoles: [
            ['teacher'],
            <String>[],
          ],
          actorUserId: 'admin-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );
      await expectLater(
        () => repository.saveApprovalRoute(
          typeId: 'absence',
          stepRoles: [
            ['student'],
          ],
          actorUserId: 'admin-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );
      // 失敗した保存は、ルートを変えない
      expect((await repository.approvalRoute('absence')).version, 1);
      await db.close();
    });
  });

  group('InMemoryApplicationRepository の多段承認', () {
    test('2次承認まで終わって承認済みになり、同じ人は続けて承認できない', () async {
      final repository = InMemoryApplicationRepository();
      await repository.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['admin'],
        ],
        actorUserId: 'admin-1',
      );
      final created = await repository.submit(
        applicantUserId: 'student-1',
        type: 'absence',
        payload: {'title': '欠席'},
      );
      expect(created.requiredSteps, 2);

      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'teacher-1',
      );
      final afterFirst = (await repository.findById(created.id))!;
      expect(afterFirst.status, ApplicationStatus.pending);
      expect(afterFirst.nextStepRoleIds, {'admin'});
      await expectLater(
        () => repository.approve(
          applicationId: created.id,
          reviewerUserId: 'teacher-1',
        ),
        throwsA(isA<ApplicationPermissionException>()),
      );

      await repository.approve(
        applicationId: created.id,
        reviewerUserId: 'admin-1',
      );
      expect(
        (await repository.findById(created.id))!.status,
        ApplicationStatus.approved,
      );
    });
  });
}
