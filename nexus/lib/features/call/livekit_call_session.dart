import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'call_center.dart';
import 'call_models.dart';

/// LiveKit Cloud へ接続して音声・ビデオ・画面共有を行う本番用 [CallMediaSession]。
class LiveKitCallSession extends CallMediaSession {
  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _listener;
  bool _isConnected = false;
  bool _isConnecting = false;
  bool _isSpeakerOn = true;
  bool _disposed = false;
  lk.CameraPosition _cameraPosition = lk.CameraPosition.front;
  String? _statusMessage;
  String? _errorMessage;
  String _localIdentity = '';
  String _localDisplayName = '';
  bool _cancelRequested = false;

  @override
  bool get isConnected => _isConnected;

  @override
  bool get isConnecting => _isConnecting;

  @override
  bool get isMicrophoneEnabled =>
      _room?.localParticipant?.isMicrophoneEnabled() ?? false;

  @override
  bool get isCameraEnabled =>
      _room?.localParticipant?.isCameraEnabled() ?? false;

  @override
  bool get isScreenShareEnabled =>
      _room?.localParticipant?.isScreenShareEnabled() ?? false;

  @override
  bool get isSpeakerOn => _isSpeakerOn;

  @override
  bool get canSwitchCamera =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android) &&
      isCameraEnabled;

  @override
  bool get canShareScreen =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  String? get statusMessage => _statusMessage;

  @override
  String? get errorMessage => _errorMessage;

  @override
  List<CallParticipantView> get participants {
    final room = _room;
    if (room == null) return const [];
    final list = <CallParticipantView>[];
    final local = room.localParticipant;
    if (local != null) {
      list.add(_toView(local, isLocal: true));
    }
    final remotes = room.remoteParticipants.values.toList()
      ..sort((a, b) => a.identity.compareTo(b.identity));
    for (final remote in remotes) {
      list.add(_toView(remote, isLocal: false));
    }
    return list;
  }

  CallParticipantView _toView(
    lk.Participant participant, {
    required bool isLocal,
  }) {
    lk.VideoTrack? camTrack;
    lk.VideoTrack? screenTrack;
    for (final pub in participant.videoTrackPublications) {
      final track = pub.track;
      if (track is! lk.VideoTrack) continue;
      if (pub.source == lk.TrackSource.screenShareVideo) {
        if (!pub.muted) screenTrack = track;
      } else {
        if (!pub.muted) camTrack = track;
      }
    }
    final fallbackName = isLocal
        ? (_localDisplayName.isNotEmpty ? _localDisplayName : _localIdentity)
        : participant.identity;
    return CallParticipantView(
      identity: participant.identity.isNotEmpty
          ? participant.identity
          : _localIdentity,
      displayName: participant.name.isNotEmpty ? participant.name : fallbackName,
      isLocal: isLocal,
      isAudioEnabled: participant.isMicrophoneEnabled(),
      isVideoEnabled: camTrack != null && participant.isCameraEnabled(),
      isScreenShareEnabled: screenTrack != null,
      isSpeaking: participant.isSpeaking,
      videoTrack: camTrack,
      screenShareTrack: screenTrack,
    );
  }

  lk.Room _createRoom() {
    return lk.Room(
      roomOptions: const lk.RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: lk.CameraCaptureOptions(
          params: lk.VideoParametersPresets.h540_169,
        ),
        defaultVideoPublishOptions: lk.VideoPublishOptions(
          simulcast: true,
        ),
      ),
    );
  }

  Future<void> _disposeCurrentRoom() async {
    final listener = _listener;
    _listener = null;
    if (listener != null) {
      await listener.dispose();
    }
    final room = _room;
    _room = null;
    if (room != null) {
      room.removeListener(_onRoomChanged);
      try {
        await room.disconnect();
      } catch (_) {}
      try {
        await room.dispose();
      } catch (_) {}
    }
  }

  Future<void> _connectOnce({
    required String url,
    required String token,
    required lk.RTCIceTransportPolicy icePolicy,
    required Duration timeout,
  }) async {
    await _disposeCurrentRoom();
    if (_disposed || _cancelRequested) return;

    final room = _createRoom();
    _room = room;
    room.addListener(_onRoomChanged);
    _listener = room.createListener()
      ..on<lk.RoomDisconnectedEvent>((_) {
        _isConnected = false;
        _notify();
      })
      ..on<lk.ActiveSpeakersChangedEvent>((_) => _notify())
      ..on<lk.ParticipantConnectedEvent>((_) => _notify())
      ..on<lk.ParticipantDisconnectedEvent>((_) => _notify())
      ..on<lk.TrackSubscribedEvent>((_) => _notify())
      ..on<lk.TrackUnsubscribedEvent>((_) => _notify())
      ..on<lk.TrackMutedEvent>((_) => _notify())
      ..on<lk.TrackUnmutedEvent>((_) => _notify())
      ..on<lk.LocalTrackPublishedEvent>((_) => _notify())
      ..on<lk.LocalTrackUnpublishedEvent>((_) => _notify());

    await room.connect(
      url,
      token,
      connectOptions: lk.ConnectOptions(
        rtcConfiguration: lk.RTCConfiguration(iceTransportPolicy: icePolicy),
        timeouts: lk.Timeouts(
          connection: timeout,
          debounce: const Duration(milliseconds: 20),
          publish: timeout,
          subscribe: timeout,
          peerConnection: timeout,
          iceRestart: timeout,
        ),
      ),
    );
  }

  @override
  Future<void> connect({
    required String url,
    required String token,
    required CallKind initialKind,
    required String localIdentity,
    required String localDisplayName,
  }) async {
    _localIdentity = localIdentity;
    _localDisplayName = localDisplayName;
    _cancelRequested = false;
    _isConnecting = true;
    _isConnected = false;
    _statusMessage = '通話サーバーへ接続しています…';
    _errorMessage = null;
    _notify();

    try {
      try {
        // 1回目: 通常接続（UDP 含む全候補・12秒）
        await _connectOnce(
          url: url,
          token: token,
          icePolicy: lk.RTCIceTransportPolicy.all,
          timeout: const Duration(seconds: 12),
        );
      } on lk.MediaConnectException catch (e) {
        if (_disposed || _cancelRequested) return;
        // 4G キャリア NAT やファイアウォールで UDP が遮断された場合は TURN リレー（TCP 443）へ自動フォールバック
        debugPrint('[LiveKit] 通常ICEタイムアウト、TURNリレーで再試行: $e');
        _statusMessage = '中継サーバー経由で接続しています…';
        _notify();
        await _connectOnce(
          url: url,
          token: token,
          icePolicy: lk.RTCIceTransportPolicy.relay,
          timeout: const Duration(seconds: 18),
        );
      }

      if (_disposed || _cancelRequested) {
        await _disposeCurrentRoom();
        return;
      }

      final room = _room;
      if (room == null) return;

      _isConnected = true;
      _isConnecting = false;
      _statusMessage = null;

      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.android)) {
        try {
          await lk.AudioManager.instance
              .setSpeakerOutputPreferred(initialKind.isVideo);
          _isSpeakerOn = initialKind.isVideo;
        } catch (_) {}
      }

      // マイクは常に有効化を試みる（拒否されても聴取は継続できる）
      try {
        await room.localParticipant?.setMicrophoneEnabled(true);
      } catch (e) {
        _errorMessage = 'マイクの使用が許可されていません（音声の受信のみ行います）';
        debugPrint('[LiveKit] マイク有効化失敗: $e');
      }

      if (initialKind.isVideo) {
        try {
          await room.localParticipant?.setCameraEnabled(
            true,
            cameraCaptureOptions: lk.CameraCaptureOptions(
              cameraPosition: _cameraPosition,
              params: lk.VideoParametersPresets.h540_169,
            ),
          );
        } catch (e) {
          _errorMessage = 'カメラの使用が許可されていません（音声通話として続行します）';
          debugPrint('[LiveKit] カメラ有効化失敗: $e');
        }
      }
      _notify();
    } catch (e) {
      await _disposeCurrentRoom();
      _isConnecting = false;
      _isConnected = false;
      _statusMessage = null;
      _errorMessage =
          '通話サーバーへ接続できませんでした（回線の制限や電波状況を確認して再接続をお試しください）';
      _notify();
      throw CallException('通話サーバーへの接続に失敗しました: $e');
    }
  }

  void _onRoomChanged() => _notify();

  @override
  Future<void> toggleMicrophone() async {
    final local = _room?.localParticipant;
    if (local == null) return;
    try {
      await local.setMicrophoneEnabled(!local.isMicrophoneEnabled());
      _errorMessage = null;
    } catch (_) {
      _errorMessage = 'マイクの切り替えに失敗しました（端末の権限を確認してください）';
    }
    _notify();
  }

  @override
  Future<void> toggleCamera() async {
    final local = _room?.localParticipant;
    if (local == null) return;
    final enable = !local.isCameraEnabled();
    try {
      await local.setCameraEnabled(
        enable,
        cameraCaptureOptions: enable
            ? lk.CameraCaptureOptions(
                cameraPosition: _cameraPosition,
                params: lk.VideoParametersPresets.h540_169,
              )
            : null,
      );
      _errorMessage = null;
    } catch (_) {
      _errorMessage = 'カメラの切り替えに失敗しました（端末の権限を確認してください）';
    }
    _notify();
  }

  @override
  Future<void> switchCamera() async {
    final local = _room?.localParticipant;
    if (local == null || !local.isCameraEnabled()) return;
    _cameraPosition = _cameraPosition == lk.CameraPosition.front
        ? lk.CameraPosition.back
        : lk.CameraPosition.front;
    try {
      await local.setCameraEnabled(
        true,
        cameraCaptureOptions: lk.CameraCaptureOptions(
          cameraPosition: _cameraPosition,
          params: lk.VideoParametersPresets.h540_169,
        ),
      );
    } catch (_) {}
    _notify();
  }

  @override
  Future<void> toggleScreenShare() async {
    final local = _room?.localParticipant;
    if (local == null || !canShareScreen) return;
    try {
      await local.setScreenShareEnabled(!local.isScreenShareEnabled());
      _errorMessage = null;
    } catch (_) {
      _errorMessage = '画面共有を開始できませんでした';
    }
    _notify();
  }

  @override
  Future<void> toggleSpeaker() async {
    if (kIsWeb) return;
    final next = !_isSpeakerOn;
    try {
      await lk.AudioManager.instance.setSpeakerOutputPreferred(next);
      _isSpeakerOn = next;
    } catch (_) {}
    _notify();
  }

  @override
  Future<void> disconnect() async {
    _cancelRequested = true;
    _isConnected = false;
    _isConnecting = false;
    _statusMessage = null;
    await _disposeCurrentRoom();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(disconnect());
    super.dispose();
  }
}
