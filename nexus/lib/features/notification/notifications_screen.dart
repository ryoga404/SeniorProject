import 'package:flutter/material.dart';

import '../application/application_mono.dart';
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

  Future<void> _deleteRead() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('既読通知を削除'),
        content: const Text('既読の通知をすべて削除しますか？この操作は取り消せません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.center.deleteRead();
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final unreadCount = items?.where((n) => !n.isRead).length ?? 0;
    return Scaffold(
      backgroundColor: kAppBg,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: items == null
                  ? const Center(
                      child: CircularProgressIndicator(color: kAppInk),
                    )
                  : _buildNotificationList(items, unreadCount),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          const Icon(Icons.notifications_none_rounded, color: kAppInk),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '通知',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: kAppInk,
                  ),
                ),
                Text(
                  '届いたお知らせを確認できます',
                  style: TextStyle(fontSize: 12, color: kAppGrey),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '再読み込み',
            onPressed: () => _load(refreshFirst: true),
            icon: const Icon(Icons.refresh, color: kAppInk),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationList(List<AppNotification> items, int unreadCount) {
    return RefreshIndicator(
      color: kAppInk,
      onRefresh: () => _load(refreshFirst: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ListenableBuilder(
            listenable: widget.center,
            builder: (context, _) => _buildPermissionNotice(context),
          ),
          _buildListPanel(items, unreadCount),
        ],
      ),
    );
  }

  Widget _buildListPanel(List<AppNotification> items, int unreadCount) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kAppLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.list_alt, color: kAppInk),
                    const SizedBox(width: 8),
                    const Text(
                      '通知一覧',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: kAppInk,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CountBadge(label: '${items.length}件'),
                    if (unreadCount > 0) ...[
                      const SizedBox(width: 6),
                      _CountBadge(label: '未読 $unreadCount件'),
                    ],
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: unreadCount == 0 ? null : _markAllRead,
                      style: TextButton.styleFrom(foregroundColor: kAppInk),
                      child: const Text('すべて既読'),
                    ),
                    TextButton.icon(
                      onPressed: _deleteRead,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('既読を削除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: kAppLine),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36, horizontal: 16),
              child: Column(
                children: [
                  Icon(Icons.notifications_none, size: 32, color: kAppGrey),
                  SizedBox(height: 8),
                  Text('通知はありません', style: TextStyle(color: kAppGrey)),
                ],
              ),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: kAppLine),
              _buildTile(context, items[i]),
            ],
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
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kAppSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kAppLine),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.notifications_off_outlined,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '端末の通知がオフになっています',
                  style: TextStyle(color: kAppInk, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  '新しい通知はこの一覧で確認できます。端末の設定で通知を許可すると、届いたときにお知らせします。',
                  style: TextStyle(color: kAppGrey, fontSize: 12),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: widget.center.retryPermission,
                    style: TextButton.styleFrom(foregroundColor: kAppInk),
                    child: const Text('許可する'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTile(BuildContext context, AppNotification n) {
    final unread = !n.isRead;
    return InkWell(
      key: ValueKey('notification_${n.id}'),
      onTap: () => _open(n),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: kAppSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_iconFor(n.kind), color: kAppInk, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: unread ? FontWeight.bold : FontWeight.w500,
                      color: kAppInk,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    n.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: kAppGrey),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _formatTime(n.createdAt),
                    style: const TextStyle(fontSize: 12, color: kAppGrey),
                  ),
                ],
              ),
            ),
            if (unread) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: kAppInk,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static IconData _iconFor(NotificationKind kind) => switch (kind) {
    NotificationKind.timetableAdded => Icons.event_available_outlined,
    NotificationKind.chatMessage => Icons.chat_bubble_outline,
    NotificationKind.timetableUpdated => Icons.edit_calendar_outlined,
    NotificationKind.classPostCreated => Icons.campaign_outlined,
    NotificationKind.classPostEdited => Icons.edit_note_outlined,
    NotificationKind.classPostComment => Icons.comment_outlined,
    NotificationKind.classReplyReply => Icons.reply_outlined,
    NotificationKind.classReaction => Icons.add_reaction_outlined,
  };

  static String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${t.month}/${t.day} $hh:$mm';
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: kAppSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: kAppInk,
        ),
      ),
    );
  }
}
