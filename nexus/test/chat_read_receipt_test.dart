import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/chat/chat_repository.dart';

/// [reads]（ユーザーID → 最後に読んだメッセージID）のうち、[messageId] を読んだ人
List<String> _readers(Map<String, int> reads, int messageId, Iterable<String> others) => [
      for (final id in others)
        if ((reads[id] ?? 0) >= messageId) id,
    ];

void main() {
  group('既読位置（目のマーク用）', () {
    test('1対1: 相手が読むまでは、送ったメッセージに既読がつかない', () async {
      final repo = InMemoryChatRepository();
      final roomId = await repo.openDirectRoom(userId: 'a', partnerId: 'b');
      final sent = await repo.send(roomId: roomId, senderId: 'a', body: 'こんにちは');

      var reads = await repo.readPositions(roomId, userId: 'a');
      expect(reads['a'], sent.id); // 送った本人は読んだ扱い
      expect(_readers(reads, sent.id, ['b']), isEmpty);

      await repo.markRead(roomId: roomId, userId: 'b');
      reads = await repo.readPositions(roomId, userId: 'a');
      expect(_readers(reads, sent.id, ['b']), ['b']);
    });

    test('グループ: 1人でも読めばそのメッセージに既読がつく（読んでいない人は含まれない）', () async {
      final repo = InMemoryChatRepository();
      final roomId = await repo.createGroupRoom(
        creatorId: 'a',
        name: 'グループ',
        memberIds: ['b', 'c'],
      );
      final first = await repo.send(roomId: roomId, senderId: 'a', body: '1通目');
      await repo.markRead(roomId: roomId, userId: 'b');
      final second = await repo.send(roomId: roomId, senderId: 'a', body: '2通目');

      final reads = await repo.readPositions(roomId, userId: 'a');
      expect(_readers(reads, first.id, ['b', 'c']), ['b']);
      expect(_readers(reads, second.id, ['b', 'c']), isEmpty);
    });

    test('参加者でなければ読めない', () async {
      final repo = InMemoryChatRepository();
      final roomId = await repo.openDirectRoom(userId: 'a', partnerId: 'b');
      expect(
        () => repo.readPositions(roomId, userId: 'x'),
        throwsA(isA<ChatRoomAccessException>()),
      );
    });
  });
}
