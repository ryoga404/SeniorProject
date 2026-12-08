import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    final reservation = find.byKey(
      const ValueKey('classroom_reservation_application-1'),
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
