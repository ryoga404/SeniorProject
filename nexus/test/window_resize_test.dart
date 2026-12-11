import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/shell/app_sidebar.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';

const Size _pc = Size(1200, 800);
const Size _phone = Size(360, 640);

Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('画面幅を変えても、開いている会話と下書きが残る', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = _pc;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final authRepo = InMemoryAuthRepository();
    final session = AuthSession(authRepo);
    await session.initialize();
    await session.setUpAdmin('admin@example.com', 'password123');
    final admin = session.currentUser!;
    final student = await authRepo.createUser(
      creatorRole: UserRole.admin,
      user: const NewUser(
        role: UserRole.student,
        email: 's1@example.com',
        lastName: '山田',
        firstName: '太郎',
        lastNameKana: 'やまだ',
        firstNameKana: 'たろう',
        number: 'S001',
        gender: '男性',
        address: '東京都千代田区1-1',
        birthDate: '20050401',
        phone2: '09011112222',
      ),
    );

    final notifRepo = InMemoryNotificationRepository();
    final chatRepo = InMemoryChatRepository();
    final roomId = await chatRepo.openDirectRoom(
      userId: admin.id,
      partnerId: student.id,
    );
    await chatRepo.send(roomId: roomId, senderId: admin.id, body: 'こんにちは');
    final chatCenter = ChatCenter(
      repository: chatRepo,
      notifications: notifRepo,
      session: session,
    );
    addTearDown(chatCenter.dispose);

    await tester.pumpWidget(
      NexusApp(
        subjectRepository: InMemorySubjectRepository(),
        classRepository: InMemoryClassRepository(),
        applicationRepository: InMemoryApplicationRepository(),
        session: session,
        notificationRepository: notifRepo,
        chatCenter: chatCenter,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(AppSidebar),
        matching: find.text('チャット'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(chatRoomTileKey(roomId)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(kChatInputKey), '下書き');

    // PC → スマホ → PC と切り替えても、同じ会話のまま
    for (final size in [_phone, _pc, _phone]) {
      await _resize(tester, size);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.byKey(kChatInputKey), findsOneWidget);
      expect(find.text('下書き'), findsOneWidget);
      expect(
        find.byType(NavigationBar),
        size == _phone ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
