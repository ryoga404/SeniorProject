import 'package:flutter/material.dart';

import 'app_notification.dart';
import 'notification_center.dart';
import 'system_notifier.dart';

/// 通知の一覧。新しい順に並べ、未読には印を付ける。タップすると既読になる。
///
/// OSの通知（Android / Linux）が許可されていないときは、上に案内を出す。
/// 許可されていなくても、通知はこの一覧で確認できる。
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.center,
    this.onOpenChatRoom,
    this.onOpenClassRoom,
  });

  final NotificationCenter center;

  /// チャットの通知をタップしたときに、その会話（ルームID）を開く動作。
  /// 省略すると、他の通知と同じように内容をポップアップで表示する
  final void Function(String roomId)? onOpenChatRoom;

  /// クラスルームの通知（投稿・編集・コメント・リアクション）をタップしたときに、
  /// そのクラス（クラスID）のクラスルームを開く動作。省略すると内容をポップアップで表示する
  final void Function(String classId)? onOpenClassRoom;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification>? _items;

  @override
  void initState() {
    super.initState();
    _load(refreshFirst: true);
  }

  /// [refreshFirst] が true のときは、先に未配信の通知をOSの通知として出してから一覧を読む
  Future<void> _load({bool refreshFirst = false}) async {
    if (refreshFirst) await widget.center.refresh();
    final items = await widget.center.notifications();
    if (!mounted) return;
    setState(() => _items = items);
  }

  Future<void> _open(AppNotification notification) async {
    if (!notification.isRead) {
      await widget.center.markRead(notification.id);
      await _load();
    }
    if (!mounted) return;
    // チャットの通知は、内容をポップアップで見せる代わりに、その会話を開く
    final roomId = notification.refId;
    final openChat = widget.onOpenChatRoom;
    if (notification.kind == NotificationKind.chatMessage &&
        roomId != null &&
        openChat != null) {
      openChat(roomId);
      return;
    }
    // クラスルームの通知も同じように、そのクラスルームを開く
    final classId = notification.classId;
    final openClassRoom = widget.onOpenClassRoom;
    if (notification.kind.isClassRoom &&
        classId != null &&
        openClassRoom != null) {
      openClassRoom(classId);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(notification.title),
        content: Text(notification.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _markAllRead() async {
    await widget.center.markAllRead();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('通知'),
        actions: [
          TextButton(
            onPressed: items == null || items.every((n) => n.isRead)
                ? null
                : _markAllRead,
            child: const Text('すべて既読'),
          ),
        ],
      ),
      body: Column(
        children: [
          ListenableBuilder(
            listenable: widget.center,
            builder: (context, _) => _buildPermissionNotice(context),
          ),
          Expanded(
            child: items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? const Center(child: Text('通知はありません'))
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) => _buildTile(context, items[i]),
                      ),
          ),
        ],
      ),
    );
  }

  /// OSの通知が許可されていないときの案内。対応していない環境（Web など）では出さない
  Widget _buildPermissionNotice(BuildContext context) {
    if (!isSystemNotificationSupported ||
        widget.center.systemPermissionGranted != false) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('notification_permission_notice'),
      width: double.infinity,
      color: scheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Icon(Icons.notifications_off_outlined, color: scheme.onSecondaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '端末の通知がオフになっています。新しい通知はこの一覧で確認できます。'
              '端末の設定で通知を許可すると、届いたときにお知らせします。',
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
          ),
          TextButton(
            onPressed: widget.center.retryPermission,
            child: const Text('許可する'),
          ),
        ],
      ),
    );
  }

  Widget _buildTile(BuildContext context, AppNotification n) {
    final theme = Theme.of(context);
    final unread = !n.isRead;
    return ListTile(
      key: ValueKey('notification_${n.id}'),
      leading: Icon(
        switch (n.kind) {
          NotificationKind.timetableAdded => Icons.event_available_outlined,
          NotificationKind.chatMessage => Icons.chat_bubble_outline,
          NotificationKind.timetableUpdated => Icons.edit_calendar_outlined,
          NotificationKind.classPostCreated => Icons.campaign_outlined,
          NotificationKind.classPostEdited => Icons.edit_note_outlined,
          NotificationKind.classPostComment => Icons.comment_outlined,
          NotificationKind.classReplyReply => Icons.reply_outlined,
          NotificationKind.classReaction => Icons.add_reaction_outlined,
        },
        color: unread ? theme.colorScheme.primary : theme.colorScheme.outline,
      ),
      title: Text(
        n.title,
        style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.normal),
      ),
      subtitle: Text(
        '${n.body}\n${_formatTime(n.createdAt)}',
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: unread
          ? Icon(Icons.circle, size: 10, color: theme.colorScheme.primary)
          : null,
      onTap: () => _open(n),
    );
  }

  static String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${t.month}/${t.day} $hh:$mm';
  }
}
