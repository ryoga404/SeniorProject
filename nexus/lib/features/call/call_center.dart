import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/auth_session.dart';
import '../notification/app_notification.dart';
import '../notification/notification_repository.dart';
import 'call_config.dart';
import 'call_models.dart';
import 'call_proximity.dart';
import 'call_push_service.dart';
import 'call_repository.dart';
import 'call_ws_client.dart';

/// 通話セッションのメディア接続（LiveKit）を差し替え可能にするファクトリ型。
/// 本番は `LiveKitCallSession`、テストは偽セッションを渡す。
typedef CallSessionFactory = CallMediaSession Function();

/// 画面側から扱う通話参加者の表示状態（LiveKit 依存を分離してテスト可能にする）。
@immutable
class CallParticipantView {
  const CallParticipantView({
    required this.identity,
    required this.displayName,
    required this.isLocal,
    required this.isAudioEnabled,
    required this.isVideoEnabled,
    required this.isScreenShareEnabled,
    required this.isSpeaking,
    this.videoTrack,
    this.screenShareTrack,
  });

  final String identity;
  final String displayName;
  final bool isLocal;
  final bool isAudioEnabled;
  final bool isVideoEnabled;
  final bool isScreenShareEnabled;
  final bool isSpeaking;

  /// LiveKit の `VideoTrack`（テストでは null）
  final Object? videoTrack;

  /// LiveKit の画面共有用 `VideoTrack`（テストでは null）
  final Object? screenShareTrack;
}

/// メディア（LiveKit）接続を抽象化したセッションインターフェース。
abstract class CallMediaSession extends ChangeNotifier {
  bool get isConnected;
  bool get isConnecting;
  bool get isMicrophoneEnabled;
  bool get isCameraEnabled;
  bool get isScreenShareEnabled;
  bool get isSpeakerOn;
  bool get canSwitchCamera;
  bool get canSwitchSpeaker;
  bool get canShareScreen;
  bool get isLowBandwidthMode;
  CallConnectionMetrics get metrics;
  String? get statusMessage;
  String? get errorMessage;
  List<CallParticipantView> get participants;

  Future<void> connect({
    required String url,
    required String token,
    required CallKind initialKind,
    required String localIdentity,
    required String localDisplayName,
    bool isGroup = false,
  });

  Future<void> toggleMicrophone();
  Future<void> toggleCamera();
  Future<void> switchCamera();
  Future<void> toggleScreenShare();
  Future<void> toggleSpeaker();
  Future<void> toggleLowBandwidthMode();
  Future<void> disconnect();
}

/// ログイン中のユーザーの通話・着信ポップアップ・ルーム別通話中状態をまとめて管理する窓口。
class CallCenter extends ChangeNotifier {
  CallCenter({
    required this.repository,
    required this.sessionFactory,
    this.notificationRepository,
    AuthSession? session,
    CallSignalTransport? transport,
    CallProximityController? proximityController,
    CallPushService? pushService,
    this.apiBaseUrl,
    this.authTokenProvider,
    this.pollInterval,
    this.disconnectedPollInterval = const Duration(seconds: 5),
    this.incomingRingTimeout = const Duration(seconds: 45),
    this.outgoingRingTimeout = const Duration(seconds: 60),
    this.heartbeatInterval = const Duration(seconds: 30),
    this.peerDisconnectTimeout = const Duration(seconds: 8),
  }) : _session = session,
       _proximityController = proximityController ?? CallProximityController(),
       _pushService = pushService ?? CallPushService() {
    _transport =
        transport ??
        WebSocketCallSignalTransport(
          repository: repository,
          onReconnected: () => unawaited(syncActiveCalls()),
        );
    _signalSub = _transport.events.listen(_onSignalEvent);
    _tokenRefreshSub = _pushService.tokenRefreshes.listen(_onPushTokenRefreshed);
    _nativeActionSub = _pushService.callActions.listen(_onNativeCallAction);
    _foregroundPushSub = _pushService.foregroundPushes.listen(
      _onForegroundPush,
    );
    session?.addListener(_onSessionChanged);
    _onSessionChanged();
  }

  final CallRepository repository;
  final CallSessionFactory sessionFactory;
  final NotificationRepository? notificationRepository;
  final String? apiBaseUrl;
  final String? Function()? authTokenProvider;
  final Duration? pollInterval;
  final Duration disconnectedPollInterval;
  final Duration incomingRingTimeout;
  final Duration outgoingRingTimeout;
  final Duration heartbeatInterval;
  final Duration peerDisconnectTimeout;

  final AuthSession? _session;
  final CallProximityController _proximityController;
  final CallPushService _pushService;
  late final CallSignalTransport _transport;
  StreamSubscription<CallSignalEvent>? _signalSub;
  StreamSubscription<PushRegistration>? _tokenRefreshSub;
  StreamSubscription<NativeCallAction>? _nativeActionSub;
  StreamSubscription<Map<String, String>>? _foregroundPushSub;

  String? _userId;
  String _displayName = '';
  bool _disposed = false;
  bool _paused = false;

  final Map<String, ActiveCallInfo> _activeCallsByRoom = {};
  final Set<String> _handledIncomingCallIds = {};
  final Set<String> _recordedIncomingCallIds = {};
  final Set<String> _consumedNativeAcceptCallIds = {};
  final Map<String, int> _endedCallSeqById = {};
  int _signalSeq = 0;
  ActiveCallInfo? _incomingCall;
  ActiveCallInfo? _currentCall;
  DateTime? _peerConnectedAt;
  DateTime? _peerDisconnectedAt;
  CallMediaSession? _currentMedia;
  bool _wasMediaConnected = false;
  final Set<Object> _visibleCallScreenTokens = {};
  bool _lockScreenCallActive = false;
  CallKind _currentInitialKind = CallKind.audio;
  String? _lastNoticeMessage;
  bool _joining = false;
  PushRegistration? _registeredPush;
  NativeCallAction? _pendingAutoAccept;
  SleepCallReadiness _sleepCallReadiness = const SleepCallReadiness.ready();
  bool _fullScreenNoticeDismissed = false;

  Timer? _incomingTimer;
  Timer? _outgoingRingTimer;
  Timer? _heartbeatTimer;
  Timer? _pollTimer;
  Timer? _peerDisconnectTimer;

  String? get userId => _userId;
  ActiveCallInfo? get incomingCall => _incomingCall;
  ActiveCallInfo? get currentCall => _currentCall;
  /// 1対1通話で相手と繋がった時刻（未接続の間は null）。
  DateTime? get peerConnectedAt => _peerConnectedAt;
  /// 1対1通話で接続後に相手が LiveKit から切断された時刻（再接続または終了待ち中）。
  DateTime? get peerDisconnectedAt => _peerDisconnectedAt;
  CallMediaSession? get currentMedia => _currentMedia;
  bool get isInCall => _currentCall != null;
  bool get isCallScreenVisible => _visibleCallScreenTokens.isNotEmpty;
  bool get isLockScreenCallActive => _lockScreenCallActive;
  bool get isJoining => _joining;

  void clearLockScreenCallStateIfIdle() {
    if (isInCall || _pendingAutoAccept != null || !_lockScreenCallActive) return;
    _lockScreenCallActive = false;
    unawaited(_pushService.setActiveCallRoom(null));
    if (!_disposed) notifyListeners();
  }

  void registerCallScreen(Object token) {
    final wasVisible = isCallScreenVisible;
    _visibleCallScreenTokens.add(token);
    if (!wasVisible && isCallScreenVisible) {
      Future<void>.microtask(() {
        if (!_disposed) notifyListeners();
      });
    }
  }

  void unregisterCallScreen(Object token) {
    final wasVisible = isCallScreenVisible;
    _visibleCallScreenTokens.remove(token);
    if (wasVisible && !isCallScreenVisible) {
      Future<void>.microtask(() {
        if (!_disposed) notifyListeners();
      });
    }
  }

  /// アプリ終了（AppLifecycleState.detached）時に通話中セッションを即座に切断・退出する。
  Future<void> handleAppDetached() async {
    if (_disposed) return;
    if (isInCall) {
      await leaveCurrentCall();
    }
  }
  String? get lastNoticeMessage => _lastNoticeMessage;
  NativeCallAction? get pendingAutoAccept => _pendingAutoAccept;
  SleepCallReadiness get sleepCallReadiness => _sleepCallReadiness;
  bool get needsFullScreenCallPermission =>
      kCallFeatureEnabled &&
      _sleepCallReadiness.needsAnySetting &&
      !_fullScreenNoticeDismissed;

  NativeCallAction? takePendingAutoAccept() {
    if (_userId == null) return null;
    final action = _pendingAutoAccept;
    _pendingAutoAccept = null;
    if (action != null && action.callId.isNotEmpty) {
      _consumedNativeAcceptCallIds.add(action.callId);
    }
    return action;
  }

  Future<void> openFullScreenCallPermissionSettings() {
    if (!_sleepCallReadiness.fullScreenIntentAllowed) {
      return _pushService.openFullScreenIntentSettings();
    }
    return _pushService.openAppSettings();
  }

  Future<void> openCallAppSettings() => _pushService.openAppSettings();

  void dismissFullScreenCallPermissionNotice() {
    if (_fullScreenNoticeDismissed) return;
    _fullScreenNoticeDismissed = true;
    notifyListeners();
  }

  Map<String, ActiveCallInfo> get activeCallsByRoom =>
      Map.unmodifiable(_activeCallsByRoom);

  ActiveCallInfo? activeCallForRoom(String roomId) =>
      _activeCallsByRoom[roomId];

  void clearNoticeMessage() {
    if (_lastNoticeMessage == null) return;
    _lastNoticeMessage = null;
    notifyListeners();
  }

  void _onSessionChanged() {
    final user = _session?.currentUser;
    final nextId = user?.id;
    _displayName = user?.displayName ?? '';
    if (nextId == _userId) return;

    _userId = nextId;
    _incomingTimer?.cancel();
    _incomingCall = null;
    _pushService.stopRinging();
    _activeCallsByRoom.clear();
    _handledIncomingCallIds.clear();
    _recordedIncomingCallIds.clear();

    if (nextId == null) {
      _stopPoll();
      _pendingAutoAccept = null;
      _sleepCallReadiness = const SleepCallReadiness.ready();
      unawaited(_unregisterCurrentPushToken());
      unawaited(_syncNativeApiConfig(signedIn: false));
      unawaited(leaveCurrentCall());
      _transport.stop();
    } else {
      unawaited(_syncNativeApiConfig(signedIn: true));
      if (kCallFeatureEnabled) {
        unawaited(_registerPushTokenIfAvailable());
        unawaited(_refreshFullScreenPermission());
        unawaited(_checkPendingNativeAction());
      }
      if (!_paused) {
        _transport.start();
        unawaited(syncActiveCalls());
        _schedulePoll();
      }
    }
    notifyListeners();
  }

  Future<void> _syncNativeApiConfig({required bool signedIn}) async {
    final baseUrl = apiBaseUrl;
    if (baseUrl == null || baseUrl.isEmpty) return;
    await _pushService.saveApiConfig(
      baseUrl: baseUrl,
      authToken: signedIn ? authTokenProvider?.call() : null,
    );
  }

  Future<void> _registerPushTokenIfAvailable() async {
    if (_disposed || _userId == null || !kCallFeatureEnabled) return;
    final reg = await _pushService.getPushRegistration();
    if (_disposed || _userId == null || reg == null) return;
    await _submitPushRegistration(reg);
  }

  Future<void> _submitPushRegistration(PushRegistration reg) async {
    if (_disposed || _userId == null || !kCallFeatureEnabled) return;
    try {
      await repository.registerPushToken(reg);
      if (!_disposed) {
        _registeredPush = reg;
      }
    } catch (e) {
      debugPrint('[通話Push] トークン登録に失敗: $e');
    }
  }

  Future<void> _unregisterCurrentPushToken() async {
    final reg = _registeredPush;
    _registeredPush = null;
    if (reg == null) return;
    try {
      await repository.unregisterPushToken(reg);
    } catch (e) {
      debugPrint('[通話Push] トークン解除に失敗: $e');
    }
  }

  void _onPushTokenRefreshed(PushRegistration reg) {
    unawaited(_submitPushRegistration(reg));
  }

  Future<void> _checkPendingNativeAction() async {
    if (_disposed || !kCallFeatureEnabled) return;
    final action = await _pushService.consumePendingAction();
    if (_disposed || action == null) return;
    _onNativeCallAction(action);
  }

  void _onNativeCallAction(NativeCallAction action) {
    if (_disposed || !kCallFeatureEnabled) return;
    if (action.isAccept) {
      if (action.callId.isNotEmpty &&
          (_consumedNativeAcceptCallIds.contains(action.callId) ||
              _currentCall?.callId == action.callId)) {
        return;
      }
      if (action.callId.isNotEmpty) {
        _handledIncomingCallIds.add(action.callId);
      }
      _dismissIncoming();
      if (action.fromLockScreen) {
        _lockScreenCallActive = true;
      }
      _pendingAutoAccept = action;
      notifyListeners();
    }
  }

  void _onForegroundPush(Map<String, String> data) {
    if (_disposed || _userId == null) return;
    final type = data['type'];
    if (type == 'call.incoming' || type == 'call.ended' || type == 'call.declined') {
      unawaited(syncActiveCalls());
    }
  }

  Future<void> _refreshFullScreenPermission() async {
    if (_disposed || _userId == null || !kCallFeatureEnabled) return;
    final next = await _pushService.getSleepCallReadiness();
    if (_disposed) return;
    if (next != _sleepCallReadiness) {
      _sleepCallReadiness = next;
      notifyListeners();
    }
  }

  /// バックグラウンド移行時に WebSocket を停止・復帰時に再接続する（通話中は維持）。
  void setLifecyclePaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (_userId == null) return;
    if (paused) {
      _stopPoll();
      if (!isInCall) {
        _transport.stop();
      }
    } else {
      _transport.start();
      unawaited(syncActiveCalls());
      _schedulePoll();
      if (kCallFeatureEnabled) {
        unawaited(_refreshFullScreenPermission());
        unawaited(_checkPendingNativeAction());
      }
    }
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    _pollTimer = null;
    final baseInterval = pollInterval;
    if (baseInterval == null ||
        !kCallFeatureEnabled ||
        _disposed ||
        _userId == null ||
        _paused ||
        isInCall) {
      return;
    }
    final delay = _transport.isConnected
        ? baseInterval
        : (disconnectedPollInterval < baseInterval
              ? disconnectedPollInterval
              : baseInterval);
    _pollTimer = Timer(delay, () {
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    if (_disposed || _userId == null || _paused || isInCall) return;
    await syncActiveCalls();
    _schedulePoll();
  }

  void _stopPoll() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _maybeShowIncomingFromSync(ActiveCallInfo call) {
    if (!kCallFeatureEnabled) return;
    if (_userId == null || isInCall) return;
    if (call.startedBy == _userId) return;
    if (call.participantIds.contains(_userId)) return;
    if (_incomingCall?.callId == call.callId) return;
    if (_handledIncomingCallIds.contains(call.callId)) return;
    _showIncoming(call);
  }

  /// 参加中チャットルームのアクティブ通話一覧をサーバーと同期する。
  Future<void> syncActiveCalls() async {
    if (_userId == null || _disposed) return;
    try {
      final calls = await repository.listActiveCalls();
      if (_disposed) return;
      _activeCallsByRoom
        ..clear()
        ..addEntries(calls.map((c) => MapEntry(c.roomId, c)));
      final activeIds = {for (final c in calls) c.callId};
      _handledIncomingCallIds.removeWhere((id) => !activeIds.contains(id));
      // 着信中だった通話が終了していればポップアップも閉じる
      final incoming = _incomingCall;
      if (incoming != null && !_activeCallsByRoom.containsKey(incoming.roomId)) {
        _dismissIncoming();
      }
      // サーバー側で終了済みの通話が手元に残っていれば即座に LiveKit を切断する
      final current = _currentCall;
      if (current != null) {
        final serverCall = _activeCallsByRoom[current.roomId];
        if (serverCall == null || serverCall.callId != current.callId) {
          _recordEndedCallId(current.callId);
          _lastNoticeMessage ??= '通話が終了しました';
          unawaited(_teardownMediaOnly());
        } else {
          _currentCall = serverCall;
          _updatePeerConnectedState();
          _syncRingbackTone();
        }
      }
      // WebSocket の取りこぼし・復帰直後でも着信ポップアップを確実に表示する
      for (final call in calls) {
        _maybeShowIncomingFromSync(call);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[通話] アクティブ通話の同期に失敗: $e');
    }
  }

  /// 指定ルームの通話状態を最新化する（チャットルームを開いたときに呼ぶ）。
  Future<void> refreshRoomCall(String roomId) async {
    if (_userId == null || _disposed) return;
    try {
      final active = await repository.roomCall(roomId);
      if (_disposed) return;
      if (active == null) {
        _activeCallsByRoom.remove(roomId);
        if (_incomingCall?.roomId == roomId) {
          _dismissIncoming();
        }
        if (_currentCall?.roomId == roomId) {
          _recordEndedCallId(_currentCall!.callId);
          _lastNoticeMessage ??= '相手が通話を終了しました';
          unawaited(_teardownMediaOnly());
        }
      } else {
        _activeCallsByRoom[roomId] = active;
        if (_currentCall?.callId == active.callId) {
          _currentCall = active;
          _updatePeerConnectedState();
          _syncRingbackTone();
        }
        _maybeShowIncomingFromSync(active);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[通話] ルーム通話状態の取得に失敗: $e');
    }
  }

  void _onSignalEvent(CallSignalEvent event) {
    if (_disposed || _userId == null) return;
    switch (event.type) {
      case 'call.incoming':
        final call = event.call;
        if (call == null) return;
        _activeCallsByRoom[call.roomId] = call;
        // 通話機能が無効なときは、他の人からの着信ポップアップを出さない
        // （進行中の通話情報だけは持っておき、バナーの「参加する」はチャット画面側でグレーアウトする）
        if (kCallFeatureEnabled) {
          // 自分が開始した通話、または既に同じ通話に参加中なら着信ポップアップは出さない
          final alreadyInSame = _currentCall?.callId == call.callId;
          if (call.startedBy != _userId && !alreadyInSame && !isInCall) {
            _showIncoming(call);
            unawaited(_recordIncomingCallNotification(call));
          }
        }
        notifyListeners();
      case 'call.updated':
        final call = event.call;
        if (call == null) return;
        _activeCallsByRoom[call.roomId] = call;
        if (_currentCall?.callId == call.callId) {
          _currentCall = call;
          _updatePeerConnectedState();
          _syncRingbackTone();
        }
        if (_incomingCall?.callId == call.callId) {
          _incomingCall = call;
        }
        notifyListeners();
      case 'call.declined':
        final rid = event.roomId;
        if (event.callId != null) {
          _recordEndedCallId(event.callId!);
        }
        if (rid != null && _currentCall?.roomId == rid) {
          _lastNoticeMessage = '相手が応答できませんでした';
          unawaited(_teardownMediaOnly());
          _activeCallsByRoom.remove(rid);
          notifyListeners();
        }
      case 'call.ended':
        final rid = event.roomId;
        if (event.callId != null) {
          _recordEndedCallId(event.callId!);
        }
        if (rid != null) {
          _activeCallsByRoom.remove(rid);
        }
        if (_incomingCall != null &&
            (_incomingCall!.callId == event.callId ||
                _incomingCall!.roomId == rid)) {
          _dismissIncoming();
        }
        if (_currentCall != null &&
            (_currentCall!.callId == event.callId ||
                _currentCall!.roomId == rid)) {
          if (event.endedBy != null &&
              event.endedBy != _userId &&
              _lastNoticeMessage == null) {
            _lastNoticeMessage = '相手が通話を終了しました';
          }
          unawaited(_teardownMediaOnly());
        }
        notifyListeners();
    }
  }

  Future<void> _recordIncomingCallNotification(ActiveCallInfo call) async {
    final userId = _userId;
    final notifications = notificationRepository;
    if (userId == null || notifications == null || _paused ||
        !_recordedIncomingCallIds.add(call.callId)) {
      return;
    }
    try {
      await notifications.addAll([
        NewNotification(
          userId: userId,
          kind: NotificationKind.chatCall,
          refId: call.roomId,
          title: call.displayTitle,
          body: '${call.kind.label}の着信',
          fromUserId: call.startedBy,
        ),
      ]);
    } catch (e, stack) {
      debugPrint('[通話] 着信通知を保存できませんでした: $e\n$stack');
    }
  }

  void _showIncoming(ActiveCallInfo call) {
    _incomingTimer?.cancel();
    _incomingCall = call;
    _pushService.startRinging();
    _incomingTimer = Timer(incomingRingTimeout, () {
      if (_disposed) return;
      if (_incomingCall?.callId == call.callId) {
        _handledIncomingCallIds.add(call.callId);
        _dismissIncoming();
        notifyListeners();
      }
    });
  }

  void _recordEndedCallId(String callId) {
    if (callId.isEmpty) return;
    if (_endedCallSeqById.length >= 64) {
      _endedCallSeqById.clear();
    }
    _endedCallSeqById[callId] = ++_signalSeq;
  }

  void _attachMedia(CallMediaSession media) {
    _detachMedia();
    _currentMedia = media;
    _wasMediaConnected = media.isConnected;
    media.addListener(_onMediaChanged);
    _syncProximityLock();
  }

  void _detachMedia() {
    final media = _currentMedia;
    if (media != null) {
      media.removeListener(_onMediaChanged);
    }
    _wasMediaConnected = false;
  }

  void _onMediaChanged() {
    _syncProximityLock();
    final media = _currentMedia;
    final call = _currentCall;
    if (media != null && call != null) {
      if (media.isConnected) {
        _wasMediaConnected = true;
      } else if (_wasMediaConnected &&
          !media.isConnecting &&
          media.errorMessage == null) {
        // LiveKit 側から切断された（例: サーバー DeleteRoom）場合は即座にサーバー状態を確認する
        _wasMediaConnected = false;
        unawaited(refreshRoomCall(call.roomId));
      }
    }
    var changed = _updatePeerConnectedState();
    _syncRingbackTone();
    if (_syncPeerDisconnectState()) {
      changed = true;
    }
    if (changed && !_disposed) {
      notifyListeners();
    }
  }

  void _syncRingbackTone() {
    final call = _currentCall;
    final shouldPlay =
        !_disposed &&
        call != null &&
        !call.isGroup &&
        call.startedBy == _userId &&
        _peerConnectedAt == null;
    if (shouldPlay) {
      _pushService.startRingback();
      _startOutgoingRingTimeout(call.callId);
    } else {
      _pushService.stopRingback();
      _outgoingRingTimer?.cancel();
      _outgoingRingTimer = null;
    }
  }

  void _startOutgoingRingTimeout(String callId) {
    if (_outgoingRingTimer != null) return;
    _outgoingRingTimer = Timer(outgoingRingTimeout, () {
      _outgoingRingTimer = null;
      if (_disposed || _currentCall?.callId != callId || _peerConnectedAt != null) {
        return;
      }
      _lastNoticeMessage ??= '相手が応答しませんでした';
      unawaited(leaveCurrentCall());
    });
  }

  bool _syncPeerDisconnectState() {
    final call = _currentCall;
    final media = _currentMedia;
    if (_disposed ||
        call == null ||
        call.isGroup ||
        media == null ||
        _peerConnectedAt == null ||
        !media.isConnected) {
      if (_peerDisconnectedAt != null) {
        _peerDisconnectTimer?.cancel();
        _peerDisconnectTimer = null;
        _peerDisconnectedAt = null;
        return true;
      }
      return false;
    }

    final hasRemote = media.participants.any((p) => !p.isLocal);
    if (hasRemote) {
      if (_peerDisconnectedAt != null) {
        _peerDisconnectTimer?.cancel();
        _peerDisconnectTimer = null;
        _peerDisconnectedAt = null;
        return true;
      }
      return false;
    }

    if (_peerDisconnectedAt == null) {
      _peerDisconnectedAt = DateTime.now();
      final targetCallId = call.callId;
      final targetRoomId = call.roomId;
      // call.ended WebSocket の取りこぼし／遅延に備え、即座にサーバー状態も確認する
      unawaited(refreshRoomCall(targetRoomId));
      _peerDisconnectTimer?.cancel();
      _peerDisconnectTimer = Timer(peerDisconnectTimeout, () {
        unawaited(_handlePeerDisconnectTimeout(targetCallId, targetRoomId));
      });
      return true;
    }
    return false;
  }

  Future<void> _handlePeerDisconnectTimeout(
    String callId,
    String roomId,
  ) async {
    if (_disposed || _currentCall?.callId != callId) return;
    final hasRemote =
        _currentMedia?.participants.any((p) => !p.isLocal) ?? false;
    if (hasRemote) {
      _peerDisconnectedAt = null;
      notifyListeners();
      return;
    }
    _lastNoticeMessage ??= '相手との接続が切れました';
    await leaveCurrentCall();
  }

  bool _updatePeerConnectedState() {
    final call = _currentCall;
    if (call == null || call.isGroup || _peerConnectedAt != null) {
      return false;
    }
    final hasRemoteInMedia =
        _currentMedia?.participants.any((p) => !p.isLocal) ?? false;
    final hasRemoteInCall = call.participantIds.length >= 2;
    if (hasRemoteInMedia || hasRemoteInCall) {
      _peerConnectedAt = DateTime.now();
      return true;
    }
    return false;
  }

  void _syncProximityLock() {
    final media = _currentMedia;
    final shouldEnable =
        !_disposed &&
        _currentCall != null &&
        media != null &&
        !media.isSpeakerOn &&
        !media.isCameraEnabled;
    _proximityController.setEnabled(shouldEnable);
  }

  void _dismissIncoming() {
    _incomingTimer?.cancel();
    _incomingTimer = null;
    final prevCallId = _incomingCall?.callId;
    _incomingCall = null;
    _pushService.stopRinging();
    if (prevCallId != null && prevCallId.isNotEmpty) {
      unawaited(_pushService.reportCallEnded(prevCallId));
    }
  }

  /// チャットルームから通話を開始、または進行中の通話へ参加する。
  ///
  /// サーバー側の通話参加APIが完了したら即座に状態を切り替えて通話画面を開けるようにし、
  /// LiveKit の WebRTC 接続（失敗時の TURN リレー自動再試行を含む）は通話画面上で進行する。
  Future<ActiveCallInfo> startOrJoinCall({
    required String roomId,
    required CallKind kind,
  }) async {
    // 通話機能が無効なときは、画面を経由しない呼び出しも含めて、開始・参加そのものを拒否する
    if (!kCallFeatureEnabled) {
      throw const CallException(kCallFeatureDisabledMessage);
    }
    final uid = _userId;
    if (uid == null) {
      throw const CallException('通話するにはログインが必要です');
    }
    if (_joining) {
      throw const CallException('通話へ接続中です。しばらくお待ちください');
    }
    if (_currentCall != null && _currentCall!.roomId != roomId) {
      throw const CallException('別の通話に参加中です。先に現在の通話を終了してください');
    }
    if (_currentCall != null && _currentCall!.roomId == roomId) {
      return _currentCall!;
    }

    _joining = true;
    final joinStartSeq = _signalSeq;
    _dismissIncoming();
    notifyListeners();

    try {
      final result = await repository.joinCall(roomId: roomId, kind: kind);
      final endedSeq = _endedCallSeqById[result.call.callId] ?? 0;
      if (_disposed || _userId != uid || endedSeq > joinStartSeq) {
        unawaited(repository.leaveCall(roomId).catchError((_) => true));
        throw const CallException('この通話はすでに終了しています');
      }
      final media = sessionFactory();
      final initialKind = result.startedNew ? kind : result.call.kind;
      _handledIncomingCallIds.add(result.call.callId);
      _consumedNativeAcceptCallIds.add(result.call.callId);
      _stopPoll();
      _currentCall = result.call;
      _peerConnectedAt = null;
      _peerDisconnectedAt = null;
      _peerDisconnectTimer?.cancel();
      _peerDisconnectTimer = null;
      _currentInitialKind = initialKind;
      _activeCallsByRoom[roomId] = result.call;
      _attachMedia(media);
      _updatePeerConnectedState();
      _syncRingbackTone();
      _startHeartbeat(roomId);
      unawaited(_pushService.setActiveCallRoom(roomId));
      unawaited(_pushService.reportCallConnected(result.call.callId));
      notifyListeners();

      unawaited(
        _connectMediaSession(
          media: media,
          result: result,
          initialKind: initialKind,
          uid: uid,
        ),
      );
      return result.call;
    } finally {
      _joining = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _connectMediaSession({
    required CallMediaSession media,
    required CallJoinResult result,
    required CallKind initialKind,
    required String uid,
  }) async {
    try {
      await media.connect(
        url: result.livekitUrl,
        token: result.token,
        initialKind: initialKind,
        localIdentity: uid,
        localDisplayName: _displayName.isNotEmpty ? _displayName : uid,
        isGroup: result.call.isGroup,
      );
    } catch (e) {
      // CallScreen 上でエラー表示と再接続ボタンを出すため、ここでは例外を握りつぶす
      debugPrint('[通話] メディア接続に失敗: $e');
    } finally {
      // connect() 完了までに通話が終了・別セッションへ切り替わっていた場合は孤立セッションを確実に切断する
      if (_disposed ||
          !identical(_currentMedia, media) ||
          _currentCall?.callId != result.call.callId) {
        try {
          await media.disconnect();
        } catch (_) {}
      }
    }
  }

  /// 通話画面上で接続失敗したときに、新しいトークンを取得して再接続を試みる。
  Future<void> retryCurrentCallConnection() async {
    final active = _currentCall;
    final uid = _userId;
    if (active == null || uid == null || _joining) return;

    final oldMedia = _currentMedia;
    final newMedia = sessionFactory();
    _attachMedia(newMedia);
    notifyListeners();

    if (oldMedia != null) {
      unawaited(
        oldMedia.disconnect().catchError((_) {}).whenComplete(oldMedia.dispose),
      );
    }

    try {
      final result = await repository.joinCall(
        roomId: active.roomId,
        kind: _currentInitialKind,
      );
      if (_disposed ||
          _currentCall?.roomId != active.roomId ||
          !identical(_currentMedia, newMedia)) {
        newMedia.removeListener(_onMediaChanged);
        await newMedia.disconnect().catchError((_) {});
        newMedia.dispose();
        return;
      }
      _currentCall = result.call;
      _activeCallsByRoom[active.roomId] = result.call;
      notifyListeners();
      await _connectMediaSession(
        media: newMedia,
        result: result,
        initialKind: _currentInitialKind,
        uid: uid,
      );
    } catch (e) {
      debugPrint('[通話] 再接続に失敗: $e');
    }
  }

  /// 着信ポップアップに応答して通話へ参加する。
  ///
  /// 通話機能が無効なときは着信ポップアップ自体を出さないが、念のためここでも拒否する
  Future<ActiveCallInfo?> acceptIncomingCall() async {
    final incoming = _incomingCall;
    if (incoming == null) return null;
    if (!kCallFeatureEnabled) {
      await declineIncomingCall();
      return null;
    }
    return startOrJoinCall(roomId: incoming.roomId, kind: incoming.kind);
  }

  /// 着信ポップアップを拒否する。
  Future<void> declineIncomingCall() async {
    final incoming = _incomingCall;
    if (incoming == null) return;
    _handledIncomingCallIds.add(incoming.callId);
    _dismissIncoming();
    notifyListeners();
    try {
      final ended = await repository.declineCall(incoming.roomId);
      if (ended) {
        _activeCallsByRoom.remove(incoming.roomId);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[通話] 着信拒否APIの呼び出しに失敗: $e');
    }
  }

  /// 現在の通話から退出する。
  Future<void> leaveCurrentCall() async {
    final active = _currentCall;
    if (active == null) return;
    // 相手へ call.ended を最短で届けるため、メディア切断と並列に leave API を送る
    final leaveFuture = repository.leaveCall(active.roomId);
    await _teardownMediaOnly();
    try {
      final ended = await leaveFuture;
      if (ended) {
        _activeCallsByRoom.remove(active.roomId);
      } else {
        unawaited(refreshRoomCall(active.roomId));
      }
    } catch (e) {
      debugPrint('[通話] 退出APIの呼び出しに失敗: $e');
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _teardownMediaOnly() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _outgoingRingTimer?.cancel();
    _outgoingRingTimer = null;
    _peerDisconnectTimer?.cancel();
    _peerDisconnectTimer = null;
    final endedCallId = _currentCall?.callId;
    final media = _currentMedia;
    _detachMedia();
    _currentMedia = null;
    _currentCall = null;
    _peerConnectedAt = null;
    _peerDisconnectedAt = null;
    _lockScreenCallActive = false;
    _syncProximityLock();
    _pushService.stopRinging();
    _pushService.stopRingback();
    unawaited(_pushService.setActiveCallRoom(null));
    if (endedCallId != null && endedCallId.isNotEmpty) {
      unawaited(_pushService.reportCallEnded(endedCallId));
    }
    _schedulePoll();
    if (media != null) {
      try {
        await media.disconnect();
      } catch (_) {}
      media.dispose();
    }
  }

  void _startHeartbeat(String roomId) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (_disposed || _currentCall?.roomId != roomId) return;
      unawaited(
        repository.heartbeat(roomId).then((stillActive) {
          if (_disposed || stillActive) return;
          if (_currentCall?.roomId == roomId) {
            _activeCallsByRoom.remove(roomId);
            _lastNoticeMessage ??= '通話が終了しました';
            unawaited(_teardownMediaOnly());
            notifyListeners();
          }
        }).catchError((_) {}),
      );
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _session?.removeListener(_onSessionChanged);
    _incomingTimer?.cancel();
    _outgoingRingTimer?.cancel();
    _heartbeatTimer?.cancel();
    _peerDisconnectTimer?.cancel();
    _stopPoll();
    unawaited(_signalSub?.cancel());
    unawaited(_tokenRefreshSub?.cancel());
    unawaited(_nativeActionSub?.cancel());
    unawaited(_foregroundPushSub?.cancel());
    _transport.dispose();
    final media = _currentMedia;
    _detachMedia();
    _currentMedia = null;
    _proximityController.dispose();
    unawaited(_pushService.setActiveCallRoom(null));
    _pushService.dispose();
    if (media != null) {
      unawaited(
        media.disconnect().catchError((_) {}).whenComplete(media.dispose),
      );
    }
    super.dispose();
  }
}
