import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/user_avatar.dart';
import 'call_center.dart';
import 'call_models.dart';
import 'call_screen.dart';

/// テスト用のキー
const Key kIncomingCallPopupKey = ValueKey('incoming_call_popup');
const Key kIncomingCallAcceptKey = ValueKey('incoming_call_accept');
const Key kIncomingCallDeclineKey = ValueKey('incoming_call_decline');
const Key kActiveCallReturnBannerKey = ValueKey('active_call_return_banner');
const Key kActiveCallReturnButtonKey = ValueKey('active_call_return_button');
const Key kActiveCallEndBarButtonKey = ValueKey('active_call_end_bar_button');
const Key kLockScreenCallCoverKey = ValueKey('lock_screen_call_cover');

/// WebSocket 経由で着信が届いたときに、どのタブを開いていても最前面へ出す着信ポップアップ。
///
/// 「応答（参加）」を押すと [CallScreen] を開いて通話へ参加し、
/// 「拒否」を押すとポップアップを閉じてサーバーへ通知する。
class IncomingCallOverlay extends StatefulWidget {
  const IncomingCallOverlay({
    super.key,
    required this.callCenter,
    required this.child,
    this.icons,
  });

  final CallCenter callCenter;
  final Widget child;
  final UserIconCache? icons;

  @override
  State<IncomingCallOverlay> createState() => _IncomingCallOverlayState();
}

class _IncomingCallOverlayState extends State<IncomingCallOverlay> {
  bool _accepting = false;

  @override
  void initState() {
    super.initState();
    widget.callCenter.addListener(_onCallCenterChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeHandleAutoAccept();
    });
  }

  @override
  void didUpdateWidget(covariant IncomingCallOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.callCenter != widget.callCenter) {
      oldWidget.callCenter.removeListener(_onCallCenterChanged);
      widget.callCenter.addListener(_onCallCenterChanged);
    }
  }

  @override
  void dispose() {
    widget.callCenter.removeListener(_onCallCenterChanged);
    super.dispose();
  }

  void _onCallCenterChanged() {
    if (!mounted) return;
    final notice = widget.callCenter.lastNoticeMessage;
    if (notice != null) {
      widget.callCenter.clearNoticeMessage();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(notice)),
      );
    }
    _maybeHandleAutoAccept();
    setState(() {});
  }

  void _maybeHandleAutoAccept() {
    if (!mounted || _accepting) return;
    final pending = widget.callCenter.takePendingAutoAccept();
    if (pending == null || !pending.isAccept) return;
    unawaited(_acceptNativeAction(pending));
  }

  void _openCallScreenIfNeeded() {
    if (!mounted ||
        !widget.callCenter.isInCall ||
        widget.callCenter.isCallScreenVisible) {
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => CallScreen(
            callCenter: widget.callCenter,
            icons: widget.icons,
          ),
        ),
      ),
    );
  }

  Future<void> _acceptNativeAction(NativeCallAction action) async {
    if (_accepting) return;
    setState(() => _accepting = true);
    try {
      await widget.callCenter.startOrJoinCall(
        roomId: action.roomId,
        kind: action.kind,
      );
      if (!mounted) return;
      _openCallScreenIfNeeded();
    } catch (e) {
      widget.callCenter.clearLockScreenCallStateIfIdle();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('通話への参加に失敗しました: $e')),
      );
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  Future<void> _accept(ActiveCallInfo call) async {
    if (_accepting) return;
    setState(() => _accepting = true);
    try {
      final joined = await widget.callCenter.acceptIncomingCall();
      if (!mounted || joined == null) return;
      _openCallScreenIfNeeded();
    } catch (e) {
      widget.callCenter.clearLockScreenCallStateIfIdle();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('通話への参加に失敗しました: $e')),
      );
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  Future<void> _decline() async {
    await widget.callCenter.declineIncomingCall();
  }

  @override
  Widget build(BuildContext context) {
    final incoming = widget.callCenter.incomingCall;
    final activeCall = widget.callCenter.currentCall;
    final showLockScreenCover =
        widget.callCenter.isLockScreenCallActive &&
        !widget.callCenter.isCallScreenVisible;
    final showReturnBanner =
        !showLockScreenCover &&
        incoming == null &&
        activeCall != null &&
        !widget.callCenter.isCallScreenVisible;
    return Stack(
      children: [
        widget.child,
        if (showLockScreenCover)
          const Positioned.fill(
            child: Material(
              key: kLockScreenCallCoverKey,
              color: Color(0xFF11131A),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Color(0xFF7986CB),
                      ),
                    ),
                    SizedBox(height: 16),
                    Text(
                      '通話に接続しています…',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (showReturnBanner)
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Material(
                    key: kActiveCallReturnBannerKey,
                    elevation: 8,
                    borderRadius: BorderRadius.circular(14),
                    color: const Color(0xFF1B5E20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _openCallScreenIfNeeded,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              activeCall.kind.isVideo
                                  ? Icons.videocam
                                  : Icons.call,
                              color: Colors.white,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${activeCall.kind.label}中：${activeCall.displayTitle}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            TextButton(
                              key: kActiveCallReturnButtonKey,
                              onPressed: _openCallScreenIfNeeded,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('戻る'),
                            ),
                            const SizedBox(width: 4),
                            FilledButton(
                              key: kActiveCallEndBarButtonKey,
                              onPressed: () =>
                                  unawaited(widget.callCenter.leaveCurrentCall()),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFD32F2F),
                                foregroundColor: Colors.white,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                              ),
                              child: const Text('終了'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (incoming != null)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: _IncomingCallCard(
                    key: kIncomingCallPopupKey,
                    call: incoming,
                    icons: widget.icons,
                    accepting: _accepting,
                    onAccept: () => _accept(incoming),
                    onDecline: _decline,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 着信中だけマウントされ、リングアニメーションを動かすカード（通常時・通話中は 0fps）。
class _IncomingCallCard extends StatefulWidget {
  const _IncomingCallCard({
    super.key,
    required this.call,
    required this.accepting,
    required this.onAccept,
    required this.onDecline,
    this.icons,
  });

  final ActiveCallInfo call;
  final bool accepting;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final UserIconCache? icons;

  @override
  State<_IncomingCallCard> createState() => _IncomingCallCardState();
}

class _IncomingCallCardState extends State<_IncomingCallCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final accepting = widget.accepting;
    final onAccept = widget.onAccept;
    final onDecline = widget.onDecline;
    final icons = widget.icons;
    final subtitle = call.isGroup
        ? '${call.startedByName}がグループ${call.kind.label}を開始しました'
        : '${call.kind.label}の着信';
    return Material(
      elevation: 10,
      borderRadius: BorderRadius.circular(18),
      color: const Color(0xFF181C28),
      shadowColor: Colors.black54,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, child) => Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF66BB6A).withValues(
                          alpha: 0.35 + _pulse.value * 0.65,
                        ),
                        width: 2.5,
                      ),
                    ),
                    child: child,
                  ),
                  child: UserAvatar(
                    userId: call.startedBy,
                    name: call.displayTitle,
                    cache: icons,
                    radius: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        call.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            call.kind.isVideo ? Icons.videocam : Icons.call,
                            size: 14,
                            color: const Color(0xFF81C784),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: kIncomingCallDeclineKey,
                    onPressed: accepting ? null : onDecline,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFEF9A9A),
                      side: const BorderSide(color: Color(0xFFEF5350)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.call_end, size: 18),
                    label: const Text('拒否'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    key: kIncomingCallAcceptKey,
                    onPressed: accepting ? null : onAccept,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2E7D32),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: accepting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            call.kind.isVideo ? Icons.videocam : Icons.call,
                            size: 18,
                          ),
                    label: Text(call.isGroup ? '参加' : '応答'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
