import 'package:flutter/material.dart';

import '../application/application_mono.dart';
import '../auth/mono_form_theme.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'app_notification.dart';
import 'important_colors.dart';
import 'notification_center.dart';
import 'system_notifier.dart';

enum _NotificationCategory {
  all('すべて', Icons.notifications_none),
  chat('チャット', Icons.chat_bubble_outline),
  calls('電話・ビデオ通話', Icons.call_outlined),
  other('その他', Icons.more_horiz);

  const _NotificationCategory(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// 通知の一覧。新しい順に並べ、未読には印を付ける。タップすると既読になる。
///
/// 同じ会話・同じクラスのクラスルーム・同じクラスの時間割の通知は、1つにまとめて重ねて出す。
/// 一番上のカードをタップすると展開し、展開中にもう一度タップすると移動先を開く。
/// 展開中は、各カードの右側のボタンでまとめ直せる。
///
/// OSの通知（Android / Linux）が許可されていないときは、上に案内を出す。
/// 許可されていなくても、通知はこの一覧で確認できる。
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.center,
    this.onOpenChatRoom,
    this.onOpenClassRoom,
    this.onOpenTimetable,
  });

  final NotificationCenter center;

  /// チャットの通知をタップしたときに、その会話（ルームID）を開く動作。
  /// 省略すると、他の通知と同じように内容をポップアップで表示する
  final void Function(String roomId)? onOpenChatRoom;

  /// クラスルームの通知（投稿・編集・コメント・リアクション）をタップしたときに、
  /// そのクラス（クラスID）のクラスルームを開く動作。省略すると内容をポップアップで表示する
  final void Function(String classId)? onOpenClassRoom;

  /// 時間割の通知をタップしたときに、そのクラス（クラスID）の時間割を開く動作。
  /// 省略すると内容をポップアップで表示する
  final void Function(String classId)? onOpenTimetable;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification>? _items;
  String? _error;
  _NotificationCategory _category = _NotificationCategory.all;

  /// 展開しているまとまり（[_groupKey]）
  final Set<String> _expanded = {};

  @override
  void initState() {
    super.initState();
    _load(refreshFirst: true);
  }

  /// [refreshFirst] が true のときは、先に未配信の通知をOSの通知として出してから一覧を読む
  Future<void> _load({bool refreshFirst = false}) async {
    if (mounted && _error != null) {
      setState(() => _error = null);
    }
    try {
      if (refreshFirst) await widget.center.refresh();
      final items = await widget.center.notifications();
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '通知を読み込めませんでした。通信状態を確認して再読み込みしてください。';
      });
    }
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
    if ((notification.kind == NotificationKind.chatMessage ||
            notification.kind == NotificationKind.chatCall) &&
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
    // 時間割の通知は、そのクラスの時間割を開く
    final openTimetable = widget.onOpenTimetable;
    if (notification.kind.isTimetable &&
        classId != null &&
        openTimetable != null) {
      openTimetable(classId);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(notification.title),
        content: SingleChildScrollView(child: Text(notification.body)),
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
        content: const Text(
          '既読の通知を削除しますか？（「重要」タグの付いた通知は残ります）この操作は取り消せません。',
        ),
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

  Future<void> _deleteSingle(AppNotification n) async {
    await widget.center.delete(n.id);
    if (mounted) await _load();
  }

  PopupMenuItem<String> _deleteMenuItem(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return PopupMenuItem<String>(
      value: 'delete',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.delete_outline, size: 18, color: errorColor),
          const SizedBox(width: 8),
          Text('この通知を削除', style: TextStyle(color: errorColor)),
        ],
      ),
    );
  }

  Future<void> _showContextMenu(
    BuildContext context,
    Offset globalPosition,
    AppNotification n,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final size = overlay?.size ?? MediaQuery.sizeOf(context);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        size.width - globalPosition.dx,
        size.height - globalPosition.dy,
      ),
      items: [_deleteMenuItem(context)],
    );
    if (selected == 'delete' && mounted) {
      await _deleteSingle(n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final items = _items;
    final unreadCount = items?.where((n) => !n.isRead).length ?? 0;
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        top: !shellEmbedded,
        child: Column(
          children: [
            if (!shellEmbedded) _buildHeader(),
            Expanded(
              child: items == null
                  ? (_error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.cloud_off_outlined,
                                    size: 40,
                                    color: p.grey,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: p.ink),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    key: const ValueKey('notifications_retry'),
                                    onPressed: () => _load(refreshFirst: true),
                                    icon: const Icon(Icons.refresh),
                                    label: const Text('再読み込み'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Center(
                            child: CircularProgressIndicator(color: p.ink),
                          ))
                  : _buildNotificationList(items, unreadCount),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final p = MonoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Icon(Icons.notifications_none_rounded, color: p.ink),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '通知',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: p.ink,
                  ),
                ),
                Text(
                  '届いたお知らせを確認できます',
                  style: TextStyle(fontSize: 12, color: p.grey),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '再読み込み',
            onPressed: () => _load(refreshFirst: true),
            icon: Icon(Icons.refresh, color: p.ink),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationList(List<AppNotification> items, int unreadCount) {
    final p = MonoPalette.of(context);
    final compact = isCompactViewport(context);
    return RefreshIndicator(
      color: p.ink,
      onRefresh: () => _load(refreshFirst: true),
      child: ListView(
        padding: compact
            ? const EdgeInsets.fromLTRB(12, 8, 12, 24)
            : const EdgeInsets.fromLTRB(16, 8, 16, 24),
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
    final p = MonoPalette.of(context);
    final compact = isCompactViewport(context);
    final filtered = items.where(_matchesCategory).toList();
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.all(compact ? 12 : 16),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.list_alt, color: p.ink),
                    Text(
                      '通知一覧',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: p.ink,
                      ),
                    ),
                    _CountBadge(label: '${items.length}件'),
                    if (unreadCount > 0)
                      _CountBadge(label: '未読 $unreadCount件'),
                  ],
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: unreadCount == 0 ? null : _markAllRead,
                      style: TextButton.styleFrom(foregroundColor: p.ink),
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
          Divider(height: 1, color: p.line),
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 10 : 16, 12, compact ? 10 : 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in _NotificationCategory.values)
                  ChoiceChip(
                    key: ValueKey('notification_category_${category.name}'),
                    selected: _category == category,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _category = category),
                    avatar: Icon(
                      category.icon,
                      size: 17,
                      color: _category == category
                          ? Theme.of(context).colorScheme.onSecondaryContainer
                          : p.grey,
                    ),
                    label: Text('${category.label} ${_countFor(items, category)}'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
              child: Column(
                children: [
                  Icon(Icons.notifications_none, size: 32, color: p.grey),
                  const SizedBox(height: 8),
                  Text('この分類の通知はありません', style: TextStyle(color: p.grey)),
                ],
              ),
            )
          else
            Padding(
              padding: EdgeInsets.all(compact ? 8 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: _buildGroups(filtered),
              ),
            ),
        ],
      ),
    );
  }

  bool _matchesCategory(AppNotification notification) => switch (_category) {
    _NotificationCategory.all => true,
    _NotificationCategory.chat =>
      notification.kind == NotificationKind.chatMessage,
    _NotificationCategory.calls =>
      notification.kind == NotificationKind.chatCall,
    _NotificationCategory.other =>
      notification.kind != NotificationKind.chatMessage &&
          notification.kind != NotificationKind.chatCall,
  };

  int _countFor(List<AppNotification> items, _NotificationCategory category) =>
      items.where((notification) {
        return switch (category) {
          _NotificationCategory.all => true,
          _NotificationCategory.chat =>
            notification.kind == NotificationKind.chatMessage,
          _NotificationCategory.calls =>
            notification.kind == NotificationKind.chatCall,
          _NotificationCategory.other =>
            notification.kind != NotificationKind.chatMessage &&
                notification.kind != NotificationKind.chatCall,
        };
      }).length;

  /// OSの通知が許可されていないときの案内。対応していない環境（Web など）では出さない
  Widget _buildPermissionNotice(BuildContext context) {
    if (!isSystemNotificationSupported ||
        widget.center.systemPermissionGranted != false) {
      return const SizedBox.shrink();
    }
    final p = MonoPalette.of(context);
    return Container(
      key: const ValueKey('notification_permission_notice'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.notifications_off_outlined,
            color: p.grey,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '端末の通知がオフになっています',
                  style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '新しい通知はこの一覧で確認できます。端末の設定で通知を許可すると、届いたときにお知らせします。',
                  style: TextStyle(color: p.grey, fontSize: 12),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: widget.center.retryPermission,
                    style: TextButton.styleFrom(foregroundColor: p.ink),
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

  /// まとめる単位。チャットは会話ごと、クラスルームと時間割はそれぞれクラスごと
  static String _groupKey(AppNotification n) {
    if (n.kind == NotificationKind.chatMessage ||
        n.kind == NotificationKind.chatCall) {
      return 'chat:${n.refId}';
    }
    if (n.kind.isClassRoom) return 'classroom:${n.classId}';
    return 'timetable:${n.classId}';
  }

  /// [items]（新しい順）をまとまりごとのカードにする。まとまりは、中の最新の通知の順に並ぶ
  List<Widget> _buildGroups(List<AppNotification> items) {
    final groups = <String, List<AppNotification>>{};
    for (final n in items) {
      (groups[_groupKey(n)] ??= []).add(n);
    }
    final cards = <Widget>[];
    for (final MapEntry(:key, value: group) in groups.entries) {
      if (group.length == 1) {
        cards.add(_buildCard(group.first, onTap: () => _open(group.first)));
      } else if (_expanded.contains(key)) {
        // 展開中は、ずらさずに通常のカードと同じ幅で並べる
        for (final n in group) {
          cards.add(
            _buildCard(
              n,
              onTap: () => _open(n),
              onCollapse: () => setState(() => _expanded.remove(key)),
            ),
          );
        }
      } else {
        cards.add(_buildStack(key, group));
      }
    }
    return cards;
  }

  /// まとめた状態。一番上（最新）のカードと、下に重なったカードの端を出す
  Widget _buildStack(String key, List<AppNotification> group) {
    return Column(
      key: ValueKey('notification_group_$key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCard(
          group.first,
          onTap: () => setState(() => _expanded.add(key)),
          count: group.length,
          unread: group.any((n) => !n.isRead),
          important: group.any((n) => n.isImportant),
        ),
        _stackEdge(10),
        if (group.length > 2) _stackEdge(20),
      ],
    );
  }

  Widget _stackEdge(double inset) {
    final p = MonoPalette.of(context);
    return Container(
      height: 6,
      margin: EdgeInsets.symmetric(horizontal: inset),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
        border: Border.all(color: p.line),
      ),
    );
  }

  Widget _buildCard(
    AppNotification n, {
    required VoidCallback onTap,
    VoidCallback? onCollapse,
    int count = 1,
    bool? unread,
    bool? important,
  }) {
    final p = MonoPalette.of(context);
    final imp = ImportantPalette.of(context);
    final showUnread = unread ?? !n.isRead;
    // まとめた状態では、中に1件でも重要通知があれば重要の色にする
    final showImportant = important ?? n.isImportant;
    // グループ状態（count > 1）のときは解除（展開）するまで個別削除できないようにする
    final canDeleteIndividually = count == 1;
    final tile = InkWell(
      key: ValueKey('notification_${n.id}'),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          14,
          (onCollapse != null || canDeleteIndividually) ? 4 : 12,
          14,
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: showImportant ? imp.soft : p.soft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                _iconFor(n.kind),
                color: showImportant ? imp.ink : p.ink,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (n.isImportant && count == 1) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: p.isDark ? imp.soft : p.ink,
                            border: p.isDark
                                ? Border.all(color: imp.line)
                                : null,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '重要',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: p.isDark ? imp.ink : p.onInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          n.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                showUnread ? FontWeight.bold : FontWeight.w500,
                            color: p.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    n.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: p.grey),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    count > 1
                        ? '${_formatTime(n.createdAt)} ・ $count件'
                        : _formatTime(n.createdAt),
                    style: TextStyle(fontSize: 12, color: p.grey),
                  ),
                ],
              ),
            ),
            if (showUnread) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: p.ink,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return Material(
      color: p.isDark ? p.soft : p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: canDeleteIndividually
                ? GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onSecondaryTapDown: (details) =>
                        _showContextMenu(context, details.globalPosition, n),
                    child: tile,
                  )
                : tile,
          ),
          if (onCollapse != null)
            IconButton(
              key: ValueKey('notification_collapse_${n.id}'),
              tooltip: 'まとめる',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 44),
              onPressed: onCollapse,
              icon: Icon(Icons.unfold_less, size: 20, color: p.grey),
            ),
          if (canDeleteIndividually)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: PopupMenuButton<String>(
                key: ValueKey('notification_menu_${n.id}'),
                tooltip: 'メニュー',
                icon: Icon(Icons.more_horiz, size: 20, color: p.grey),
                onSelected: (value) {
                  if (value == 'delete') _deleteSingle(n);
                },
                itemBuilder: (context) => [_deleteMenuItem(context)],
              ),
            ),
        ],
      ),
    );
  }

  static IconData _iconFor(NotificationKind kind) => switch (kind) {
    NotificationKind.timetableAdded => Icons.event_available_outlined,
    NotificationKind.chatMessage => Icons.chat_bubble_outline,
    NotificationKind.chatCall => Icons.call_outlined,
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
    final p = MonoPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.ink,
        ),
      ),
    );
  }
}
