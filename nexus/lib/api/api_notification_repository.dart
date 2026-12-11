import '../features/notification/app_notification.dart';
import '../features/notification/notification_repository.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [NotificationRepository] 実装。
class ApiNotificationRepository implements NotificationRepository {
  ApiNotificationRepository(this._client);

  final ApiClient _client;

  @override
  Future<void> addAll(List<NewNotification> notifications) async {
    if (notifications.isEmpty) return;
    await _client.postJson(
      '/notifications/batch',
      body: {
        'notifications': [
          for (final n in notifications)
            {
              'userId': n.userId,
              'kind': n.kind.dbValue,
              'title': n.title,
              'body': n.body,
              if (n.classId != null) 'classId': n.classId,
              if (n.refId != null) 'refId': n.refId,
              if (n.fromUserId != null) 'fromUserId': n.fromUserId,
              if (n.applicationId != null) 'applicationId': n.applicationId,
              if (n.isImportant) 'isImportant': true,
            },
        ],
      },
    );
  }

  @override
  Future<List<AppNotification>> forUser(
    String userId, {
    int limit = 100,
  }) async {
    final data = await _client.getJson(
      '/notifications',
      query: {'limit': '$limit'},
    );
    final list = data['notifications'] as List<dynamic>? ?? const [];
    return [for (final item in list.cast<Map<String, dynamic>>()) _parse(item)];
  }

  @override
  Future<int> unreadCount(String userId) async {
    final data = await _client.getJson('/notifications/unread-count');
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<AppNotification>> undelivered(String userId) async {
    final data = await _client.getJson('/notifications/undelivered');
    final list = data['notifications'] as List<dynamic>? ?? const [];
    return [for (final item in list.cast<Map<String, dynamic>>()) _parse(item)];
  }

  @override
  Future<void> markDelivered(Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await _client.postJson('/notifications/delivered', body: {'ids': list});
  }

  @override
  Future<void> markRead(int id, {required String userId}) async {
    await _client.postJson('/notifications/$id/read');
  }

  @override
  Future<void> markAllRead(String userId) async {
    await _client.postJson('/notifications/read-all');
  }

  @override
  Future<void> deleteRead(String userId) async {
    await _client.deleteJson('/notifications/read');
  }

  @override
  Future<void> delete(int id, {required String userId}) async {
    await _client.deleteJson('/notifications/$id');
  }

  @override
  Future<void> markReadByRef(
    String userId, {
    required NotificationKind kind,
    required String refId,
  }) async {
    await _client.postJson(
      '/notifications/read-by-ref',
      body: {'kind': kind.dbValue, 'refId': refId},
    );
  }

  static AppNotification _parse(Map<String, dynamic> map) {
    final readAt = map['readAt'] as String?;
    final deliveredAt = map['deliveredAt'] as String?;
    return AppNotification(
      id: (map['id'] as num).toInt(),
      userId: map['userId'] as String,
      classId: map['classId'] as String?,
      refId: map['refId'] as String?,
      kind: NotificationKind.fromDb(map['kind'] as String),
      title: map['title'] as String,
      body: map['body'] as String,
      createdAt: parseApiDateTime(map['createdAt'] as String),
      readAt: readAt == null ? null : parseApiDateTime(readAt),
      deliveredAt: deliveredAt == null ? null : parseApiDateTime(deliveredAt),
      isImportant: map['isImportant'] == true,
    );
  }
}
