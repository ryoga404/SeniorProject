import 'package:sqflite/sqflite.dart';

import 'app_notification.dart';
import 'notification_repository.dart';

/// 端末内のSQLite（sqflite）に通知を保存する実装。テーブルは `notifications`（[AppDatabase] 参照）。
class SqfliteNotificationRepository implements NotificationRepository {
  /// [now] はテスト用（作成・既読の時刻に使う）
  SqfliteNotificationRepository(this._db, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  @override
  Future<void> addAll(List<NewNotification> notifications) async {
    if (notifications.isEmpty) return;
    final createdAt = _now().toIso8601String();
    // 通知管理番号: 同じときにまとめて作った通知（受信者ごとに1件）で共通の番号（ER図の通知管理番号）
    final managementNo = 'nm-${_now().microsecondsSinceEpoch}';
    final batch = _db.batch();
    for (final n in notifications) {
      batch.insert('notifications', {
        'management_no': managementNo,
        // 通知イベント（notification_events）は、種類と同じ値
        'event_id': n.kind.dbValue,
        'from_user_id': n.fromUserId,
        'application_id': n.applicationId,
        'user_id': n.userId,
        'class_id': n.classId,
        'ref_id': n.refId,
        'kind': n.kind.dbValue,
        'title': n.title,
        'body': n.body,
        'created_at': createdAt,
      });
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<AppNotification>> forUser(String userId, {int limit = 100}) async {
    final rows = await _db.query(
      'notifications',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC, notification_id DESC',
      limit: limit,
    );
    return rows.map(_fromRow).toList();
  }

  @override
  Future<int> unreadCount(String userId) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) FROM notifications WHERE user_id = ? AND read_at IS NULL',
      [userId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  @override
  Future<List<AppNotification>> undelivered(String userId) async {
    final rows = await _db.query(
      'notifications',
      where: 'user_id = ? AND delivered_at IS NULL',
      whereArgs: [userId],
      orderBy: 'notification_id ASC',
    );
    return rows.map(_fromRow).toList();
  }

  @override
  Future<void> markDelivered(Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final placeholders = List.filled(list.length, '?').join(', ');
    await _db.rawUpdate(
      'UPDATE notifications SET delivered_at = ? '
      'WHERE notification_id IN ($placeholders) AND delivered_at IS NULL',
      [_now().toIso8601String(), ...list],
    );
  }

  @override
  Future<void> markRead(int id, {required String userId}) async {
    await _db.rawUpdate(
      'UPDATE notifications SET read_at = ? '
      'WHERE notification_id = ? AND user_id = ? AND read_at IS NULL',
      [_now().toIso8601String(), id, userId],
    );
  }

  @override
  Future<void> markAllRead(String userId) async {
    await _db.rawUpdate(
      'UPDATE notifications SET read_at = ? WHERE user_id = ? AND read_at IS NULL',
      [_now().toIso8601String(), userId],
    );
  }

  @override
  Future<void> markReadByRef(
    String userId, {
    required NotificationKind kind,
    required String refId,
  }) async {
    await _db.rawUpdate(
      'UPDATE notifications SET read_at = ? '
      'WHERE user_id = ? AND kind = ? AND ref_id = ? AND read_at IS NULL',
      [_now().toIso8601String(), userId, kind.dbValue, refId],
    );
  }

  AppNotification _fromRow(Map<String, Object?> row) {
    final readAt = row['read_at'] as String?;
    final deliveredAt = row['delivered_at'] as String?;
    return AppNotification(
      id: row['notification_id'] as int,
      userId: row['user_id'] as String,
      classId: row['class_id'] as String?,
      refId: row['ref_id'] as String?,
      kind: NotificationKind.fromDb(row['kind'] as String),
      title: row['title'] as String,
      body: row['body'] as String,
      createdAt: DateTime.parse(row['created_at'] as String),
      readAt: readAt == null ? null : DateTime.parse(readAt),
      deliveredAt: deliveredAt == null ? null : DateTime.parse(deliveredAt),
    );
  }
}
