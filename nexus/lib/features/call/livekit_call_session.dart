import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'call_center.dart';
import 'call_models.dart';
import 'webrtc_jitter_hint.dart';

/// 前回と今回の `bytesReceived` / `timestamp` の差分から受信速度（kbps）を算出する。
///
/// WebRTC の `StatsReport.timestamp` は Web ではミリ秒、Android/iOS 等ネイティブでは
/// マイクロ秒で返るため、[isWeb] に応じて経過秒数を正しく換算する。
@visibleForTesting
int? computeBitrateKbps({
  required num bytesNow,
  required num bytesPrev,
  required num timestampNow,
  required num timestampPrev,
  required bool isWeb,
  int maxKbps = 99999,
}) {
  final deltaBytes = bytesNow - bytesPrev;
  final deltaTs = timestampNow - timestampPrev;
  if (deltaBytes < 0 || deltaTs <= 0) return null;
  final dtSec = isWeb ? deltaTs / 1000.0 : deltaTs / 1000000.0;
  if (dtSec <= 0) return null;
  return ((deltaBytes * 8) / dtSec / 1000).round().clamp(0, maxKbps);
}

num? _parseStatNum(Object? value) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value);
  return null;
}

/// LiveKit Cloud へ接続して音声・ビデオ・画面共有を行う本番用 [CallMediaSession]。
///
/// スマホ同士の音声遅延を抑えるため、以下を標準適用する：
/// - LiveKit v1 Single PeerConnection（ICE/TURN 確立を 2 本 → 1 本へ半減）
/// - 音声 24kbps Speech + Priority.high（1対1は dtx: false、TURN 時は red: false）
/// - Web 音声受信トラックへ `jitterBufferTarget = 50ms` ヒント適用
/// - 省データモード（180p/低画質受信）とリアルタイム通信診断統計の収集
class LiveKitCallSession extends CallMediaSession {
  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _listener;
  Timer? _statsTimer;
  bool _isConnected = false;
  bool _isConnecting = false;
  bool _isSpeakerOn = true;
  bool _speakerUserOverridden = false;
  bool _isLowBandwidthMode = false;
  bool _disposed = false;
  lk.CameraPosition _cameraPosition = lk.CameraPosition.front;
  String? _statusMessage;
  String? _errorMessage;
  String _localIdentity = '';
  String _localDisplayName = '';
  bool _isGroup = false;
  bool _cancelRequested = false;
  int _connectGeneration = 0;
  Set<String> _lastSpeakingIds = const {};

  bool _isAborted(int generation) =>
      _disposed || _cancelRequested || generation != _connectGeneration;

  CallConnectionMetrics _metrics = const CallConnectionMetrics();
  CallTransportRoute _route = CallTransportRoute.unknown;
  CallConnectionQuality _quality = CallConnectionQuality.unknown;

  // 前回統計値（デルタ計算用）
  num? _prevAudioJbDelay;
  num? _prevAudioJbEmitted;
  num? _prevAudioBytes;
  num? _prevAudioTs;
  num? _prevVideoBytes;
  num? _prevVideoTs;

  // 多くの Android 端末カメラは 640x360 非対応で 640x480(4:3) にフォールバックするため、
  // ほぼ全機種で 16:9 ネイティブ対応の 1280x720 でキャプチャし、
  // エンコーダの scaleResolutionDownBy で通常 360p(2.0x) / 省データ 180p(4.0x) へ統一する。
  static const _kCaptureParams = lk.VideoParametersPresets.h720_169;

  lk.VideoParameters get _activeCaptureParams => _kCaptureParams;

  lk.VideoQuality get _targetRemoteQuality =>
      _isLowBandwidthMode ? lk.VideoQuality.LOW : lk.VideoQuality.MEDIUM;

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
  bool get isLowBandwidthMode => _isLowBandwidthMode;

  @override
  CallConnectionMetrics get metrics => _metrics;

  @override
  bool get canSwitchCamera =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android) &&
      isCameraEnabled;

  @override
  bool get canSwitchSpeaker =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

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

  lk.Room _createRoom({required bool isGroup, required bool forceRelay}) {
    return lk.Room(
      roomOptions: lk.RoomOptions(
        // 1対1時は adaptiveStream を切り、Flutter Web での不要な解像度再交渉・一時停止を防ぐ
        adaptiveStream: isGroup,
        dynacast: true,
        defaultAudioCaptureOptions: const lk.AudioCaptureOptions(
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
        ),
        defaultAudioPublishOptions: lk.AudioPublishOptions(
          encoding: const lk.AudioEncoding(
            maxBitrate: 24000,
            bitratePriority: lk.Priority.high,
          ),
          // 1対1通話では DTX を無効化して 4G NAT ピンホールと音声バッファを安定維持
          dtx: isGroup,
          // TURN (TCP) 経由時は RED の冗長フレームによる余分なバッファ遅延を避ける
          red: !forceRelay,
        ),
        defaultCameraCaptureOptions: lk.CameraCaptureOptions(
          params: _activeCaptureParams,
        ),
        defaultVideoPublishOptions: lk.VideoPublishOptions(
          videoCodec: 'vp8',
          // 1対1通話でも 180p/360p サイマルキャストを有効化し、受信側の省データ切替で即座に低画質層へ落とせるようにする
          simulcast: true,
          videoSimulcastLayers: const [
            lk.VideoParametersPresets.h180_169,
            lk.VideoParametersPresets.h360_169,
          ],
          backupVideoCodec: const lk.BackupVideoCodec(enabled: false),
          degradationPreference: lk.DegradationPreference.maintainFramerate,
        ),
      ),
    );
  }

  Future<void> _forceDisposeRoom(
    lk.Room room,
    lk.EventsListener<lk.RoomEvent>? listener,
  ) async {
    if (identical(_listener, listener)) {
      _listener = null;
    }
    if (listener != null) {
      try {
        await listener.dispose();
      } catch (_) {}
    }
    if (identical(_room, room)) {
      _room = null;
    }
    try {
      await room.disconnect();
    } catch (_) {}
    try {
      await room.dispose();
    } catch (_) {}
  }

  Future<void> _disposeCurrentRoom() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    final listener = _listener;
    _listener = null;
    final room = _room;
    _room = null;
    if (room != null) {
      await _forceDisposeRoom(room, listener);
    } else if (listener != null) {
      try {
        await listener.dispose();
      } catch (_) {}
    }
    _lastSpeakingIds = const {};
    _prevAudioJbDelay = null;
    _prevAudioJbEmitted = null;
    _prevAudioBytes = null;
    _prevAudioTs = null;
    _prevVideoBytes = null;
    _prevVideoTs = null;
  }

  CallConnectionQuality _mapQuality(lk.ConnectionQuality q) => switch (q) {
    lk.ConnectionQuality.excellent => CallConnectionQuality.excellent,
    lk.ConnectionQuality.good => CallConnectionQuality.good,
    lk.ConnectionQuality.poor || lk.ConnectionQuality.lost =>
      CallConnectionQuality.poor,
    lk.ConnectionQuality.unknown => CallConnectionQuality.unknown,
  };

  Future<void> _connectOnce({
    required String url,
    required String token,
    required lk.RTCIceTransportPolicy icePolicy,
    required Duration timeout,
    required int generation,
  }) async {
    await _disposeCurrentRoom();
    if (_isAborted(generation)) return;

    final forceRelay = icePolicy == lk.RTCIceTransportPolicy.relay;
    final room = _createRoom(isGroup: _isGroup, forceRelay: forceRelay);
    final listener = room.createListener()
      ..on<lk.RoomDisconnectedEvent>((_) {
        if (!identical(_room, room)) return;
        _isConnected = false;
        _isConnecting = false;
        _statsTimer?.cancel();
        _notify();
      })
      ..on<lk.ActiveSpeakersChangedEvent>((event) {
        if (!identical(_room, room)) return;
        final next = {for (final p in event.speakers) p.identity};
        if (setEquals(next, _lastSpeakingIds)) return;
        _lastSpeakingIds = next;
        _notify();
      })
      ..on<lk.ParticipantConnectionQualityUpdatedEvent>((event) {
        if (!identical(_room, room)) return;
        if (event.participant == room.localParticipant) {
          final nextQ = _mapQuality(event.connectionQuality);
          if (nextQ != _quality) {
            _quality = nextQ;
            _metrics = CallConnectionMetrics(
              quality: _quality,
              route: _route,
              singlePeerConnection: _metrics.singlePeerConnection,
              audioJitterBufferMs: _metrics.audioJitterBufferMs,
              audioJitterMs: _metrics.audioJitterMs,
              audioPacketsLost: _metrics.audioPacketsLost,
              audioKbps: _metrics.audioKbps,
              videoFps: _metrics.videoFps,
              videoResolution: _metrics.videoResolution,
              videoKbps: _metrics.videoKbps,
              localVideoFps: _metrics.localVideoFps,
              localVideoResolution: _metrics.localVideoResolution,
            );
            _notify();
          }
        }
      })
      ..on<lk.ParticipantConnectedEvent>((_) {
        if (identical(_room, room)) _notify();
      })
      ..on<lk.ParticipantDisconnectedEvent>((_) {
        if (identical(_room, room)) _notify();
      })
      ..on<lk.TrackSubscribedEvent>((event) {
        if (!identical(_room, room)) return;
        if (event.track is lk.RemoteAudioTrack) {
          applyAudioJitterBufferHint(event.track.receiver, targetMs: 50);
        } else if (event.track is lk.RemoteVideoTrack) {
          unawaited(event.publication.setVideoQuality(_targetRemoteQuality));
        }
        _notify();
      })
      ..on<lk.TrackUnsubscribedEvent>((_) {
        if (identical(_room, room)) _notify();
      })
      ..on<lk.TrackMutedEvent>((_) {
        if (identical(_room, room)) _notify();
      })
      ..on<lk.TrackUnmutedEvent>((_) {
        if (identical(_room, room)) _notify();
      })
      ..on<lk.LocalTrackPublishedEvent>((event) {
        if (!identical(_room, room)) return;
        if (event.publication.source == lk.TrackSource.camera) {
          unawaited(_applyLocalVideoEncodingCap());
        }
        _notify();
      })
      ..on<lk.LocalTrackUnpublishedEvent>((_) {
        if (identical(_room, room)) _notify();
      });

    _room = room;
    _listener = listener;

    try {
      await room.connect(
        url,
        token,
        connectOptions: lk.ConnectOptions(
          singlePeerConnection: true,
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
    } catch (_) {
      await _forceDisposeRoom(room, listener);
      rethrow;
    }

    // connect() の途中で disconnect() / 再接続が割り込んだ場合は、今繋がった room を即座に切断する
    if (_isAborted(generation) || !identical(_room, room)) {
      await _forceDisposeRoom(room, listener);
    }
  }

  void _startStatsPolling() {
    _statsTimer?.cancel();
    unawaited(_collectStats());
    _statsTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_collectStats());
    });
  }

  Future<void> _collectStats() async {
    final room = _room;
    if (room == null || !_isConnected || _disposed) return;

    int? audioJbMs = _metrics.audioJitterBufferMs;
    int? audioJitterMs = _metrics.audioJitterMs;
    int? audioLost = _metrics.audioPacketsLost;
    int? audioKbps = _metrics.audioKbps;
    int? videoFps;
    String? videoRes;
    int? videoKbps;
    bool hasActiveRemoteVideo = false;
    int? localVideoFps;
    String? localVideoRes;

    try {
      // ローカル送信映像統計（省データ切替時の送信解像度変化を確認できるようにする）
      final localCamPub = room.localParticipant?.getTrackPublicationBySource(
        lk.TrackSource.camera,
      );
      final localCamTrack = localCamPub?.track;
      if (localCamTrack is lk.LocalVideoTrack &&
          localCamPub != null &&
          !localCamPub.muted) {
        try {
          final senderReports = await localCamTrack.sender?.getStats();
          if (senderReports != null) {
            int maxPixels = 0;
            for (final r in senderReports) {
              if (r.type != 'outbound-rtp') continue;
              final vals = r.values;
              final w = _parseStatNum(vals['frameWidth']);
              final h = _parseStatNum(vals['frameHeight']);
              final fps = _parseStatNum(vals['framesPerSecond']);
              if (w != null && h != null && w > 0 && h > 0) {
                final pixels = w.toInt() * h.toInt();
                if (pixels >= maxPixels) {
                  maxPixels = pixels;
                  localVideoRes = '${w.toInt()}x${h.toInt()}';
                  if (fps != null) {
                    localVideoFps = fps.round();
                  }
                }
              }
            }
          }
        } catch (_) {}
      }
      for (final remote in room.remoteParticipants.values) {
        // 音声受信統計（ジッターバッファ遅延・ジッター・ロス・kbps）
        for (final pub in remote.audioTrackPublications) {
          final track = pub.track;
          if (track is! lk.RemoteAudioTrack) continue;
          final receiver = track.receiver;
          if (receiver == null) continue;
          final reports = await receiver.getStats();
          for (final r in reports) {
            if (r.type != 'inbound-rtp') continue;
            final vals = r.values;
            final jbDelay = _parseStatNum(vals['jitterBufferDelay']);
            final jbEmitted = _parseStatNum(vals['jitterBufferEmittedCount']);
            if (jbDelay != null && jbEmitted != null && jbEmitted > 0) {
              if (_prevAudioJbDelay != null &&
                  _prevAudioJbEmitted != null &&
                  jbEmitted > _prevAudioJbEmitted!) {
                final deltaD = jbDelay - _prevAudioJbDelay!;
                final deltaE = jbEmitted - _prevAudioJbEmitted!;
                if (deltaD >= 0 && deltaE > 0) {
                  audioJbMs = ((deltaD / deltaE) * 1000).round();
                }
              } else {
                audioJbMs = ((jbDelay / jbEmitted) * 1000).round();
              }
              _prevAudioJbDelay = jbDelay;
              _prevAudioJbEmitted = jbEmitted;
            }
            final jitter = _parseStatNum(vals['jitter']);
            if (jitter != null) {
              audioJitterMs = (jitter * 1000).round();
            }
            final lost = _parseStatNum(vals['packetsLost']);
            if (lost != null) {
              audioLost = lost.toInt();
            }
            final bytes = _parseStatNum(vals['bytesReceived']);
            if (bytes != null) {
              if (_prevAudioBytes != null && _prevAudioTs != null) {
                final computed = computeBitrateKbps(
                  bytesNow: bytes,
                  bytesPrev: _prevAudioBytes!,
                  timestampNow: r.timestamp,
                  timestampPrev: _prevAudioTs!,
                  isWeb: kIsWeb,
                  maxKbps: 9999,
                );
                if (computed != null) {
                  audioKbps = computed;
                }
              }
              _prevAudioBytes = bytes;
              _prevAudioTs = r.timestamp;
            }
          }
          break;
        }

        // 映像受信統計（FPS・解像度・kbps）
        for (final pub in remote.videoTrackPublications) {
          final track = pub.track;
          if (track is! lk.RemoteVideoTrack || pub.muted) continue;
          hasActiveRemoteVideo = true;
          final stats = await track.getReceiverStats();
          if (stats != null) {
            if (stats.framesPerSecond != null) {
              videoFps = stats.framesPerSecond!.round();
            }
            if (stats.frameWidth != null && stats.frameHeight != null) {
              videoRes = '${stats.frameWidth!.toInt()}x${stats.frameHeight!.toInt()}';
            }
            final bytes = stats.bytesReceived;
            if (bytes != null) {
              if (_prevVideoBytes != null && _prevVideoTs != null) {
                final computed = computeBitrateKbps(
                  bytesNow: bytes,
                  bytesPrev: _prevVideoBytes!,
                  timestampNow: stats.timestamp,
                  timestampPrev: _prevVideoTs!,
                  isWeb: kIsWeb,
                  maxKbps: 99999,
                );
                if (computed != null) {
                  videoKbps = computed;
                } else if (stats.timestamp == _prevVideoTs) {
                  videoKbps = _metrics.videoKbps;
                }
              }
              _prevVideoBytes = bytes;
              _prevVideoTs = stats.timestamp;
            }
          }
          break;
        }
      }

      if (!hasActiveRemoteVideo) {
        _prevVideoBytes = null;
        _prevVideoTs = null;
      }

      final localQuality = room.localParticipant != null
          ? _mapQuality(room.localParticipant!.connectionQuality)
          : _quality;
      if (localQuality != CallConnectionQuality.unknown) {
        _quality = localQuality;
      }

      _metrics = CallConnectionMetrics(
        quality: _quality,
        route: _route,
        singlePeerConnection: true,
        audioJitterBufferMs: audioJbMs,
        audioJitterMs: audioJitterMs,
        audioPacketsLost: audioLost,
        audioKbps: audioKbps,
        videoFps: videoFps,
        videoResolution: videoRes,
        videoKbps: videoKbps,
        localVideoFps: localVideoFps,
        localVideoResolution: localVideoRes,
      );
      _notify();
    } catch (e) {
      debugPrint('[LiveKit] 統計取得スキップ: $e');
    }
  }

  @override
  Future<void> connect({
    required String url,
    required String token,
    required CallKind initialKind,
    required String localIdentity,
    required String localDisplayName,
    bool isGroup = false,
  }) async {
    final generation = ++_connectGeneration;
    _localIdentity = localIdentity;
    _localDisplayName = localDisplayName;
    _isGroup = isGroup;
    _cancelRequested = false;
    _isConnecting = true;
    _isConnected = false;
    _speakerUserOverridden = false;
    if (canSwitchSpeaker) {
      _isSpeakerOn = initialKind.isVideo;
    }
    _route = CallTransportRoute.unknown;
    _quality = CallConnectionQuality.unknown;
    _metrics = const CallConnectionMetrics();
    _statusMessage = '通話サーバーへ接続しています…';
    _errorMessage = null;
    _notify();

    try {
      try {
        // 1回目: 通常接続（低遅延の直接 UDP を優先、8秒待機）
        await _connectOnce(
          url: url,
          token: token,
          icePolicy: lk.RTCIceTransportPolicy.all,
          timeout: const Duration(seconds: 8),
          generation: generation,
        );
        _route = CallTransportRoute.udp;
      } on lk.MediaConnectException catch (e) {
        if (_isAborted(generation)) {
          await _disposeCurrentRoom();
          return;
        }
        // 4G キャリア NAT やファイアウォールで UDP が遮断された場合のみ TURN リレーへフォールバック
        debugPrint('[LiveKit] 通常ICEタイムアウト、TURNリレーで再試行: $e');
        _statusMessage = '中継サーバー経由で接続しています…';
        _notify();
        await _connectOnce(
          url: url,
          token: token,
          icePolicy: lk.RTCIceTransportPolicy.relay,
          timeout: const Duration(seconds: 18),
          generation: generation,
        );
        _route = CallTransportRoute.turn;
      }

      if (_isAborted(generation)) {
        await _disposeCurrentRoom();
        return;
      }

      final room = _room;
      if (room == null) return;

      _isConnected = true;
      _isConnecting = false;
      _statusMessage = null;
      _metrics = CallConnectionMetrics(
        quality: _quality,
        route: _route,
        singlePeerConnection: true,
      );

      // すでにルームにいた相手音声・映像トラックへも設定を適用
      for (final remote in room.remoteParticipants.values) {
        for (final pub in remote.audioTrackPublications) {
          final track = pub.track;
          if (track is lk.RemoteAudioTrack) {
            applyAudioJitterBufferHint(track.receiver, targetMs: 50);
          }
        }
        for (final pub in remote.videoTrackPublications) {
          unawaited(pub.setVideoQuality(_targetRemoteQuality));
        }
      }

      if (canSwitchSpeaker) {
        final desiredSpeaker =
            _speakerUserOverridden ? _isSpeakerOn : initialKind.isVideo;
        try {
          await lk.AudioManager.instance
              .setSpeakerOutputPreferred(desiredSpeaker);
          _isSpeakerOn = desiredSpeaker;
        } catch (_) {}
        if (_isAborted(generation) || !identical(_room, room)) {
          await _forceDisposeRoom(room, null);
          return;
        }
      }

      // マイクは常に有効化を試みる（拒否されても聴取は継続できる）
      try {
        await room.localParticipant?.setMicrophoneEnabled(true);
      } catch (e) {
        if (!_isAborted(generation)) {
          _errorMessage = 'マイクの使用が許可されていません（音声の受信のみ行います）';
          debugPrint('[LiveKit] マイク有効化失敗: $e');
        }
      }
      if (_isAborted(generation) || !identical(_room, room)) {
        await _forceDisposeRoom(room, null);
        return;
      }

      if (initialKind.isVideo) {
        try {
          await room.localParticipant?.setCameraEnabled(
            true,
            cameraCaptureOptions: lk.CameraCaptureOptions(
              cameraPosition: _cameraPosition,
              params: _activeCaptureParams,
            ),
          );
          if (_isAborted(generation) || !identical(_room, room)) {
            await _forceDisposeRoom(room, null);
            return;
          }
          await _applyLocalVideoEncodingCap();
        } catch (e) {
          if (!_isAborted(generation)) {
            _errorMessage = 'カメラの使用が許可されていません（音声通話として続行します）';
            debugPrint('[LiveKit] カメラ有効化失敗: $e');
          }
        }
        if (_isAborted(generation) || !identical(_room, room)) {
          await _forceDisposeRoom(room, null);
          return;
        }
      }

      _startStatsPolling();
      _notify();
    } catch (e) {
      if (_isAborted(generation)) {
        await _disposeCurrentRoom();
        _isConnecting = false;
        _isConnected = false;
        _statusMessage = null;
        return;
      }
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
                params: _activeCaptureParams,
              )
            : null,
      );
      if (enable) {
        await _applyLocalVideoEncodingCap();
      }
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
    final pub = local.getTrackPublicationBySource(lk.TrackSource.camera);
    final track = pub?.track;
    if (track is! lk.LocalVideoTrack) return;

    final nextPosition = _cameraPosition == lk.CameraPosition.front
        ? lk.CameraPosition.back
        : lk.CameraPosition.front;
    try {
      await track.setCameraPosition(nextPosition);
      _cameraPosition = nextPosition;
      await _applyLocalVideoEncodingCap();
      _errorMessage = null;
    } catch (e) {
      _errorMessage = 'カメラの切り替えに失敗しました';
      debugPrint('[LiveKit] カメラ切替失敗: $e');
    }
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
    if (!canSwitchSpeaker) return;
    _speakerUserOverridden = true;
    final next = !_isSpeakerOn;
    try {
      await lk.AudioManager.instance.setSpeakerOutputPreferred(next);
      _isSpeakerOn = next;
    } catch (_) {}
    _notify();
  }

  Future<void> _applyLocalVideoEncodingCap() async {
    final local = _room?.localParticipant;
    if (local == null) return;
    final pub = local.getTrackPublicationBySource(lk.TrackSource.camera);
    final track = pub?.track;
    if (track is! lk.LocalVideoTrack) return;
    final sender = track.sender;
    if (sender == null) return;
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) return;

      // 720p(16:9) キャプチャから通常時は 2.0 倍縮小(360p)、省データ時は 4.0 倍縮小(180p) に統一
      final double minScale = _isLowBandwidthMode ? 4.0 : 2.0;
      final int maxBitrate = _isLowBandwidthMode ? 160000 : 450000;
      final int maxFps = _isLowBandwidthMode ? 15 : 30;

      for (final enc in encodings) {
        final rid = enc.rid;
        if (rid == 'q') {
          enc.scaleResolutionDownBy = 4.0;
          enc.maxBitrate = 160000;
          enc.maxFramerate = 15;
        } else {
          enc.scaleResolutionDownBy = minScale;
          enc.maxBitrate = maxBitrate;
          enc.maxFramerate = maxFps;
        }
      }
      await sender.setParameters(params);
    } catch (e) {
      debugPrint('[LiveKit] 送信解像度上限の適用に失敗: $e');
    }
  }

  @override
  Future<void> toggleLowBandwidthMode() async {
    _isLowBandwidthMode = !_isLowBandwidthMode;
    final room = _room;
    if (room != null && _isConnected) {
      // 相手の映像受信画質を LOW(180p) / MEDIUM(360p) へ切り替え
      final targetQuality = _targetRemoteQuality;
      for (final remote in room.remoteParticipants.values) {
        for (final pub in remote.videoTrackPublications) {
          try {
            await pub.setVideoQuality(targetQuality);
          } catch (_) {}
        }
      }
      // 自分のカメラが ON の場合は送信エンコード倍率も即座に 180p / 360p へ切り替え
      await _applyLocalVideoEncodingCap();
    }
    _notify();
  }

  @override
  Future<void> disconnect() async {
    _cancelRequested = true;
    _connectGeneration++;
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
