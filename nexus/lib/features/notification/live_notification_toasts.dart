import 'dart:async';

import 'package:flutter/material.dart';

import 'app_notification.dart';
import 'notification_center.dart';

/// アプリを前面で使っている間に届いた通知を右下へ短時間表示する。
class LiveNotificationToasts extends StatefulWidget {
  const LiveNotificationToasts({
    super.key,
    required this.center,
    required this.child,
  });

  final NotificationCenter? center;
  final Widget child;

  @override
  State<LiveNotificationToasts> createState() => _LiveNotificationToastsState();
}

class _LiveNotificationToastsState extends State<LiveNotificationToasts> {
  StreamSubscription<AppNotification>? _subscription;
  final List<AppNotification> _items = [];
  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant LiveNotificationToasts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.center != widget.center) _listen();
  }

  void _listen() {
    _subscription?.cancel();
    _items.clear();
    _dismissTimer?.cancel();
    _subscription = widget.center?.liveNotifications.listen(_show);
  }

  void _show(AppNotification notification) {
    if (!mounted) return;
    setState(() {
      _items.add(notification);
      if (_items.length > 3) _items.removeAt(0);
    });
    _scheduleDismiss();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(const Duration(seconds: 6), _dismissFirst);
  }

  void _dismissFirst() {
    if (!mounted || _items.isEmpty) return;
    setState(() => _items.removeAt(0));
    if (_items.isNotEmpty) _scheduleDismiss();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _dismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_items.isNotEmpty)
        Positioned(
          right: 20,
          bottom: 20,
          child: SafeArea(
            child: SizedBox(
              width: (MediaQuery.sizeOf(context).width - 40)
                  .clamp(0, 360)
                  .toDouble(),
              child: _LiveNotificationCard(
                notification: _items.first,
                onDismiss: _dismissFirst,
              ),
            ),
          ),
        ),
    ],
  );
}

class _LiveNotificationCard extends StatelessWidget {
  const _LiveNotificationCard({
    required this.notification,
    required this.onDismiss,
  });

  final AppNotification notification;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      elevation: 8,
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.fromLTRB(16, 13, 8, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_iconFor(notification.kind), color: colors.primary, size: 21),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    notification.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (notification.body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      notification.body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: '閉じる',
              onPressed: onDismiss,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(NotificationKind kind) => switch (kind) {
    NotificationKind.chatMessage => Icons.chat_bubble_outline,
    NotificationKind.classPostCreated => Icons.campaign_outlined,
    NotificationKind.classPostComment || NotificationKind.classReplyReply =>
      Icons.reply_outlined,
    NotificationKind.classReaction => Icons.add_reaction_outlined,
    _ => Icons.notifications_outlined,
  };
}
