import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/notification/app_notification.dart';
import 'package:nexus/features/notification/notification_center.dart';
import 'package:nexus/features/notification/notification_repository.dart';
import 'package:nexus/features/notification/system_notifier.dart';

const _me = AppUser(
  id: 'me',
  email: 'me@example.com',
  role: UserRole.student,
  displayName: '自分 太郎',
);

const _partner = AppUser(
  id: 'partner',
  email: 'partner@example.com',
  role: UserRole.teacher,
  displayName: '相手 花子',
);

void main() {
  group('チャットの共通関数', () {
    test('1対1の会話IDは、どちらから作っても同じになる', () {
      expect(directRoomId('a', 'b'), directRoomId('b', 'a'));
      expect(directRoomId('a', 'b'), isNot(directRoomId('a', 'c')));
    });

    test('メッセージは前後の空白を取り除き、空・長すぎはエラーになる', () {
      expect(validateChatBody('  こんにちは \n'), 'こんにちは');
      expect(
        () => validateChatBody('   '),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(
        () => validateChatBody('あ' * (kMaxChatMessageLength + 1)),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(validateChatBody('あ' * kMaxChatMessageLength), isNotEmpty);
    });

    test('要約は改行を1つの空白にし、長ければ省略する', () {
      expect(chatPreview('a\n\n  b'), 'a b');
      final long = chatPreview('あ' * (kChatPreviewLength + 10));
      expect(long.length, kChatPreviewLength + 1);
      expect(long.endsWith('…'), isTrue);
    });
  });

  final factories = <String, Future<ChatRepository> Function()>{
    'InMemoryChatRepository': () async => InMemoryChatRepository(),
  };

  for (final entry in factories.entries) {
    group(entry.key, () {
      late ChatRepository repository;
      late String roomId;

      setUp(() async {
        repository = await entry.value();
        roomId = await repository.openDirectRoom(
          userId: 'u1',
          partnerId: 'u2',
        );
      });

      test('同じ2人の会話は、何度開いても・どちらから開いても同じ', () async {
        expect(
          await repository.openDirectRoom(userId: 'u2', partnerId: 'u1'),
          roomId,
        );
        expect(
          await repository.openDirectRoom(userId: 'u1', partnerId: 'u2'),
          roomId,
        );
        expect(await repository.partnerOf(roomId: roomId, userId: 'u1'), 'u2');
        expect(await repository.partnerOf(roomId: roomId, userId: 'u2'), 'u1');
      });

      test('自分自身との会話は作れない', () async {
        expect(
          () => repository.openDirectRoom(userId: 'u1', partnerId: 'u1'),
          throwsA(isA<ChatWithSelfException>()),
        );
      });

      test('メッセージは古い順で返り、afterId で新着だけ取れる', () async {
        final first = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '1つ目',
        );
        await repository.send(roomId: roomId, senderId: 'u2', body: '2つ目');
        await repository.send(roomId: roomId, senderId: 'u1', body: '3つ目');

        final all = await repository.messages(roomId, userId: 'u1');
        expect(all.map((m) => m.body), ['1つ目', '2つ目', '3つ目']);

        final newer = await repository.messages(
          roomId,
          userId: 'u1',
          afterId: first.id,
        );
        expect(newer.map((m) => m.body), ['2つ目', '3つ目']);

        // afterId なしで limit を超えるときは、新しい方を残す
        final latest = await repository.messages(
          roomId,
          userId: 'u1',
          limit: 2,
        );
        expect(latest.map((m) => m.body), ['2つ目', '3つ目']);
      });

      test('送るときに前後の空白を取り除き、空は送れない', () async {
        final message = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '  こんにちは  ',
        );
        expect(message.body, 'こんにちは');
        expect(
          () => repository.send(roomId: roomId, senderId: 'u1', body: '  '),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('参加者ではないユーザーは、読む・送る・既読にするのどれもできない', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'hi');

        expect(
          () => repository.messages(roomId, userId: 'u3'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.send(roomId: roomId, senderId: 'u3', body: 'x'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.markRead(roomId: roomId, userId: 'u3'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.partnerOf(roomId: roomId, userId: 'u3'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('未読は相手が送ったものだけを数え、既読にすると0になる', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'a');
        await repository.send(roomId: roomId, senderId: 'u1', body: 'b');

        expect(await repository.unreadTotal('u2'), 2);
        // 送った本人は、その会話を読んだ扱い
        expect(await repository.unreadTotal('u1'), 0);
        expect((await repository.rooms('u2')).single.unreadCount, 2);

        await repository.markRead(roomId: roomId, userId: 'u2');

        expect(await repository.unreadTotal('u2'), 0);
        expect((await repository.rooms('u2')).single.unreadCount, 0);

        // 既読にしたあとの新着だけが未読になる
        await repository.send(roomId: roomId, senderId: 'u1', body: 'c');
        expect(await repository.unreadTotal('u2'), 1);
      });

      test('自分が返信すると、相手のメッセージも読んだ扱いになる', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'a');
        expect(await repository.unreadTotal('u2'), 1);

        await repository.send(roomId: roomId, senderId: 'u2', body: 'b');

        expect(await repository.unreadTotal('u2'), 0);
        expect(await repository.unreadTotal('u1'), 1);
      });

      test('会話一覧は、メッセージのある会話だけを新しい順に返す', () async {
        final other = await repository.openDirectRoom(
          userId: 'u1',
          partnerId: 'u3',
        );
        // まだメッセージがないので一覧に出ない
        expect(await repository.rooms('u1'), isEmpty);

        await repository.send(roomId: roomId, senderId: 'u1', body: '古い');
        await repository.send(roomId: other, senderId: 'u3', body: '新しい');

        final rooms = await repository.rooms('u1');
        expect(rooms.map((r) => r.roomId), [other, roomId]);
        expect(rooms.first.partnerId, 'u3');
        expect(rooms.first.lastMessage.body, '新しい');
        expect(rooms.first.unreadCount, 1);
        expect(rooms.last.unreadCount, 0);
        // 関係のない人には見えない
        expect(await repository.rooms('u2'), hasLength(1));
      });

      test('送信と既読で changes が通知される（変化がないときは通知しない）', () async {
        var count = 0;
        repository.changes.addListener(() => count++);

        await repository.send(roomId: roomId, senderId: 'u1', body: 'a');
        expect(count, 1);

        await repository.markRead(roomId: roomId, userId: 'u2');
        expect(count, 2);

        await repository.markRead(roomId: roomId, userId: 'u2');
        expect(count, 2);
      });
    });
  }

  group('ChatCenter', () {
    late AuthSession session;
    late InMemoryChatRepository repository;
    late InMemoryNotificationRepository notifications;
    late ChatCenter center;
    late AppUser admin;

    setUp(() async {
      session = AuthSession(InMemoryAuthRepository());
      await session.initialize();
      await session.setUpAdmin('admin@example.com', 'password123');
      admin = session.currentUser!;
      repository = InMemoryChatRepository();
      notifications = InMemoryNotificationRepository();
      center = ChatCenter(
        repository: repository,
        notifications: notifications,
        session: session,
      );
    });

    tearDown(() => center.dispose());

    test('送信すると、相手にだけチャットの通知が作られる', () async {
      final roomId = await repository.openDirectRoom(
        userId: admin.id,
        partnerId: 'u2',
      );

      await center.send(sender: admin, roomId: roomId, body: ' こんにちは ');

      final mine = await notifications.forUser(admin.id);
      expect(mine, isEmpty);
      final theirs = (await notifications.forUser('u2')).single;
      expect(theirs.kind, NotificationKind.chatMessage);
      expect(theirs.refId, roomId);
      expect(theirs.title, admin.displayName);
      expect(theirs.body, 'こんにちは');
    });

    test('空のメッセージは送れず、通知も作られない', () async {
      final roomId = await repository.openDirectRoom(
        userId: admin.id,
        partnerId: 'u2',
      );

      await expectLater(
        center.send(sender: admin, roomId: roomId, body: '  '),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(await notifications.forUser('u2'), isEmpty);
    });

    test('未読数は新着で増え、会話を既読にすると減る', () async {
      final roomId = await repository.openDirectRoom(
        userId: admin.id,
        partnerId: 'u2',
      );
      expect(center.unreadCount, 0);

      await repository.send(roomId: roomId, senderId: 'u2', body: '届いた');
      await center.refresh();
      expect(center.unreadCount, 1);

      await center.markRoomRead(roomId);
      expect(center.unreadCount, 0);
    });

    test('ログアウトすると未読数が空になる', () async {
      final roomId = await repository.openDirectRoom(
        userId: admin.id,
        partnerId: 'u2',
      );
      await repository.send(roomId: roomId, senderId: 'u2', body: '届いた');
      await center.refresh();
      expect(center.unreadCount, 1);

      session.logout();

      expect(center.userId, isNull);
      expect(center.unreadCount, 0);
    });
  });

  group('チャットの通知とOSの通知', () {
    late AuthSession session;
    late InMemoryNotificationRepository notifications;
    late RecordingSystemNotifier system;
    late NotificationCenter center;
    late String userId;

    NewNotification chatFor(String room, String title) => NewNotification(
      userId: userId,
      kind: NotificationKind.chatMessage,
      refId: room,
      title: title,
      body: '本文',
    );

    setUp(() async {
      session = AuthSession(InMemoryAuthRepository());
      await session.initialize();
      await session.setUpAdmin('admin@example.com', 'password123');
      userId = session.currentUser!.id;
      notifications = InMemoryNotificationRepository();
      system = RecordingSystemNotifier();
      center = NotificationCenter(
        repository: notifications,
        systemNotifier: system,
        session: session,
      );
    });

    tearDown(() => center.dispose());

    test('チャットの通知もOSの通知として出る', () async {
      await notifications.addAll([chatFor('R1', '相手')]);

      await center.refresh();

      expect(system.shown.map((n) => n.title), ['相手']);
      expect(center.unreadCount, 1);
    });

    test('いま開いている会話の通知は、OSの通知を出さずに既読にする', () async {
      center.setActiveChatRoom('R1');
      await notifications.addAll([
        chatFor('R1', '開いている会話'),
        chatFor('R2', '別の会話'),
      ]);

      await center.refresh();

      expect(system.shown.map((n) => n.title), ['別の会話']);
      expect(center.unreadCount, 1);
    });

    test('会話を閉じたあとの通知は、OSの通知として出る', () async {
      center.setActiveChatRoom('R1');
      center.clearActiveChatRoom('R1');
      await notifications.addAll([chatFor('R1', '閉じたあと')]);

      await center.refresh();

      expect(system.shown.map((n) => n.title), ['閉じたあと']);
    });

    test('別の会話に切り替えたとき、古い画面の後始末で新しい設定を消さない', () async {
      center.setActiveChatRoom('R1');
      // 新しい画面が先に始まり、古い画面があとで終わる順序
      center.setActiveChatRoom('R2');
      center.clearActiveChatRoom('R1');
      await notifications.addAll([chatFor('R2', '新しく開いた会話')]);

      await center.refresh();

      expect(system.shown, isEmpty);
    });

    test('会話の通知をまとめて既読にできる', () async {
      await notifications.addAll([
        chatFor('R1', 'a'),
        chatFor('R1', 'b'),
        chatFor('R2', 'c'),
      ]);
      await center.refresh();
      expect(center.unreadCount, 3);

      await center.markChatRoomRead('R1');

      expect(center.unreadCount, 1);
    });
  });

  group('ChatScreen', () {
    late InMemoryChatRepository repository;
    late ChatCenter chat;

    Future<void> open(WidgetTester tester, {String? initialRoomId}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            chat: chat,
            user: _me,
            loadUsers: () async => [_me, _partner],
            initialRoomId: initialRoomId,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      repository = InMemoryChatRepository();
      chat = ChatCenter(
        repository: repository,
        notifications: InMemoryNotificationRepository(),
      );
    });

    tearDown(() => chat.dispose());

    testWidgets('チャット一覧はアイコン付き見出しで表示し、戻るボタンを出さない', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ChatScreen(
                      chat: chat,
                      user: _me,
                      loadUsers: () async => [_me, _partner],
                    ),
                  ),
                ),
                child: const Text('チャットを開く'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('チャットを開く'));
      await tester.pumpAndSettle();

      expect(find.text('チャット'), findsOneWidget);
      expect(find.byIcon(Icons.chat_bubble_outline), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
    });

    testWidgets('会話がなければ、その旨を表示する', (tester) async {
      await open(tester);

      expect(find.textContaining('まだ会話がありません'), findsOneWidget);
    });

    testWidgets('会話一覧に相手の名前・最後のメッセージ・未読数が出る', (tester) async {
      final roomId = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );
      await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: '明日の授業について',
      );

      await open(tester);

      expect(find.byKey(chatRoomTileKey(roomId)), findsOneWidget);
      expect(find.text('相手 花子'), findsOneWidget);
      expect(find.text('明日の授業について'), findsOneWidget);
      expect(find.byKey(ValueKey('chat_unread_$roomId')), findsOneWidget);
    });

    testWidgets('会話を選ぶとメッセージが表示される', (tester) async {
      final roomId = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );
      await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: '資料を送りました',
      );
      await repository.send(roomId: roomId, senderId: _me.id, body: '確認します');

      await open(tester);
      await tester.tap(find.byKey(chatRoomTileKey(roomId)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chat_message_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat_message_2')), findsOneWidget);
      expect(find.byKey(kChatInputKey), findsOneWidget);
    });

    testWidgets('メッセージを入力して送信すると、会話に表示される', (tester) async {
      final roomId = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );

      await open(tester, initialRoomId: roomId);
      expect(find.text('メッセージを送って会話を始めましょう'), findsOneWidget);

      await tester.enterText(find.byKey(kChatInputKey), 'こんにちは');
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      expect(find.text('こんにちは'), findsOneWidget);
      final saved = await repository.messages(roomId, userId: _me.id);
      expect(saved.single.body, 'こんにちは');
      // 送信後は入力欄が空になる
      expect(
        tester.widget<TextField>(find.byKey(kChatInputKey)).controller!.text,
        isEmpty,
      );
    });

    testWidgets('Shift+Enter で送信でき、Enter だけでは送信されない', (tester) async {
      final roomId = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );

      await open(tester, initialRoomId: roomId);
      await tester.enterText(find.byKey(kChatInputKey), 'こんにちは');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await repository.messages(roomId, userId: _me.id), isEmpty);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      final saved = await repository.messages(roomId, userId: _me.id);
      expect(saved.single.body, 'こんにちは');
    });

    testWidgets('空のまま送信しても、何も送られない', (tester) async {
      final roomId = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );

      await open(tester, initialRoomId: roomId);
      await tester.enterText(find.byKey(kChatInputKey), '   ');
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      expect(await repository.messages(roomId, userId: _me.id), isEmpty);
    });

    testWidgets('「新しい会話」から相手を選ぶと、その会話が開く', (tester) async {
      await open(tester);

      await tester.tap(find.byKey(kChatNewButtonKey));
      await tester.pumpAndSettle();
      // 自分は候補に出ない
      expect(find.byKey(chatUserTileKey(_me.id)), findsNothing);
      expect(find.byKey(chatUserTileKey(_partner.id)), findsOneWidget);

      await tester.tap(find.byKey(chatUserTileKey(_partner.id)));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatInputKey), findsOneWidget);
      expect(find.text('メッセージを送って会話を始めましょう'), findsOneWidget);
    });

    testWidgets('新しい会話の相手は、名前で絞り込める', (tester) async {
      await open(tester);

      await tester.tap(find.byKey(kChatNewButtonKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kChatSearchKey), '存在しない名前');
      await tester.pumpAndSettle();

      expect(find.text('該当するユーザーがいません'), findsOneWidget);
    });
  });
}
