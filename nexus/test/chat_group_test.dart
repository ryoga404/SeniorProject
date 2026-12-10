import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_avatar.dart';
import 'package:nexus/features/auth/user_profile_dialog.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_group_avatar.dart';
import 'package:nexus/features/chat/chat_group_dialog.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/notification/notification_repository.dart';

/// 1×1 ピクセルの PNG
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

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

const _third = AppUser(
  id: 'third',
  email: 'third@example.com',
  role: UserRole.student,
  displayName: '第三 次郎',
  number: 'S003',
);

const _fourth = AppUser(
  id: 'fourth',
  email: 'fourth@example.com',
  role: UserRole.student,
  displayName: '第四 四郎',
  number: 'S004',
);

NewUser _studentInput(String email, String number) => NewUser(
  role: UserRole.student,
  email: email,
  lastName: '山田',
  firstName: '太郎',
  lastNameKana: 'やまだ',
  firstNameKana: 'たろう',
  number: number,
  gender: '男性',
  address: '群馬県太田市あいう町1-2-3',
  birthDate: '20050401',
  phone2: '09012345678',
);

NewUser _teacherInput(String email, String number) => NewUser(
  role: UserRole.teacher,
  email: email,
  password: 'password1',
  lastName: '佐藤',
  firstName: '先生',
  lastNameKana: 'さとう',
  firstNameKana: 'せんせい',
  number: number,
  gender: '女性',
  address: '群馬県太田市あいう町4-5-6',
  birthDate: '19800315',
  phone2: '08011112222',
);

void main() {
  final factories = <String, Future<ChatRepository> Function()>{
    'InMemoryChatRepository': () async => InMemoryChatRepository(),
  };

  for (final entry in factories.entries) {
    group('${entry.key}（グループ）', () {
      late ChatRepository repository;
      late String roomId;

      setUp(() async {
        repository = await entry.value();
        roomId = await repository.createGroupRoom(
          creatorId: 'u1',
          name: '  班  ',
          memberIds: ['u2', 'u3'],
        );
      });

      test('作った人を先頭に、グループ名・作成者・参加者が読める', () async {
        final info = await repository.roomInfo(roomId, userId: 'u2');

        expect(info.isGroup, isTrue);
        expect(info.name, '班');
        expect(info.createdBy, 'u1');
        expect(info.memberIds, ['u1', 'u2', 'u3']);
        expect(info.iconUpdatedAt, isNull);
      });

      test('一覧から消した会話は自分にだけ出なくなり、新着で再び出る', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: '1件目');

        await repository.hideRoom(roomId: roomId, userId: 'u2');

        expect(await repository.rooms('u2'), isEmpty);
        expect(await repository.unreadTotal('u2'), 0);
        expect(await repository.rooms('u1'), hasLength(1));

        await repository.send(roomId: roomId, senderId: 'u1', body: '2件目');

        expect((await repository.rooms('u2')).single.unreadCount, 1);
        // 履歴は残る
        expect(await repository.messages(roomId, userId: 'u2'), hasLength(2));
      });

      test('参加者はグループから退出でき、会話一覧・メッセージに出なくなる', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'こんにちは');

        await repository.leaveGroup(roomId: roomId, userId: 'u2');

        final info = await repository.roomInfo(roomId, userId: 'u1');
        expect(info.memberIds, ['u1', 'u3']);
        // 作成者でない人が抜けても、作成者はそのまま
        expect(info.createdBy, 'u1');
        expect(await repository.rooms('u2'), isEmpty);
        expect(await repository.unreadTotal('u2'), 0);
        expect(
          () => repository.roomInfo(roomId, userId: 'u2'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.messages(roomId, userId: 'u2'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.send(roomId: roomId, senderId: 'u2', body: 'x'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('作成者が退出すると、残った先頭の人が作成者になる', () async {
        await repository.leaveGroup(roomId: roomId, userId: 'u1');

        final info = await repository.roomInfo(roomId, userId: 'u2');
        expect(info.memberIds, ['u2', 'u3']);
        expect(info.createdBy, 'u2');
        // 引き継いだ人は、メンバーを外せる（外したあとも 2 人以上残るように、先に 1 人招待する）
        await repository.addGroupMembers(
          roomId: roomId,
          userId: 'u2',
          memberIds: ['u4'],
        );
        await repository.removeGroupMember(
          roomId: roomId,
          userId: 'u2',
          memberId: 'u3',
        );
        expect(
          (await repository.roomInfo(roomId, userId: 'u2')).memberIds,
          ['u2', 'u4'],
        );
      });

      test('参加者でない人・1対1の会話では退出できない', () async {
        expect(
          () => repository.leaveGroup(roomId: roomId, userId: 'stranger'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        final direct = await repository.openDirectRoom(
          userId: 'u1',
          partnerId: 'u2',
        );
        expect(
          () => repository.leaveGroup(roomId: direct, userId: 'u1'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('退出したあと、招待されると再び参加できる', () async {
        await repository.leaveGroup(roomId: roomId, userId: 'u3');
        await repository.addGroupMembers(
          roomId: roomId,
          userId: 'u1',
          memberIds: ['u3'],
        );

        final info = await repository.roomInfo(roomId, userId: 'u3');
        expect(info.memberIds, containsAll(['u1', 'u2', 'u3']));
      });

      test('名前が空・人数が足りないグループは作れない', () async {
        expect(
          () => repository.createGroupRoom(
            creatorId: 'u1',
            name: '  ',
            memberIds: ['u2', 'u3'],
          ),
          throwsA(isA<InvalidChatInputException>()),
        );
        expect(
          () => repository.createGroupRoom(
            creatorId: 'u1',
            name: '少ない',
            memberIds: ['u2'],
          ),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('グループ名は参加者なら誰でも変えられ、参加者以外・空の名前はエラー', () async {
        await repository.renameGroup(
          roomId: roomId,
          userId: 'u2',
          name: ' 新しい班 ',
        );
        expect((await repository.roomInfo(roomId, userId: 'u1')).name, '新しい班');

        expect(
          () => repository.renameGroup(roomId: roomId, userId: 'u4', name: 'x'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.renameGroup(roomId: roomId, userId: 'u1', name: ' '),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('招待した人はグループに入り、それ以前のメッセージは未読にならない', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'はじめまして');

        // 重複・すでにいる人は無視される
        await repository.addGroupMembers(
          roomId: roomId,
          userId: 'u2',
          memberIds: ['u4', 'u4', 'u2'],
        );

        final info = await repository.roomInfo(roomId, userId: 'u1');
        expect(info.memberIds, ['u1', 'u2', 'u3', 'u4']);
        expect(await repository.unreadTotal('u4'), 0);
        expect(await repository.unreadTotal('u3'), 1);

        await repository.send(roomId: roomId, senderId: 'u1', body: 'ようこそ');
        expect(await repository.unreadTotal('u4'), 1);
      });

      test('参加者ではない人は、招待などのグループの操作ができない', () async {
        expect(
          () => repository.addGroupMembers(
            roomId: roomId,
            userId: 'u4',
            memberIds: ['u3'],
          ),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.groupIcon(roomId, userId: 'u4'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('メンバーを外せるのは作った人だけで、作った人自身と2人未満になる削除はできない', () async {
        expect(
          () => repository.removeGroupMember(
            roomId: roomId,
            userId: 'u2',
            memberId: 'u3',
          ),
          throwsA(isA<ChatGroupPermissionException>()),
        );
        expect(
          () => repository.removeGroupMember(
            roomId: roomId,
            userId: 'u1',
            memberId: 'u1',
          ),
          throwsA(isA<InvalidChatInputException>()),
        );

        await repository.removeGroupMember(
          roomId: roomId,
          userId: 'u1',
          memberId: 'u3',
        );
        expect((await repository.roomInfo(roomId, userId: 'u1')).memberIds, [
          'u1',
          'u2',
        ]);
        // 外された人は、もう会話を開けない
        expect(
          () => repository.roomInfo(roomId, userId: 'u3'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        // 外すと2人未満になるので、これ以上は外せない
        expect(
          () => repository.removeGroupMember(
            roomId: roomId,
            userId: 'u1',
            memberId: 'u2',
          ),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('グループのアイコンを設定・差し替え・削除できる', () async {
        final first = Uint8List.fromList([1, 2, 3]);
        final second = Uint8List.fromList([4, 5, 6, 7]);
        expect(await repository.groupIcon(roomId, userId: 'u2'), isNull);

        await repository.setGroupIcon(roomId: roomId, userId: 'u2', image: first);
        expect(await repository.groupIcon(roomId, userId: 'u3'), first);
        expect(
          (await repository.roomInfo(roomId, userId: 'u1')).iconUpdatedAt,
          isNotNull,
        );

        await repository.setGroupIcon(
          roomId: roomId,
          userId: 'u3',
          image: second,
        );
        expect(await repository.groupIcon(roomId, userId: 'u1'), second);

        await repository.removeGroupIcon(roomId: roomId, userId: 'u2');
        expect(await repository.groupIcon(roomId, userId: 'u1'), isNull);
        expect(
          (await repository.roomInfo(roomId, userId: 'u1')).iconUpdatedAt,
          isNull,
        );
      });

      test('空のアイコン画像は設定できない', () async {
        expect(
          () => repository.setGroupIcon(
            roomId: roomId,
            userId: 'u1',
            image: Uint8List(0),
          ),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('アイコンの設定・名前の変更は、会話一覧にも反映される', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: 'hi');
        expect((await repository.rooms('u2')).single.iconUpdatedAt, isNull);

        await repository.setGroupIcon(
          roomId: roomId,
          userId: 'u1',
          image: Uint8List.fromList([1, 2, 3]),
        );
        await repository.renameGroup(roomId: roomId, userId: 'u1', name: '改名');

        final summary = (await repository.rooms('u2')).single;
        expect(summary.isGroup, isTrue);
        expect(summary.name, '改名');
        // グループには「相手」がいない
        expect(summary.partnerId, '');
        expect(summary.memberIds, ['u1', 'u2', 'u3']);
        expect(summary.iconUpdatedAt, isNotNull);
      });

      test('グループの変更で changes が通知される（変化がないときは通知しない）', () async {
        var count = 0;
        repository.changes.addListener(() => count++);

        await repository.setGroupIcon(
          roomId: roomId,
          userId: 'u1',
          image: Uint8List.fromList([1]),
        );
        expect(count, 1);
        await repository.renameGroup(roomId: roomId, userId: 'u1', name: '改名');
        expect(count, 2);
        await repository.addGroupMembers(
          roomId: roomId,
          userId: 'u1',
          memberIds: ['u4'],
        );
        expect(count, 3);
        await repository.removeGroupIcon(roomId: roomId, userId: 'u1');
        expect(count, 4);
        // すでに無いアイコンを消しても、通知しない
        await repository.removeGroupIcon(roomId: roomId, userId: 'u1');
        expect(count, 4);
      });

      test('1対1の会話には、グループの操作ができない', () async {
        final direct = await repository.openDirectRoom(
          userId: 'u1',
          partnerId: 'u2',
        );

        expect(
          () => repository.renameGroup(roomId: direct, userId: 'u1', name: 'x'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.groupIcon(direct, userId: 'u1'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.addGroupMembers(
            roomId: direct,
            userId: 'u1',
            memberIds: ['u3'],
          ),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });
    });
  }

  group('グループチャットの画面', () {
    late InMemoryChatRepository repository;
    late ChatCenter chat;
    late String roomId;

    /// 画面を開く。ダイアログが画面に収まるよう、大きめの画面にする
    Future<void> open(
      WidgetTester tester, {
      AppUser user = _me,
      String? room,
    }) async {
      tester.view.physicalSize = const Size(1000, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            chat: chat,
            user: user,
            loadUsers: () async => [_me, _partner, _third, _fourth],
            initialRoomId: room ?? roomId,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openGroupInfo(WidgetTester tester) async {
      await tester.tap(find.byKey(kChatGroupInfoOpenKey));
      await tester.pumpAndSettle();
    }

    setUp(() async {
      repository = InMemoryChatRepository();
      chat = ChatCenter(
        repository: repository,
        notifications: InMemoryNotificationRepository(),
      );
      roomId = await repository.createGroupRoom(
        creatorId: _me.id,
        name: 'テスト班',
        memberIds: [_partner.id, _third.id],
      );
      await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: 'こんにちは',
      );
    });

    tearDown(() => chat.dispose());

    testWidgets('会話一覧には、グループ名・最後の発言者・グループのアイコンが出る', (tester) async {
      await open(tester);

      expect(find.byKey(chatRoomTileKey(roomId)), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(chatRoomTileKey(roomId)),
          matching: find.byType(ChatGroupAvatar),
        ),
        findsOneWidget,
      );
      expect(find.text('相手 花子: こんにちは'), findsOneWidget);
    });

    testWidgets('会話の上部には、グループ名と人数・参加者の名前が出る', (tester) async {
      await open(tester);

      expect(find.byKey(kChatGroupHeaderKey), findsOneWidget);
      expect(find.textContaining('3人'), findsOneWidget);
      expect(find.textContaining('第三 次郎'), findsOneWidget);
    });

    testWidgets('上部（名前の部分）をタップすると、グループ情報のポップアップが開く', (tester) async {
      await open(tester);
      expect(find.byKey(kChatGroupDialogKey), findsNothing);

      await openGroupInfo(tester);

      expect(find.byKey(kChatGroupDialogKey), findsOneWidget);
      for (final user in [_me, _partner, _third]) {
        expect(find.byKey(chatGroupMemberKey(user.id)), findsOneWidget);
      }
      expect(find.text('自分 太郎（あなた）'), findsOneWidget);
    });

    testWidgets('上部のアイコンをタップしても、グループ情報が開く', (tester) async {
      await open(tester);

      await tester.tap(
        find.descendant(
          of: find.byKey(kChatGroupInfoOpenKey),
          matching: find.byType(ChatGroupAvatar),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(kChatGroupDialogKey), findsOneWidget);
    });

    testWidgets('1対1の会話では、上部をタップしてもグループ情報は開かない', (tester) async {
      final direct = await repository.openDirectRoom(
        userId: _me.id,
        partnerId: _partner.id,
      );
      await open(tester, room: direct);

      expect(find.byKey(kChatGroupInfoOpenKey), findsNothing);
    });

    testWidgets('グループ名を変更できる', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      await tester.tap(find.byKey(kChatGroupNameEditKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kChatGroupNameFieldKey), '新しい班');
      await tester.tap(find.byKey(kChatGroupNameSaveKey));
      await tester.pumpAndSettle();

      expect((await repository.roomInfo(roomId, userId: _me.id)).name, '新しい班');
      expect(find.byKey(kChatGroupNameFieldKey), findsNothing);
      // 会話の上部・一覧にも反映される
      expect(find.text('新しい班'), findsWidgets);
      expect(find.text('テスト班'), findsNothing);
    });

    testWidgets('空のグループ名は保存できず、理由が出る', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      await tester.tap(find.byKey(kChatGroupNameEditKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kChatGroupNameFieldKey), '  ');
      await tester.tap(find.byKey(kChatGroupNameSaveKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatGroupErrorKey), findsOneWidget);
      expect(find.text('グループ名を入力してください'), findsOneWidget);
      expect((await repository.roomInfo(roomId, userId: _me.id)).name, 'テスト班');
    });

    testWidgets('アイコン未設定ならグループのマークが出て、「アイコンを削除」は出ない', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      expect(find.byIcon(Icons.groups), findsWidgets);
      expect(find.byKey(kChatGroupIconChangeKey), findsOneWidget);
      expect(find.byKey(kChatGroupIconRemoveKey), findsNothing);
    });

    testWidgets('設定したグループのアイコンが上部に出て、ポップアップから削除できる', (tester) async {
      await repository.setGroupIcon(
        roomId: roomId,
        userId: _me.id,
        image: _png,
      );
      await open(tester);

      final avatar = tester.widget<CircleAvatar>(
        find.descendant(
          of: find.byKey(kChatGroupInfoOpenKey),
          matching: find.byType(CircleAvatar),
        ),
      );
      expect(avatar.backgroundImage, isA<MemoryImage>());

      await openGroupInfo(tester);
      expect(find.byKey(kChatGroupIconRemoveKey), findsOneWidget);
      await tester.tap(find.byKey(kChatGroupIconRemoveKey));
      await tester.pumpAndSettle();

      expect(await repository.groupIcon(roomId, userId: _me.id), isNull);
      expect(find.byKey(kChatGroupIconRemoveKey), findsNothing);
      expect(find.byIcon(Icons.groups), findsWidgets);
    });

    testWidgets('メンバーを招待できる（すでにいる人は候補に出ない）', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      await tester.tap(find.byKey(kChatGroupInviteKey));
      await tester.pumpAndSettle();
      expect(find.byKey(chatGroupInviteCandidateKey(_fourth.id)), findsOneWidget);
      expect(find.byKey(chatGroupInviteCandidateKey(_third.id)), findsNothing);

      await tester.tap(find.byKey(chatGroupInviteCandidateKey(_fourth.id)));
      await tester.pump();
      await tester.tap(find.byKey(kChatGroupInviteSubmitKey));
      await tester.pumpAndSettle();

      final info = await repository.roomInfo(roomId, userId: _me.id);
      expect(info.memberIds, contains(_fourth.id));
      expect(find.byKey(chatGroupMemberKey(_fourth.id)), findsOneWidget);
    });

    testWidgets('作った人は、自分以外のメンバーを確認のうえ外せる', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      // 自分には「外す」ボタンが無い
      expect(find.byKey(chatGroupMemberRemoveKey(_me.id)), findsNothing);
      expect(find.byKey(chatGroupMemberRemoveKey(_partner.id)), findsOneWidget);

      await tester.tap(find.byKey(chatGroupMemberRemoveKey(_partner.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatGroupRemoveConfirmKey));
      await tester.pumpAndSettle();

      final info = await repository.roomInfo(roomId, userId: _me.id);
      expect(info.memberIds, [_me.id, _third.id]);
      expect(find.byKey(chatGroupMemberKey(_partner.id)), findsNothing);
    });

    testWidgets('作った人以外には「外す」ボタンが出ないが、招待はできる', (tester) async {
      await open(tester, user: _partner);
      await openGroupInfo(tester);

      expect(find.byIcon(Icons.person_remove_outlined), findsNothing);
      expect(find.byKey(kChatGroupInviteKey), findsOneWidget);
      expect(find.byKey(kChatGroupNameEditKey), findsOneWidget);
      expect(find.byKey(kChatGroupIconChangeKey), findsOneWidget);
    });

    testWidgets('メンバーをタップすると、名前とロールのプロフィールが出る', (tester) async {
      await open(tester);
      await openGroupInfo(tester);

      await tester.tap(find.byKey(chatGroupMemberKey(_third.id)));
      await tester.pumpAndSettle();

      expect(find.byKey(kUserProfileDialogKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(kUserProfileNameKey)).data,
        '第三 次郎',
      );
      expect(find.byKey(kUserProfileRoleKey), findsOneWidget);
    });

    testWidgets('グループから外されると、会話は「外されました」の表示になる', (tester) async {
      await open(tester, user: _partner);

      await repository.removeGroupMember(
        roomId: roomId,
        userId: _me.id,
        memberId: _partner.id,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chat_removed')), findsOneWidget);
      expect(find.byKey(kChatInputKey), findsNothing);
    });
  });

  group('1対1のチャットのアイコン', () {
    late InMemoryChatRepository repository;
    late ChatCenter chat;
    late InMemoryAuthRepository auth;
    late AppUser me;
    late AppUser partner;
    late AppUser other;
    late UserIconCache icons;

    Future<String> startDirect(AppUser with_) async {
      final room = await repository.openDirectRoom(
        userId: me.id,
        partnerId: with_.id,
      );
      await repository.send(roomId: room, senderId: with_.id, body: 'やあ');
      return room;
    }

    Future<void> open(WidgetTester tester, {String? room}) async {
      tester.view.physicalSize = const Size(1000, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            chat: chat,
            user: me,
            loadUsers: auth.allUsers,
            icons: icons,
            initialRoomId: room,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() async {
      repository = InMemoryChatRepository();
      chat = ChatCenter(
        repository: repository,
        notifications: InMemoryNotificationRepository(),
      );
      auth = InMemoryAuthRepository();
      await auth.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      me = await auth.createUser(
        creatorRole: UserRole.admin,
        user: _studentInput('me@example.com', 'S001'),
      );
      partner = await auth.createUser(
        creatorRole: UserRole.admin,
        user: _teacherInput('partner@example.com', 'T001'),
      );
      other = await auth.createUser(
        creatorRole: UserRole.admin,
        user: _studentInput('other@example.com', 'S002'),
      );
      icons = UserIconCache(auth);
    });

    tearDown(() {
      chat.dispose();
      icons.dispose();
    });

    testWidgets('相手がアイコンを設定していれば、会話一覧と上部に相手のアイコンが出る', (tester) async {
      await icons.set(partner.id, _png);
      final room = await startDirect(partner);

      await open(tester, room: room);

      // 一覧と上部の2か所
      final avatars = find.descendant(
        of: find.byType(UserAvatarButton),
        matching: find.byType(CircleAvatar),
      );
      expect(avatars, findsNWidgets(2));
      for (final avatar in tester.widgetList<CircleAvatar>(avatars)) {
        expect(avatar.backgroundImage, isA<MemoryImage>());
      }
      // グループ用のアイコンは出ない
      expect(find.byType(ChatGroupAvatar), findsNothing);
    });

    testWidgets('相手がアイコンを設定していなければ、人型のマークが出る', (tester) async {
      // 自分だけがアイコンを設定していても、相手のアイコンには使われない
      await icons.set(me.id, _png);
      final room = await startDirect(other);

      await open(tester, room: room);

      expect(find.byIcon(Icons.person_outline), findsWidgets);
      final avatars = find.descendant(
        of: find.byType(UserAvatarButton),
        matching: find.byType(CircleAvatar),
      );
      for (final avatar in tester.widgetList<CircleAvatar>(avatars)) {
        expect(avatar.backgroundImage, isNull);
      }
    });

    testWidgets('会話ごとに、その相手のアイコンが出る', (tester) async {
      await icons.set(partner.id, _png);
      final withPartner = await startDirect(partner);
      final withOther = await startDirect(other);

      await open(tester);

      Finder avatarIn(String room) => find.descendant(
        of: find.byKey(chatRoomTileKey(room)),
        matching: find.byType(CircleAvatar),
      );
      expect(
        tester.widget<CircleAvatar>(avatarIn(withPartner)).backgroundImage,
        isA<MemoryImage>(),
      );
      expect(
        tester.widget<CircleAvatar>(avatarIn(withOther)).backgroundImage,
        isNull,
      );
    });
  });
}
