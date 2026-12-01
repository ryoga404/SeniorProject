import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/application/application_repository.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';

void main() {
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
