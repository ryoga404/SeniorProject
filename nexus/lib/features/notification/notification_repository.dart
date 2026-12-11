import 'app_notification.dart';

/// 通知の保存先。受信者（ユーザー）ごとに持つ。
///
/// 通常は `ApiNotificationRepository`（AWS バックエンド）を使い、
/// テストではメモリ上の [InMemoryNotificationRepository] を使う。
abstract class NotificationRepository {
  /// 通知を作る（受信者ごとに1件）
  Future<void> addAll(List<NewNotification> notifications);

  /// [userId] 宛ての通知を新しい順で返す（最大 [limit] 件）
  Future<List<AppNotification>> forUser(String userId, {int limit = 100});

  /// [userId] 宛ての未読の件数
  Future<int> unreadCount(String userId);

  /// [userId] 宛てで、まだOSの通知として表示していないもの（古い順）
  Future<List<AppNotification>> undelivered(String userId);

  /// OSの通知として表示した、または表示しないと決めたものに印を付ける
  Future<void> markDelivered(Iterable<int> ids);

  /// 既読にする。[userId] 本人宛てのものだけが対象（他人の通知は変わらない）
  Future<void> markRead(int id, {required String userId});

  /// [userId] 宛ての通知をすべて既読にする
  Future<void> markAllRead(String userId);

  /// [userId] 宛ての既読通知をすべて削除する（「重要」タグ付きの通知は残す）
  Future<void> deleteRead(String userId);

  /// [id] の通知を1件削除する（[userId] 本人宛てのものだけが対象）
  Future<void> delete(int id, {required String userId});

  /// [userId] 宛てで、種類が [kind]・対象が [refId] の通知を既読にする。
  /// チャットの会話を開いたとき、その会話の通知をまとめて既読にするのに使う
  Future<void> markReadByRef(
    String userId, {
    required NotificationKind kind,
    required String refId,
  });
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemoryNotificationRepository implements NotificationRepository {
  /// [now] はテスト用（作成・既読の時刻に使う）
  InMemoryNotificationRepository({DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<AppNotification> _items = [];
  int _nextId = 1;

  @override
  Future<void> addAll(List<NewNotification> notifications) async {
    final createdAt = _now();
    for (final n in notifications) {
      _items.add(
        AppNotification(
          id: _nextId++,
          userId: n.userId,
          classId: n.classId,
          refId: n.refId,
          kind: n.kind,
          title: n.title,
          body: n.body,
          createdAt: createdAt,
          isImportant: n.isImportant,
        ),
      );
    }
  }

  @override
  Future<List<AppNotification>> forUser(String userId, {int limit = 100}) async {
    final mine = _items.where((n) => n.userId == userId).toList()
      ..sort((a, b) {
        final byTime = b.createdAt.compareTo(a.createdAt);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
    return mine.take(limit).toList();
  }

  @override
  Future<int> unreadCount(String userId) async =>
      _items.where((n) => n.userId == userId && !n.isRead).length;

  @override
  Future<List<AppNotification>> undelivered(String userId) async =>
      _items.where((n) => n.userId == userId && !n.isDelivered).toList()
        ..sort((a, b) => a.id.compareTo(b.id));

  @override
  Future<void> markDelivered(Iterable<int> ids) async {
    final target = ids.toSet();
    final deliveredAt = _now();
    _replace((n) => target.contains(n.id) && !n.isDelivered, (n) {
      return _copy(n, deliveredAt: deliveredAt);
    });
  }

  @override
  Future<void> markRead(int id, {required String userId}) async {
    final readAt = _now();
    _replace(
      (n) => n.id == id && n.userId == userId && !n.isRead,
      (n) => _copy(n, readAt: readAt),
    );
  }

  @override
  Future<void> markAllRead(String userId) async {
    final readAt = _now();
    _replace(
      (n) => n.userId == userId && !n.isRead,
      (n) => _copy(n, readAt: readAt),
    );
  }

  @override
  Future<void> deleteRead(String userId) async {
    _items.removeWhere((n) => n.userId == userId && n.isRead && !n.isImportant);
  }

  @override
  Future<void> delete(int id, {required String userId}) async {
    _items.removeWhere((n) => n.id == id && n.userId == userId);
  }

  @override
  Future<void> markReadByRef(
    String userId, {
    required NotificationKind kind,
    required String refId,
  }) async {
    final readAt = _now();
    _replace(
      (n) =>
          n.userId == userId && n.kind == kind && n.refId == refId && !n.isRead,
      (n) => _copy(n, readAt: readAt),
    );
  }

  void _replace(
    bool Function(AppNotification) test,
    AppNotification Function(AppNotification) change,
  ) {
    for (var i = 0; i < _items.length; i++) {
      if (test(_items[i])) _items[i] = change(_items[i]);
    }
  }

  AppNotification _copy(
    AppNotification n, {
    DateTime? readAt,
    DateTime? deliveredAt,
  }) =>
      AppNotification(
        id: n.id,
        userId: n.userId,
        classId: n.classId,
        refId: n.refId,
        kind: n.kind,
        title: n.title,
        body: n.body,
        createdAt: n.createdAt,
        readAt: readAt ?? n.readAt,
        deliveredAt: deliveredAt ?? n.deliveredAt,
        isImportant: n.isImportant,
      );
}
