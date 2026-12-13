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
const Key kCallSpeakerToggleKey = ValueKey('call_speaker_toggle');
const Key kCallScreenShareToggleKey = ValueKey('call_screen_share_toggle');
const Key kCallEndButtonKey = ValueKey('call_end_button');
const Key kCallRetryButtonKey = ValueKey('call_retry_button');
const Key kCallQualityBadgeKey = ValueKey('call_quality_badge');
const Key kCallDiagnosticsDialogKey = ValueKey('call_diagnostics_dialog');
const Key kCallLowBandwidthToggleKey = ValueKey('call_low_bandwidth_toggle');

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
  static const Duration _peerDisconnectGrace = Duration(milliseconds: 2500);

  bool _popped = false;
  bool _ending = false;
  bool _hadRemoteParticipant = false;
  Timer? _disconnectGraceTimer;

  @override
  void initState() {
    super.initState();
    widget.callCenter.registerCallScreen(this);
    widget.callCenter.addListener(_onCallCenterChanged);
    if (!widget.callCenter.isInCall) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _popped || widget.callCenter.isInCall) return;
        _popped = true;
        widget.callCenter.unregisterCallScreen(this);
        Navigator.of(context).pop();
      });
    }
  }

  @override
  void dispose() {
    _disconnectGraceTimer?.cancel();
    widget.callCenter.removeListener(_onCallCenterChanged);
    widget.callCenter.unregisterCallScreen(this);
    super.dispose();
  }

  void _onCallCenterChanged() {
    if (!mounted || _popped) return;
    if (!widget.callCenter.isInCall) {
      _popped = true;
      widget.callCenter.unregisterCallScreen(this);
      Navigator.of(context).pop();
    } else {
      _syncDisconnectGraceTimer();
      setState(() {});
    }
  }

  void _syncDisconnectGraceTimer() {
    final disconnectedAt = widget.callCenter.peerDisconnectedAt;
    if (disconnectedAt == null) {
      _disconnectGraceTimer?.cancel();
      _disconnectGraceTimer = null;
      return;
    }
    final remaining =
        _peerDisconnectGrace - DateTime.now().difference(disconnectedAt);
    if (remaining <= Duration.zero) {
      _disconnectGraceTimer?.cancel();
      _disconnectGraceTimer = null;
      return;
    }
    _disconnectGraceTimer ??= Timer(remaining, () {
      _disconnectGraceTimer = null;
      if (mounted) setState(() {});
    });
  }

  Future<void> _hangUp() async {
    if (_popped || _ending) return;
    setState(() => _ending = true);
    _popped = true;
    widget.callCenter.unregisterCallScreen(this);
    await widget.callCenter.leaveCurrentCall();
    if (mounted) {
      Navigator.of(context).pop();
    }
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
                  _buildTopBar(call, media, title, count),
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
                  _buildControls(media, participants),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Color _qualityColor(CallConnectionQuality q) => switch (q) {
    CallConnectionQuality.excellent => const Color(0xFF66BB6A),
    CallConnectionQuality.good => const Color(0xFFFFCA28),
    CallConnectionQuality.poor => const Color(0xFFEF5350),
    CallConnectionQuality.unknown => Colors.white60,
  };

  void _showDiagnostics(CallMediaSession media) {
    showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: media,
        builder: (_, _) {
          final m = media.metrics;
          String ms(int? v) => v == null ? '計測中' : '$v ms';
          String kbps(int? v) => v == null ? '計測中' : '$v kbps';
          return AlertDialog(
            key: kCallDiagnosticsDialogKey,
            backgroundColor: const Color(0xFF1D2230),
            titleTextStyle: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
            contentTextStyle: const TextStyle(
              color: Colors.white70,
              fontSize: 13.5,
              height: 1.5,
            ),
            title: const Row(
              children: [
                Icon(Icons.network_check, color: Color(0xFF81C784), size: 20),
                SizedBox(width: 8),
                Text('通話の通信診断'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DiagRow(label: '接続品質', value: m.quality.label),
                _DiagRow(label: '通信経路', value: m.route.detailLabel),
                _DiagRow(
                  label: '接続モード',
                  value: m.singlePeerConnection ? 'Single PC (v1)' : 'Dual PC',
                ),
                const Divider(color: Colors.white12, height: 18),
                _DiagRow(label: '音声バッファ遅延', value: ms(m.audioJitterBufferMs)),
                _DiagRow(label: '音声ジッター', value: ms(m.audioJitterMs)),
                _DiagRow(
                  label: '音声パケットロス',
                  value: m.audioPacketsLost == null
                      ? '計測中'
                      : '${m.audioPacketsLost} パケット',
                ),
                _DiagRow(label: '音声受信速度', value: kbps(m.audioKbps)),
                _DiagRow(
                  label: '省データモード',
                  value: media.isLowBandwidthMode ? 'ON (180p)' : 'OFF (360p)',
                ),
                if (m.videoResolution != null ||
                    m.videoFps != null ||
                    m.localVideoResolution != null ||
                    m.localVideoFps != null) ...[
                  const Divider(color: Colors.white12, height: 18),
                  if (m.videoResolution != null || m.videoFps != null) ...[
                    _DiagRow(
                      label: '受信映像解像度 / FPS',
                      value:
                          '${m.videoResolution ?? '-'} / ${m.videoFps ?? '-'} fps',
                    ),
                    _DiagRow(label: '映像受信速度', value: kbps(m.videoKbps)),
                  ],
                  if (m.localVideoResolution != null ||
                      m.localVideoFps != null)
                    _DiagRow(
                      label: '送信映像解像度 / FPS',
                      value:
                          '${m.localVideoResolution ?? '-'} / ${m.localVideoFps ?? '-'} fps',
                    ),
                ],
                if (m.route == CallTransportRoute.turn) ...[
                  const SizedBox(height: 10),
                  const Text(
                    '※ 回線の制限により迂回ルートで接続しています。Wi-Fi へ切り替えると遅延が減る場合があります。',
                    style: TextStyle(color: Color(0xFFFFCC80), fontSize: 12),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('閉じる'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopBar(
    ActiveCallInfo call,
    CallMediaSession media,
    String title,
    int participantCount,
  ) {
    final m = media.metrics;
    final qColor = _qualityColor(m.quality);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          _CallElapsedBadge(
            startedAt: call.isGroup
                ? call.startedAt
                : widget.callCenter.peerConnectedAt,
            isVideo: call.kind.isVideo,
          ),
          const SizedBox(width: 10),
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
          InkWell(
            key: kCallQualityBadgeKey,
            borderRadius: BorderRadius.circular(20),
            onTap: () => _showDiagnostics(media),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.signal_cellular_alt, size: 15, color: qColor),
                  const SizedBox(width: 4),
                  Text(
                    m.audioJitterBufferMs != null
                        ? '${m.route.shortLabel} ${m.audioJitterBufferMs}ms'
                        : m.route.shortLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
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
    // 自分が終了ボタンを押した直後は「相手の接続を待っています」を出さずに終了表示にする
    if (_ending) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Color(0xFF7986CB),
              ),
            ),
            SizedBox(height: 18),
            Text(
              '通話を終了しています…',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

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

    // 相手がまだ参加していない、または回線切替・TURNフォールバック等で一時的に再接続中の状態
    // （相手が実際に終了ボタンを押した場合はサーバーからの call.ended で即座に画面が閉じる）
    if (remotes.isEmpty) {
      final local = locals.isNotEmpty ? locals.first : null;
      final disconnectedAt = widget.callCenter.peerDisconnectedAt;
      final inDisconnectGrace =
          !call.isGroup &&
          _hadRemoteParticipant &&
          (disconnectedAt == null ||
              DateTime.now().difference(disconnectedAt) < _peerDisconnectGrace);
      final waitingLabel = call.isGroup
          ? (_hadRemoteParticipant
              ? '他の参加者が退出しました（参加待ち）'
              : 'メンバーの参加を待っています…')
          : (_hadRemoteParticipant
              ? (inDisconnectGrace ? '通話終了を確認しています…' : '相手の再接続を待っています…')
              : '相手を呼び出しています…');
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

  Widget _buildControls(
    CallMediaSession media,
    List<CallParticipantView> participants,
  ) {
    final hasActiveVideo =
        media.isCameraEnabled ||
        media.isScreenShareEnabled ||
        participants.any((p) => p.isVideoEnabled || p.isScreenShareEnabled);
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
          if (media.canSwitchSpeaker)
            _ControlButton(
              key: kCallSpeakerToggleKey,
              icon: media.isSpeakerOn ? Icons.volume_up : Icons.hearing,
              label: media.isSpeakerOn ? 'スピーカー' : '受話口',
              active: media.isSpeakerOn,
              highlight: media.isSpeakerOn,
              onPressed: media.toggleSpeaker,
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
          if (hasActiveVideo)
            _ControlButton(
              key: kCallLowBandwidthToggleKey,
              icon: media.isLowBandwidthMode
                  ? Icons.speed
                  : Icons.data_saver_on_outlined,
              label: media.isLowBandwidthMode ? '省データON' : '省データ',
              active: media.isLowBandwidthMode,
              highlight: media.isLowBandwidthMode,
              onPressed: media.toggleLowBandwidthMode,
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

/// 経過時間だけ毎秒更新する独立ウィジェット（映像レンダラの再描画を避けてカクつきを防ぐ）。
class _CallElapsedBadge extends StatefulWidget {
  const _CallElapsedBadge({
    required this.startedAt,
    required this.isVideo,
  });

  /// 経過時間の起点。1対1通話で相手が未接続の間は null（「呼び出し中」表示）。
  final DateTime? startedAt;
  final bool isVideo;

  @override
  State<_CallElapsedBadge> createState() => _CallElapsedBadgeState();
}

class _CallElapsedBadgeState extends State<_CallElapsedBadge> {
  Timer? _timer;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _CallElapsedBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (widget.startedAt == null) {
      _elapsed = Duration.zero;
      return;
    }
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tick() {
    if (!mounted) return;
    final start = widget.startedAt;
    if (start == null) return;
    final diff = DateTime.now().difference(start);
    setState(() {
      _elapsed = diff.isNegative ? Duration.zero : diff;
    });
  }

  String _format(Duration d) {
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            widget.isVideo ? Icons.videocam : Icons.call,
            size: 15,
            color: const Color(0xFF81C784),
          ),
          const SizedBox(width: 6),
          Text(
            widget.startedAt == null ? '呼び出し中' : _format(_elapsed),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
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

    return RepaintBoundary(
      child: Container(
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
                key: ValueKey(
                  'lk_video_${track.sid ?? participant.identity}_${showScreenShare ? 'screen' : 'cam'}',
                ),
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
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: Colors.white60, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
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
