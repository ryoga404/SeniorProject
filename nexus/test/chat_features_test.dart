import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/image_picker_service.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_markup.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/class_room/local_file_service.dart';
import 'package:nexus/features/notification/app_notification.dart';
import 'package:nexus/features/notification/notification_repository.dart';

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

/// 1×1 ピクセルの PNG
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

ChatImage get _pngImage => ChatImage(bytes: _png, mime: 'image/png');

/// 本文の装飾の記号を除いた部分だけ
List<ChatSegment> _text(String source) =>
    parseChatMarkup(source).where((s) => !s.isTag).toList();

class _FakeImagePicker implements ImagePickerService {
  _FakeImagePicker(this.file);

  final PickedLocalFile? file;

  @override
  Future<PickedLocalFile?> pickImage() async => file;
}

PickedLocalFile _picked(Uint8List bytes, {String name = 'photo.png'}) =>
    PickedLocalFile(
      name: name,
      size: bytes.length,
      readBytes: () async => bytes,
    );

void main() {
  group('文字の装飾の解釈', () {
    test('太字・斜体・下線を解釈する', () {
      expect(_text('a[b]b[/b]c'), const [
        ChatSegment('a'),
        ChatSegment('b', bold: true),
        ChatSegment('c'),
      ]);
      expect(_text('[i]x[/i]'), const [ChatSegment('x', italic: true)]);
      expect(_text('[u]x[/u]'), const [ChatSegment('x', underline: true)]);
    });

    test('重ねられる。入れ子の順序がずれても、それぞれの範囲で効く', () {
      expect(_text('[b][i]x[/i][/b]'), const [
        ChatSegment('x', bold: true, italic: true),
      ]);
      expect(_text('[b]a[i]b[/b]c[/i]'), const [
        ChatSegment('a', bold: true),
        ChatSegment('b', bold: true, italic: true),
        ChatSegment('c', italic: true),
      ]);
    });

    test('対になっていない記号は、普通の文字として残る', () {
      expect(stripChatMarkup('[b]だけ'), '[b]だけ');
      expect(stripChatMarkup('[/b]だけ'), '[/b]だけ');
      expect(stripChatMarkup('[x]a[/x]'), '[x]a[/x]');
      // 2つ目の [b] は、すでに開いているので文字として残る
      expect(stripChatMarkup('[b][b]x[/b]'), '[b]x');
    });

    test('記号を取り除いた文字と、つなげると元に戻ること', () {
      expect(stripChatMarkup('[b]太[/b][i]斜[/i][u]下[/u]です'), '太斜下です');
      for (final source in ['', 'a', '😀[b]😀[/b]😀', '[b][/b]', '[b]a[i]b[/b]c[/i]']) {
        expect(parseChatMarkup(source).map((s) => s.text).join(), source);
      }
    });

    test('装飾の記号だけの本文は、空として扱う', () {
      expect(
        () => validateChatBody('[b][/b]'),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(validateChatBody('[b][/b]', allowEmpty: true), '');
      expect(validateChatBody(' [b]太字[/b] '), '[b]太字[/b]');
    });

    test('要約からは記号が取り除かれ、画像つきは「[画像]」が付く', () {
      expect(chatPreview('[b]太字[/b]です'), '太字です');
      ChatMessage message(String body, {bool image = false}) => ChatMessage(
        id: 1,
        roomId: 'r',
        senderId: 's',
        body: body,
        sentAt: DateTime(2026),
        hasImage: image,
      );
      expect(chatMessagePreview(message('こんにちは')), 'こんにちは');
      expect(chatMessagePreview(message('', image: true)), '[画像]');
      expect(chatMessagePreview(message('[b]資料[/b]', image: true)), '[画像] 資料');
    });
  });

  group('装飾の切り替え', () {
    TextEditingValue value(String text, int base, [int? extent]) =>
        TextEditingValue(
          text: text,
          selection: TextSelection(
            baseOffset: base,
            extentOffset: extent ?? base,
          ),
        );

    test('選んだ範囲を記号で囲み、囲んだ範囲を選んだままにする', () {
      final result = toggleChatFormat(value('こんにちは', 0, 3), ChatFormat.bold);
      expect(result.text, '[b]こんに[/b]ちは');
      expect(result.selection, const TextSelection(baseOffset: 3, extentOffset: 6));
    });

    test('何も選んでいなければ、記号を対で入れてその間にカーソルを置く', () {
      final result = toggleChatFormat(value('こんにちは', 2), ChatFormat.italic);
      expect(result.text, 'こん[i][/i]にちは');
      expect(result.selection, const TextSelection.collapsed(offset: 5));
    });

    test('もう一度押すと、記号が外れて元に戻る', () {
      final once = toggleChatFormat(value('こんにちは', 0, 3), ChatFormat.underline);
      final twice = toggleChatFormat(once, ChatFormat.underline);
      expect(twice.text, 'こんにちは');
      expect(twice.selection, const TextSelection(baseOffset: 0, extentOffset: 3));
    });

    test('別の装飾は重ねられる', () {
      final bold = toggleChatFormat(value('あ', 0, 1), ChatFormat.bold);
      final both = toggleChatFormat(bold, ChatFormat.italic);
      expect(both.text, '[b][i]あ[/i][/b]');
    });

    test('選択が無い（フォーカスが無い）ときは、末尾に入れる', () {
      final result = toggleChatFormat(const TextEditingValue(text: 'a'), ChatFormat.bold);
      expect(result.text, 'a[b][/b]');
      expect(result.selection, const TextSelection.collapsed(offset: 4));
    });
  });

  group('画像のチェック', () {
    test('中身から種類を判別する', () {
      expect(detectChatImageMime(_png), 'image/png');
      expect(
        detectChatImageMime(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
        'image/jpeg',
      );
      expect(
        detectChatImageMime(Uint8List.fromList('GIF89a'.codeUnits)),
        'image/gif',
      );
      expect(
        detectChatImageMime(
          Uint8List.fromList([
            ...'RIFF'.codeUnits,
            0, 0, 0, 0,
            ...'WEBP'.codeUnits,
          ]),
        ),
        'image/webp',
      );
      expect(
        detectChatImageMime(Uint8List.fromList('hello world'.codeUnits)),
        isNull,
      );
      expect(detectChatImageMime(Uint8List(0)), isNull);
    });

    test('空・大きすぎる・画像ではないファイルは使えない', () {
      expect(chatImageFromBytes(_png).mime, 'image/png');
      expect(
        () => chatImageFromBytes(Uint8List(0)),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(
        () => chatImageFromBytes(
          Uint8List.fromList([..._png, ...Uint8List(kMaxChatImageBytes)]),
        ),
        throwsA(isA<InvalidChatInputException>()),
      );
      expect(
        () => chatImageFromBytes(Uint8List.fromList('not an image'.codeUnits)),
        throwsA(isA<InvalidChatInputException>()),
      );
    });
  });

  final factories = <String, Future<ChatRepository> Function()>{
    'InMemoryChatRepository': () async => InMemoryChatRepository(),
  };

  for (final entry in factories.entries) {
    group('${entry.key}（画像・編集）', () {
      late ChatRepository repository;
      late String roomId;

      setUp(() async {
        repository = await entry.value();
        roomId = await repository.openDirectRoom(
          userId: 'u1',
          partnerId: 'u2',
        );
      });

      test('画像つきで送ると、相手が画像を読める（本文は空でもよい）', () async {
        final message = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '',
          image: _pngImage,
        );
        expect(message.hasImage, isTrue);
        expect(message.body, '');

        final loaded = (await repository.messages(roomId, userId: 'u2')).single;
        expect(loaded.hasImage, isTrue);
        final image = await repository.image(message.id, userId: 'u2');
        expect(image!.mime, 'image/png');
        expect(image.bytes, _png);
      });

      test('画像に本文を添えられ、画像が無いメッセージの画像は null', () async {
        final withCaption = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '[b]資料[/b]です',
          image: _pngImage,
        );
        final textOnly = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'こんにちは',
        );

        expect(withCaption.body, '[b]資料[/b]です');
        expect(textOnly.hasImage, isFalse);
        expect(await repository.image(textOnly.id, userId: 'u2'), isNull);
      });

      test('画像が使えないときは送れない', () async {
        Future<void> expectInvalid(ChatImage image) => expectLater(
          repository.send(
            roomId: roomId,
            senderId: 'u1',
            body: 'x',
            image: image,
          ),
          throwsA(isA<InvalidChatInputException>()),
        );

        await expectInvalid(ChatImage(bytes: _png, mime: 'image/svg+xml'));
        await expectInvalid(ChatImage(bytes: Uint8List(0), mime: 'image/png'));
        await expectInvalid(
          ChatImage(
            bytes: Uint8List(kMaxChatImageBytes + 1),
            mime: 'image/png',
          ),
        );
        // 失敗したメッセージは残らない
        expect(await repository.messages(roomId, userId: 'u1'), isEmpty);
      });

      test('画像も本文も無いメッセージは送れない', () async {
        expect(
          () => repository.send(roomId: roomId, senderId: 'u1', body: ' '),
          throwsA(isA<InvalidChatInputException>()),
        );
      });

      test('会話の参加者ではない人は、画像を読めない', () async {
        final message = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '',
          image: _pngImage,
        );

        expect(
          () => repository.image(message.id, userId: 'u3'),
          throwsA(isA<ChatRoomAccessException>()),
        );
        expect(
          () => repository.image(9999, userId: 'u1'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('自分のメッセージを編集でき、編集した時刻が付く', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'まちがい',
        );
        expect(sent.isEdited, isFalse);

        final updated = await repository.edit(
          messageId: sent.id,
          userId: 'u1',
          body: ' [b]正しい[/b] ',
        );

        expect(updated.id, sent.id);
        expect(updated.body, '[b]正しい[/b]');
        expect(updated.isEdited, isTrue);
        expect(updated.sentAt, sent.sentAt);
        final loaded = (await repository.messages(roomId, userId: 'u2')).single;
        expect(loaded, updated);
        // 会話一覧の最後のメッセージにも反映される
        expect((await repository.rooms('u2')).single.lastMessage, updated);
      });

      test('他人のメッセージ・存在しないメッセージは編集できない', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'こんにちは',
        );

        expect(
          () => repository.edit(messageId: sent.id, userId: 'u2', body: '書き換え'),
          throwsA(isA<ChatEditNotAllowedException>()),
        );
        expect(
          () => repository.edit(messageId: 9999, userId: 'u1', body: 'x'),
          throwsA(isA<ChatEditNotAllowedException>()),
        );
        final loaded = (await repository.messages(roomId, userId: 'u1')).single;
        expect(loaded.body, 'こんにちは');
        expect(loaded.isEdited, isFalse);
      });

      test('自分のメッセージを取り消し、添付と本文を見えなくする', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '取り消す本文',
          image: _pngImage,
        );

        final withdrawn = await repository.withdraw(
          messageId: sent.id,
          userId: 'u1',
        );

        expect(withdrawn.isDeleted, isTrue);
        expect(withdrawn.body, isEmpty);
        expect(withdrawn.hasImage, isFalse);
        expect(await repository.image(sent.id, userId: 'u2'), isNull);
        expect(
          (await repository.messages(roomId, userId: 'u2')).single.isDeleted,
          isTrue,
        );
        expect(
          () => repository.withdraw(messageId: sent.id, userId: 'u1'),
          throwsA(isA<ChatWithdrawNotAllowedException>()),
        );
        expect(
          () => repository.withdraw(messageId: sent.id, userId: 'u2'),
          throwsA(isA<ChatWithdrawNotAllowedException>()),
        );
      });

      test('編集で本文を空にはできないが、画像つきなら空にできる', () async {
        final text = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'こんにちは',
        );
        final withImage = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '説明',
          image: _pngImage,
        );

        expect(
          () => repository.edit(messageId: text.id, userId: 'u1', body: '  '),
          throwsA(isA<InvalidChatInputException>()),
        );
        expect(
          () => repository.edit(
            messageId: text.id,
            userId: 'u1',
            body: 'あ' * (kMaxChatMessageLength + 1),
          ),
          throwsA(isA<InvalidChatInputException>()),
        );
        final cleared = await repository.edit(
          messageId: withImage.id,
          userId: 'u1',
          body: '',
        );
        expect(cleared.body, '');
        expect(cleared.hasImage, isTrue);
        // 画像はそのまま残る
        expect((await repository.image(withImage.id, userId: 'u2'))!.bytes, _png);
      });

      test('本文が変わらない編集は、編集済みにならない', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'こんにちは',
        );

        final same = await repository.edit(
          messageId: sent.id,
          userId: 'u1',
          body: ' こんにちは ',
        );

        expect(same.isEdited, isFalse);
      });

      test('編集は、指定した時刻より後のものだけを取れる', () async {
        await repository.send(roomId: roomId, senderId: 'u1', body: '編集しない');
        final target = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: '編集する',
        );
        final updated = await repository.edit(
          messageId: target.id,
          userId: 'u1',
          body: '編集した',
        );

        final since = await repository.editedMessages(
          roomId,
          userId: 'u2',
          after: DateTime(2000),
        );
        expect(since.map((m) => m.id), [target.id]);
        expect(since.single.body, '編集した');

        final none = await repository.editedMessages(
          roomId,
          userId: 'u2',
          after: updated.editedAt!,
        );
        expect(none, isEmpty);

        expect(
          () => repository.editedMessages(
            roomId,
            userId: 'u3',
            after: DateTime(2000),
          ),
          throwsA(isA<ChatRoomAccessException>()),
        );
      });

      test('編集すると changes が通知される', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'before',
        );
        var count = 0;
        repository.changes.addListener(() => count++);

        await repository.edit(messageId: sent.id, userId: 'u1', body: 'after');

        expect(count, 1);
      });

      test('編集しても未読数は変わらない', () async {
        final sent = await repository.send(
          roomId: roomId,
          senderId: 'u1',
          body: 'before',
        );
        await repository.markRead(roomId: roomId, userId: 'u2');

        await repository.edit(messageId: sent.id, userId: 'u1', body: 'after');

        expect(await repository.unreadTotal('u2'), 0);
      });
    });
  }

  group('ChatCenter（画像・編集）', () {
    late AuthSession session;
    late InMemoryChatRepository repository;
    late InMemoryNotificationRepository notifications;
    late ChatCenter center;
    late AppUser admin;
    late String roomId;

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
      roomId = await repository.openDirectRoom(
        userId: admin.id,
        partnerId: 'u2',
      );
    });

    tearDown(() => center.dispose());

    test('画像だけを送ると、通知には「[画像]」と出る', () async {
      await center.send(
        sender: admin,
        roomId: roomId,
        body: '',
        image: _pngImage,
      );

      final notification = (await notifications.forUser('u2')).single;
      expect(notification.kind, NotificationKind.chatMessage);
      expect(notification.body, '[画像]');
    });

    test('画像に本文を添えると、通知には本文も出る（装飾の記号は除く）', () async {
      await center.send(
        sender: admin,
        roomId: roomId,
        body: '[b]資料[/b]です',
        image: _pngImage,
      );

      final notification = (await notifications.forUser('u2')).single;
      expect(notification.body, '[画像] 資料です');
    });

    test('装飾つきのメッセージの通知には、記号が出ない', () async {
      await center.send(
        sender: admin,
        roomId: roomId,
        body: '[u]大事[/u]な連絡',
      );

      final notification = (await notifications.forUser('u2')).single;
      expect(notification.body, '大事な連絡');
    });

    test('編集しても、相手への通知は増えない', () async {
      final sent = await center.send(
        sender: admin,
        roomId: roomId,
        body: 'まちがい',
      );
      expect(await notifications.forUser('u2'), hasLength(1));

      final updated = await center.edit(
        sender: admin,
        messageId: sent.id,
        body: '正しい',
      );

      expect(updated.body, '正しい');
      expect(await notifications.forUser('u2'), hasLength(1));
    });

    test('送信を取り消しても相手への通知数は変わらない', () async {
      final sent = await center.send(
        sender: admin,
        roomId: roomId,
        body: '取り消す',
      );

      final withdrawn = await center.withdraw(
        sender: admin,
        messageId: sent.id,
      );

      expect(withdrawn.isDeleted, isTrue);
      expect(await notifications.forUser('u2'), hasLength(1));
    });
  });

  group('ChatScreen（装飾・画像・編集）', () {
    late InMemoryChatRepository repository;
    late ChatCenter chat;

    Future<void> open(
      WidgetTester tester, {
      String? initialRoomId,
      ImagePickerService? picker,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            chat: chat,
            user: _me,
            loadUsers: () async => [_me, _partner],
            initialRoomId: initialRoomId,
            imagePicker: picker ?? const FilePickerImagePicker(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    ChatRichTextController inputController(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(kChatInputKey)).controller!
            as ChatRichTextController;

    Future<String> openRoom() => repository.openDirectRoom(
      userId: _me.id,
      partnerId: _partner.id,
    );

    setUp(() {
      repository = InMemoryChatRepository();
      chat = ChatCenter(
        repository: repository,
        notifications: InMemoryNotificationRepository(),
      );
    });

    tearDown(() => chat.dispose());

    testWidgets('会話一覧には、相手の名前だけが出て、自分の名前は出ない', (tester) async {
      final roomId = await openRoom();
      await repository.send(roomId: roomId, senderId: _me.id, body: '送った');

      await open(tester);

      expect(find.byKey(chatRoomTileKey(roomId)), findsOneWidget);
      expect(find.text(_partner.displayName), findsOneWidget);
      expect(find.text(_me.displayName), findsNothing);
      // 自分が最後に送ったので、最後のメッセージの前に「あなた:」が付く
      expect(find.text('あなた: 送った'), findsOneWidget);
    });

    testWidgets('会話を開いても、見出しに出るのは相手の名前', (tester) async {
      final roomId = await openRoom();
      await repository.send(roomId: roomId, senderId: _partner.id, body: 'やあ');

      await open(tester, initialRoomId: roomId);

      // 一覧と見出しの2か所に、相手の名前が出る
      expect(find.text(_partner.displayName), findsNWidgets(2));
      expect(find.text(_me.displayName), findsNothing);
    });

    testWidgets('選んだ範囲に太字を付けられ、送ると記号なしで太字に表示される', (tester) async {
      final roomId = await openRoom();
      await open(tester, initialRoomId: roomId);

      await tester.enterText(find.byKey(kChatInputKey), '大事です');
      inputController(tester).selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      await tester.tap(find.byKey(kChatBoldKey));
      await tester.pump();
      expect(inputController(tester).text, '[b]大事[/b]です');

      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      final saved = await repository.messages(roomId, userId: _me.id);
      expect(saved.single.body, '[b]大事[/b]です');
      // 吹き出しには記号が出ず、「大事」だけが太字になる
      expect(find.text('大事です'), findsOneWidget);
      final span = tester.widget<SelectableText>(find.byType(SelectableText)).textSpan!;
      final parts = span.children!.cast<TextSpan>();
      expect(parts.first.text, '大事');
      expect(parts.first.style?.fontWeight, FontWeight.bold);
      expect(parts.last.text, 'です');
      expect(parts.last.style?.fontWeight, isNull);
    });

    testWidgets('斜体と下線のボタンも、同じように装飾の記号を入れる', (tester) async {
      final roomId = await openRoom();
      await open(tester, initialRoomId: roomId);

      await tester.enterText(find.byKey(kChatInputKey), 'ab');
      inputController(tester).selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 1,
      );
      await tester.tap(find.byKey(kChatItalicKey));
      await tester.pump();
      expect(inputController(tester).text, '[i]a[/i]b');

      inputController(tester).selection = const TextSelection(
        baseOffset: 8,
        extentOffset: 9,
      );
      await tester.tap(find.byKey(kChatUnderlineKey));
      await tester.pump();
      expect(inputController(tester).text, '[i]a[/i][u]b[/u]');
    });

    testWidgets('画像を選ぶと添付の見本が出て、送ると吹き出しに画像が出る', (tester) async {
      final roomId = await openRoom();
      await open(
        tester,
        initialRoomId: roomId,
        picker: _FakeImagePicker(_picked(_png)),
      );

      await tester.tap(find.byKey(kChatImageButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(kChatPendingImageKey), findsOneWidget);

      // 本文が空でも、画像だけで送れる
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      final saved = (await repository.messages(roomId, userId: _me.id)).single;
      expect(saved.hasImage, isTrue);
      expect(saved.body, '');
      expect(find.byKey(chatImageKey(saved.id)), findsOneWidget);
      expect(find.byKey(kChatPendingImageKey), findsNothing);
    });

    testWidgets('選んだ画像は、送る前なら取り消せる', (tester) async {
      final roomId = await openRoom();
      await open(
        tester,
        initialRoomId: roomId,
        picker: _FakeImagePicker(_picked(_png)),
      );

      await tester.tap(find.byKey(kChatImageButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatImageRemoveKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatPendingImageKey), findsNothing);
      // 画像も本文も無いので、送信しても何も送られない
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();
      expect(await repository.messages(roomId, userId: _me.id), isEmpty);
    });

    testWidgets('画像ではないファイルを選ぶと、理由を出して添付しない', (tester) async {
      final roomId = await openRoom();
      await open(
        tester,
        initialRoomId: roomId,
        picker: _FakeImagePicker(
          _picked(Uint8List.fromList('text'.codeUnits), name: 'memo.txt'),
        ),
      );

      await tester.tap(find.byKey(kChatImageButtonKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('対応していない画像'), findsOneWidget);
      expect(find.byKey(kChatPendingImageKey), findsNothing);
    });

    testWidgets('選ぶのをやめたら、何も起きない', (tester) async {
      final roomId = await openRoom();
      await open(tester, initialRoomId: roomId, picker: _FakeImagePicker(null));

      await tester.tap(find.byKey(kChatImageButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatPendingImageKey), findsNothing);
    });

    testWidgets('自分のメッセージだけに編集のメニューが出る', (tester) async {
      final roomId = await openRoom();
      final theirs = await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: '相手から',
      );
      final mine = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: '自分から',
      );

      await open(tester, initialRoomId: roomId);

      expect(find.byKey(chatMessageMenuKey(mine.id)), findsOneWidget);
      expect(find.byKey(chatMessageMenuKey(theirs.id)), findsNothing);
    });

    testWidgets('メッセージを編集して保存すると、内容が変わり「編集済み」と出る', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: 'まちがい',
      );
      await open(tester, initialRoomId: roomId);

      await tester.tap(find.byKey(chatMessageMenuKey(sent.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatEditMenuItemKey));
      await tester.pumpAndSettle();

      // 編集中は、入力欄にそのメッセージが入る
      expect(find.byKey(kChatEditBannerKey), findsOneWidget);
      expect(inputController(tester).text, 'まちがい');

      await tester.enterText(find.byKey(kChatInputKey), '正しい');
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatEditBannerKey), findsNothing);
      expect(inputController(tester).text, isEmpty);
      expect(find.text('正しい'), findsOneWidget);
      expect(find.text('まちがい'), findsNothing);
      expect(find.textContaining('編集済み'), findsOneWidget);
      final saved = (await repository.messages(roomId, userId: _me.id)).single;
      expect(saved.body, '正しい');
      expect(saved.isEdited, isTrue);
      // 新しいメッセージは増えない
      expect(await repository.messages(roomId, userId: _me.id), hasLength(1));
    });

    testWidgets('自分のメッセージは確認後に送信を取り消せる', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: '取り消す本文',
      );
      await open(tester, initialRoomId: roomId);

      await tester.tap(find.byKey(chatMessageMenuKey(sent.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatWithdrawMenuItemKey));
      await tester.pumpAndSettle();
      expect(
        find.text('このメッセージの送信を取り消しますか？相手の画面からも非表示になります。'),
        findsOneWidget,
      );

      await tester.tap(find.text('送信を取り消す').last);
      await tester.pumpAndSettle();

      expect(find.text('メッセージの送信を取り消しました'), findsWidgets);
      expect(find.text('取り消す本文'), findsNothing);
      expect(find.byKey(chatMessageMenuKey(sent.id)), findsNothing);
      expect(
        (await repository.messages(roomId, userId: _me.id)).single.isDeleted,
        isTrue,
      );
    });

    testWidgets('相手が取り消したメッセージも画面に反映する', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: '相手の本文',
      );
      await open(tester, initialRoomId: roomId);
      expect(find.text('相手の本文'), findsWidgets);

      await repository.withdraw(messageId: sent.id, userId: _partner.id);
      await tester.pumpAndSettle();

      expect(find.text('メッセージの送信を取り消しました'), findsWidgets);
      expect(find.text('相手の本文'), findsNothing);
    });

    testWidgets('編集をやめると、書きかけの下書きが戻る', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: '送ったもの',
      );
      await open(tester, initialRoomId: roomId);

      await tester.enterText(find.byKey(kChatInputKey), '書きかけ');
      await tester.tap(find.byKey(chatMessageMenuKey(sent.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatEditMenuItemKey));
      await tester.pumpAndSettle();
      expect(inputController(tester).text, '送ったもの');

      await tester.tap(find.byKey(kChatEditCancelKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kChatEditBannerKey), findsNothing);
      expect(inputController(tester).text, '書きかけ');
      final unchanged = (await repository.messages(roomId, userId: _me.id)).single;
      expect(unchanged.isEdited, isFalse);
    });

    testWidgets('編集では本文を空にできない（メッセージは変わらない）', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: '消せない',
      );
      await open(tester, initialRoomId: roomId);

      await tester.tap(find.byKey(chatMessageMenuKey(sent.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatEditMenuItemKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kChatInputKey), '  ');
      await tester.tap(find.byKey(kChatSendKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('メッセージを入力してください'), findsOneWidget);
      // 編集は続いたまま
      expect(find.byKey(kChatEditBannerKey), findsOneWidget);
      final saved = (await repository.messages(roomId, userId: _me.id)).single;
      expect(saved.body, '消せない');
    });

    testWidgets('編集中は、画像を添付するボタンが使えない', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _me.id,
        body: '送った',
      );
      await open(tester, initialRoomId: roomId);

      await tester.tap(find.byKey(chatMessageMenuKey(sent.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kChatEditMenuItemKey));
      await tester.pumpAndSettle();

      expect(
        tester.widget<IconButton>(find.byKey(kChatImageButtonKey)).onPressed,
        isNull,
      );
    });

    testWidgets('相手が編集したメッセージも、開いている画面に反映される', (tester) async {
      final roomId = await openRoom();
      final sent = await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: 'ふるい',
      );
      await open(tester, initialRoomId: roomId);
      expect(find.text('ふるい'), findsOneWidget);
      expect(find.textContaining('編集済み'), findsNothing);

      await repository.edit(
        messageId: sent.id,
        userId: _partner.id,
        body: 'あたらしい',
      );
      await tester.pumpAndSettle();

      expect(find.text('あたらしい'), findsOneWidget);
      expect(find.text('ふるい'), findsNothing);
      expect(find.textContaining('編集済み'), findsOneWidget);
    });

    testWidgets('会話一覧の最後のメッセージにも、画像は「[画像]」と出る', (tester) async {
      final roomId = await openRoom();
      await repository.send(
        roomId: roomId,
        senderId: _partner.id,
        body: '',
        image: _pngImage,
      );

      await open(tester);

      expect(find.text('[画像]'), findsOneWidget);
    });
  });
}
