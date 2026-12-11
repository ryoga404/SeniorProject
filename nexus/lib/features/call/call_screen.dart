import 'dart:async';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../auth/user_avatar.dart';
import 'call_center.dart';
import 'call_models.dart';

/// テスト用のキー
const Key kCallScreenKey = ValueKey('call_screen');
const Key kCallMicToggleKey = ValueKey('call_mic_toggle');
const Key kCallCameraToggleKey = ValueKey('call_camera_toggle');
const Key kCallCameraSwitchKey = ValueKey('call_camera_switch');
const Key kCallScreenShareToggleKey = ValueKey('call_screen_share_toggle');
const Key kCallEndButtonKey = ValueKey('call_end_button');
const Key kCallRetryButtonKey = ValueKey('call_retry_button');

Key callParticipantTileKey(String identity) =>
    ValueKey('call_participant_$identity');

/// 1対1・グループ共通の音声／ビデオ通話画面。
///
/// [CallCenter] の現在の通話と [CallMediaSession] を購読し、
/// 音声通話（カメラ初期 OFF）とビデオ通話（カメラ初期 ON）の両方を扱う。
class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.callCenter,
    this.icons,
    this.titleOverride,
  });

  final CallCenter callCenter;
  final UserIconCache? icons;
  final String? titleOverride;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _clockTimer;
  Duration _elapsed = Duration.zero;
  bool _popped = false;
  bool _hadRemoteParticipant = false;
  bool _autoHangupTriggered = false;

  @override
  void initState() {
    super.initState();
    widget.callCenter.addListener(_onCallCenterChanged);
    _updateElapsed();
    _clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateElapsed(),
    );
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    widget.callCenter.removeListener(_onCallCenterChanged);
    super.dispose();
  }

  void _updateElapsed() {
    final startedAt = widget.callCenter.currentCall?.startedAt;
    if (startedAt == null || !mounted) return;
    final diff = DateTime.now().difference(startedAt);
    setState(() {
      _elapsed = diff.isNegative ? Duration.zero : diff;
    });
  }

  void _onCallCenterChanged() {
    if (!mounted || _popped) return;
    if (!widget.callCenter.isInCall) {
      _popped = true;
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  Future<void> _hangUp() async {
    if (_popped) return;
    _popped = true;
    await widget.callCenter.leaveCurrentCall();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  String _formatElapsed(Duration d) {
    final totalSecs = d.inSeconds;
    final hours = totalSecs ~/ 3600;
    final mins = (totalSecs % 3600) ~/ 60;
    final secs = totalSecs % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:${two(mins)}:${two(secs)}';
    return '${two(mins)}:${two(secs)}';
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.callCenter.currentCall;
    final media = widget.callCenter.currentMedia;
    if (call == null || media == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF11131A),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final title = (widget.titleOverride?.trim().isNotEmpty ?? false)
        ? widget.titleOverride!.trim()
        : call.displayTitle;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_hangUp());
        }
      },
      child: Scaffold(
        key: kCallScreenKey,
        backgroundColor: const Color(0xFF11131A),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: media,
            builder: (context, _) {
              final participants = media.participants;
              final count = participants.isNotEmpty
                  ? participants.length
                  : call.participantIds.length;
              return Column(
                children: [
                  _buildTopBar(call, title, count),
                  if (media.errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Material(
                        color: const Color(0xFF3A2424),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                color: Color(0xFFFFB74D),
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  media.errorMessage!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: _buildStage(call, media, participants),
                    ),
                  ),
                  _buildControls(media),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(ActiveCallInfo call, String title, int participantCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  call.kind.isVideo ? Icons.videocam : Icons.call,
                  size: 15,
                  color: const Color(0xFF81C784),
                ),
                const SizedBox(width: 6),
                Text(
                  _formatElapsed(_elapsed),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  call.isGroup ? 'グループ${call.kind.label}' : call.kind.label,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.people_outline, size: 15, color: Colors.white70),
                const SizedBox(width: 4),
                Text(
                  '$participantCount人',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStage(
    ActiveCallInfo call,
    CallMediaSession media,
    List<CallParticipantView> participants,
  ) {
    // 接続中（通常接続または TURN リレーフォールバック中）
    if (media.isConnecting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 56,
              height: 56,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Color(0xFF7986CB),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              media.statusMessage ?? '通話サーバーへ接続しています…',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    // 接続に失敗した場合は画面上で再接続または終了できるようにする
    if (!media.isConnected && media.errorMessage != null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.wifi_off_rounded,
                size: 52,
                color: Color(0xFFEF9A9A),
              ),
              const SizedBox(height: 16),
              Text(
                media.errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                key: kCallRetryButtonKey,
                onPressed: widget.callCenter.retryCurrentCallConnection,
                icon: const Icon(Icons.refresh),
                label: const Text('再接続する'),
              ),
            ],
          ),
        ),
      );
    }

    // 画面共有中の参加者がいれば最優先で大きく表示
    CallParticipantView? sharer;
    for (final p in participants) {
      if (p.isScreenShareEnabled) {
        sharer = p;
        break;
      }
    }
    if (sharer != null) {
      return Column(
        children: [
          Expanded(
            flex: 3,
            child: _ParticipantTile(
              participant: sharer,
              icons: widget.icons,
              showScreenShare: true,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 120,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: participants.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => SizedBox(
                width: 150,
                child: _ParticipantTile(
                  key: callParticipantTileKey(participants[i].identity),
                  participant: participants[i],
                  icons: widget.icons,
                  compact: true,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final locals = participants.where((p) => p.isLocal).toList();
    final remotes = participants.where((p) => !p.isLocal).toList();

    if (remotes.isNotEmpty) {
      _hadRemoteParticipant = true;
    }

    // 1対1通話で相手が一度参加した後に退出した場合、WebSocket 通知を待たずに自動終了する
    if (!call.isGroup && _hadRemoteParticipant && remotes.isEmpty) {
      if (!_autoHangupTriggered) {
        _autoHangupTriggered = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_hangUp());
        });
      }
      return const Center(
        child: Text(
          '相手が通話を終了しました',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    // 相手がまだ参加していない待機状態
    if (remotes.isEmpty) {
      final local = locals.isNotEmpty ? locals.first : null;
      final waitingLabel = call.isGroup
          ? (_hadRemoteParticipant
              ? '他の参加者が退出しました（参加待ち）'
              : 'メンバーの参加を待っています…')
          : '相手を呼び出しています…';
      return Stack(
        children: [
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 56,
                  height: 56,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: Color(0xFF7986CB),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  waitingLabel,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (local != null && local.isVideoEnabled)
            Positioned(
              right: 8,
              bottom: 8,
              width: 132,
              height: 176,
              child: _ParticipantTile(
                key: callParticipantTileKey(local.identity),
                participant: local,
                icons: widget.icons,
                compact: true,
              ),
            ),
        ],
      );
    }

    // 1対1（相手1人 + 自分）
    if (remotes.length == 1 && !call.isGroup) {
      final remote = remotes.first;
      final local = locals.isNotEmpty ? locals.first : null;
      return Stack(
        children: [
          Positioned.fill(
            child: _ParticipantTile(
              key: callParticipantTileKey(remote.identity),
              participant: remote,
              icons: widget.icons,
            ),
          ),
          if (local != null)
            Positioned(
              right: 10,
              bottom: 10,
              width: 128,
              height: 172,
              child: _ParticipantTile(
                key: callParticipantTileKey(local.identity),
                participant: local,
                icons: widget.icons,
                compact: true,
              ),
            ),
        ],
      );
    }

    // グループ通話（適応グリッド）
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth >= 900
            ? (participants.length <= 4 ? 2 : 3)
            : (constraints.maxWidth >= 560 ? 2 : (participants.length <= 2 ? 1 : 2));
        final aspectRatio = constraints.maxWidth >= 600 ? 16 / 10 : 4 / 5;
        return GridView.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: aspectRatio,
          ),
          itemCount: participants.length,
          itemBuilder: (_, index) {
            final p = participants[index];
            return _ParticipantTile(
              key: callParticipantTileKey(p.identity),
              participant: p,
              icons: widget.icons,
            );
          },
        );
      },
    );
  }

  Widget _buildControls(CallMediaSession media) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D27),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: [
          _ControlButton(
            key: kCallMicToggleKey,
            icon: media.isMicrophoneEnabled ? Icons.mic : Icons.mic_off,
            label: media.isMicrophoneEnabled ? 'マイク' : 'ミュート',
            active: media.isMicrophoneEnabled,
            onPressed: media.toggleMicrophone,
          ),
          _ControlButton(
            key: kCallCameraToggleKey,
            icon: media.isCameraEnabled ? Icons.videocam : Icons.videocam_off,
            label: media.isCameraEnabled ? 'カメラON' : 'カメラOFF',
            active: media.isCameraEnabled,
            onPressed: media.toggleCamera,
          ),
          if (media.canSwitchCamera)
            _ControlButton(
              key: kCallCameraSwitchKey,
              icon: Icons.cameraswitch_outlined,
              label: '切替',
              active: true,
              onPressed: media.switchCamera,
            ),
          if (media.canShareScreen)
            _ControlButton(
              key: kCallScreenShareToggleKey,
              icon: media.isScreenShareEnabled
                  ? Icons.stop_screen_share
                  : Icons.screen_share_outlined,
              label: media.isScreenShareEnabled ? '共有停止' : '画面共有',
              active: media.isScreenShareEnabled,
              highlight: media.isScreenShareEnabled,
              onPressed: media.toggleScreenShare,
            ),
          _ControlButton(
            key: kCallEndButtonKey,
            icon: Icons.call_end,
            label: '終了',
            active: true,
            danger: true,
            onPressed: _hangUp,
          ),
        ],
      ),
    );
  }
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({
    super.key,
    required this.participant,
    this.icons,
    this.compact = false,
    this.showScreenShare = false,
  });

  final CallParticipantView participant;
  final UserIconCache? icons;
  final bool compact;
  final bool showScreenShare;

  @override
  Widget build(BuildContext context) {
    final track = showScreenShare
        ? participant.screenShareTrack
        : (participant.isVideoEnabled ? participant.videoTrack : null);
    final borderColor = participant.isSpeaking
        ? const Color(0xFF66BB6A)
        : Colors.white.withValues(alpha: 0.12);

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E2230),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor,
          width: participant.isSpeaking ? 2.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (track is lk.VideoTrack)
            lk.VideoTrackRenderer(
              track,
              fit: showScreenShare
                  ? lk.VideoViewFit.contain
                  : lk.VideoViewFit.cover,
              mirrorMode: participant.isLocal && !showScreenShare
                  ? lk.VideoViewMirrorMode.mirror
                  : lk.VideoViewMirrorMode.off,
            )
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(
                    userId: participant.identity,
                    name: participant.displayName,
                    cache: icons,
                    radius: compact ? 24 : 38,
                  ),
                  if (showScreenShare || participant.isVideoEnabled) ...[
                    const SizedBox(height: 8),
                    Text(
                      showScreenShare ? '画面共有中' : 'カメラON',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!participant.isAudioEnabled) ...[
                          const Icon(
                            Icons.mic_off,
                            size: 13,
                            color: Color(0xFFEF9A9A),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            participant.isLocal
                                ? '${participant.displayName}（自分）'
                                : participant.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onPressed,
    this.danger = false,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool danger;
  final bool highlight;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final bgColor = danger
        ? const Color(0xFFD32F2F)
        : highlight
        ? const Color(0xFF3949AB)
        : active
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.06);
    final fgColor = danger
        ? Colors.white
        : active || highlight
        ? Colors.white
        : const Color(0xFFEF9A9A);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: bgColor,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 52,
              height: 52,
              child: Icon(icon, color: fgColor, size: 24),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
