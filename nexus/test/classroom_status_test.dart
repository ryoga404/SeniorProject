import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/application/application_repository.dart';
import 'package:nexus/features/application/classroom_status_screen.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';

Future<InMemoryApplicationRepository> _repositoryWithReservation() async {
  final repository = InMemoryApplicationRepository();
  final classroom = await repository.addClassroom(
    name: '教室A',
    createdBy: 'admin',
  );
  final now = DateTime.now();
  final date =
      '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
  final application = await repository.submit(
    applicantUserId: 'student',
    type: 'classroom',
    payload: {
      'classroomId': classroom.id,
      'usageDate': date,
      'startMinute': '540',
      'endMinute': '660',
      'applicantName': '申請者',
    },
  );
  await repository.approve(
    applicationId: application.id,
    reviewerUserId: 'admin',
  );
  return repository;
}

void main() {
  test('予約済みまたは禁止の時間帯と重なる教室申請は拒否される', () async {
    final repository = await _repositoryWithReservation();
    final classroom = (await repository.classrooms()).single;
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    await expectLater(
      repository.submit(
        applicantUserId: 'another-student',
        type: 'classroom',
        payload: {
          'classroomId': classroom.id,
          'usageDate': date,
          'startMinute': '600',
          'endMinute': '720',
        },
      ),
      throwsA(
        isA<ApplicationPermissionException>().having(
          (error) => error.message,
          'message',
          contains('予約済み'),
        ),
      ),
    );

    await repository.saveClassroomBlockedSlots(
      slots: [
        ClassroomTimeSlot(
          classroomId: classroom.id,
          usageDate: date,
          startMinute: 720,
          endMinute: 780,
        ),
      ],
      actorUserId: 'admin',
    );
    await expectLater(
      repository.submit(
        applicantUserId: 'another-student',
        type: 'classroom',
        payload: {
          'classroomId': classroom.id,
          'usageDate': date,
          'startMinute': '750',
          'endMinute': '810',
        },
      ),
      throwsA(
        isA<ApplicationPermissionException>().having(
          (error) => error.message,
          'message',
          contains('使用禁止'),
        ),
      ),
    );
  });

  testWidgets('承認済み枠は名前なしのグレー表示で、管理者は複数の禁止枠を設定・解除できる', (tester) async {
    final repository = await _repositoryWithReservation();
    final classroom = (await repository.classrooms()).single;
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassroomStatusScreen(
            repository: repository,
            creatorUserId: 'admin',
            canManageBlockedSlots: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('申請者'), findsNothing);
    expect(
      find.byKey(
        ValueKey('classroom_approved_${classroom.id}_${date}_540_660'),
      ),
      findsOneWidget,
    );

    final firstBlock = ValueKey(
      'classroom_blocked_${classroom.id}_${date}_720_780',
    );
    final secondBlock = ValueKey(
      'classroom_blocked_${classroom.id}_${date}_780_840',
    );
    await tester.tap(
      find.byKey(ValueKey('classroom_block_candidate_${date}_12')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('classroom_block_candidate_${date}_13')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(firstBlock), findsOneWidget);
    expect(find.byKey(secondBlock), findsOneWidget);

    await tester.tap(find.byKey(firstBlock));
    await tester.pumpAndSettle();
    expect(find.byKey(firstBlock), findsNothing);
    expect((await repository.classroomUsage()).blockedSlots, hasLength(1));
  });

  testWidgets('時間の見出しは固定され、複数時間の予約は1つのセルになる', (tester) async {
    final repository = await _repositoryWithReservation();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassroomStatusScreen(
            repository: repository,
            creatorUserId: 'admin',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final timeHeader = find.text('時間');
    final headerTop = tester.getTopLeft(timeHeader).dy;
    final hourEight = find.text('8:00');
    final hourEightTop = tester.getTopLeft(hourEight).dy;
    expect(find.text('0:00'), findsNothing);
    expect(find.text('1:00'), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final reservation = find.byKey(
      ValueKey('classroom_approved_classroom-1_${date}_540_660'),
    );
    expect(reservation, findsOneWidget);
    expect(tester.getSize(reservation).height, 112);
    final timeNineCenter = tester.getRect(find.text('9:00')).center.dy;
    final reservationTop = tester.getTopLeft(reservation).dy;
    expect(timeNineCenter, reservationTop);

    await tester.drag(
      find.byKey(const ValueKey('classroom_hour_scroll')),
      const Offset(0, 100),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(timeHeader).dy, headerTop);
    expect(tester.getTopLeft(hourEight).dy, isNot(hourEightTop));

    final hourScroll = find.byKey(const ValueKey('classroom_hour_scroll'));
    await tester.drag(hourScroll, const Offset(0, -5000));
    await tester.pumpAndSettle();
    final scrollRect = tester.getRect(hourScroll);
    final lastHourRect = tester.getRect(find.text('23:00'));
    expect(scrollRect.bottom - lastHourRect.bottom, lessThan(56));

    await tester.tap(find.byKey(const ValueKey('classroom_status_reload')));
    await tester.pumpAndSettle();
    final currentHour = DateTime.now().hour;
    final currentHourLabel = find.text('$currentHour:00');
    expect(scrollRect.overlaps(tester.getRect(currentHourLabel)), isTrue);
  });
}
