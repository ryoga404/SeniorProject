import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/call/call_center.dart';
import 'package:nexus/features/call/call_models.dart';
import 'package:nexus/features/call/call_proximity.dart';
import 'package:nexus/features/call/call_push_service.dart';
import 'package:nexus/features/call/call_repository.dart';
import 'package:nexus/features/call/call_screen.dart';
import 'package:nexus/features/call/call_ws_client.dart';
import 'package:nexus/features/call/incoming_call_overlay.dart';
import 'package:nexus/features/call/livekit_call_session.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/chat/chat_center.dart';
import 'package:nexus/features/chat/chat_repository.dart';
import 'package:nexus/features/chat/chat_screen.dart';
import 'package:nexus/features/notification/notification_repository.dart';

const _u1 = AppUser(
  id: 'u1',
  email: 'u1@example.com',
  role: UserRole.student,
  displayName: '田中 太郎',
);

const _u2 = AppUser(
  id: 'u2',
  email: 'u2@example.com',
  role: UserRole.student,
  displayName: '佐藤 花子',
);

const _u3 = AppUser(
  id: 'u3',
  email: 'u3@example.com',
  role: UserRole.teacher,
  displayName: '鈴木 先生',
);

class _FakeSignalTransport implements CallSignalTransport {
  final StreamController<CallSignalEvent> _controller =
      StreamController<CallSignalEvent>.broadcast();
  bool started = false;

  @override
  Stream<CallSignalEvent> get events => _controller.stream;

  @override
  bool get isConnected => started;

  void emit(CallSignalEvent event) => _controller.add(event);

  @override
  void start() => started = true;

  @override
  void stop() => started = false;

  @override
  void dispose() {
    started = false;
    unawaited(_controller.close());
  }
}

class _FakeMediaSession extends CallMediaSession {
  _FakeMediaSession({
    List<CallParticipantView> initialRemotes = const [],
    bool initialSpeaker = true,
    this.connectCompleter,
  }) : _remotes = List.of(initialRemotes),
       _speaker = initialSpeaker;

  final Completer<void>? connectCompleter;
  int disconnectCount = 0;

  List<CallParticipantView> _remotes;

  void setRemotes(List<CallParticipantView> remotes) {
    _remotes = List.of(remotes);
    notifyListeners();
  }

  bool _connected = false;
  bool _disposed = false;
  bool _mic = true;
  bool _cam = false;
  bool _screen = false;
  bool _speaker;
  bool _lowBandwidth = false;
  String _localId = '';
  String _localName = '';

  @override
  bool get isConnected => _connected;

  @override
  bool get isConnecting => false;

  @override
  bool get isMicrophoneEnabled => _mic;

  @override
  bool get isCameraEnabled => _cam;

  @override
  bool get isScreenShareEnabled => _screen;

  @override
  bool get isSpeakerOn => _speaker;

  @override
  bool get canSwitchCamera => false;

  @override
  bool get canSwitchSpeaker => true;

  @override
  bool get canShareScreen => true;

  @override
  bool get isLowBandwidthMode => _lowBandwidth;

  @override
  CallConnectionMetrics get metrics => const CallConnectionMetrics(
    quality: CallConnectionQuality.excellent,
    route: CallTransportRoute.udp,
    singlePeerConnection: true,
    audioJitterBufferMs: 42,
    audioJitterMs: 8,
    audioPacketsLost: 0,
    audioKbps: 24,
  );

  @override
  String? get statusMessage => null;

  @override
  String? get errorMessage => null;

  @override
  List<CallParticipantView> get participants => [
        if (_connected)
          CallParticipantView(
            identity: _localId,
            displayName: _localName,
            isLocal: true,
            isAudioEnabled: _mic,
            isVideoEnabled: _cam,
            isScreenShareEnabled: _screen,
            isSpeaking: false,
          ),
        ..._remotes,
      ];

  @override
  Future<void> connect({
    required String url,
    required String token,
    required CallKind initialKind,
    required String localIdentity,
    required String localDisplayName,
    bool isGroup = false,
  }) async {
    _localId = localIdentity;
    _localName = localDisplayName;
    if (connectCompleter != null) {
      await connectCompleter!.future;
    }
    _mic = true;
    _cam = initialKind.isVideo;
    _connected = true;
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> toggleMicrophone() async {
    _mic = !_mic;
    notifyListeners();
  }

  @override
  Future<void> toggleCamera() async {
    _cam = !_cam;
    notifyListeners();
  }

  @override
  Future<void> switchCamera() async {}

  @override
  Future<void> toggleScreenShare() async {
    _screen = !_screen;
    notifyListeners();
  }

  @override
  Future<void> toggleSpeaker() async {
    _speaker = !_speaker;
    notifyListeners();
  }

  @override
  Future<void> toggleLowBandwidthMode() async {
    _lowBandwidth = !_lowBandwidth;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    _connected = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Future<AuthSession> _signedInSession(AppUser user) async {
  final authRepo = InMemoryAuthRepository();
  final session = AuthSession(authRepo);
  await session.initialize();
  await session.setUpAdmin(user.email, 'Password123!');
  return session;
}

void main() {
  testWidgets('チャット画面からビデオ通話を開始・マイク/カメラ切替・終了できる', (tester) async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final chatRepo = InMemoryChatRepository();
    final roomId = await chatRepo.openDirectRoom(
      userId: me.id,
      partnerId: _u2.id,
    );
    final chatCenter = ChatCenter(
      repository: chatRepo,
      notifications: InMemoryNotificationRepository(),
      session: session,
    );

    final transport = _FakeSignalTransport();
    late _FakeMediaSession media;
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession();
        return media;
      },
      session: session,
      transport: transport,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          chat: chatCenter,
          callCenter: callCenter,
          user: me,
          initialRoomId: roomId,
          loadUsers: () async => [me, _u2],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(kChatVoiceCallButtonKey), findsOneWidget);
    expect(find.byKey(kChatVideoCallButtonKey), findsOneWidget);

    await tester.tap(find.byKey(kChatVideoCallButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(media.isMicrophoneEnabled, isTrue);
    expect(media.isCameraEnabled, isTrue);

    await tester.tap(find.byKey(kCallMicToggleKey));
    await tester.pump();
    expect(media.isMicrophoneEnabled, isFalse);

    await tester.tap(find.byKey(kCallCameraToggleKey));
    await tester.pump();
    expect(media.isCameraEnabled, isFalse);

    await tester.tap(find.byKey(kCallScreenShareToggleKey));
    await tester.pump();
    expect(media.isScreenShareEnabled, isTrue);

    await tester.tap(find.byKey(kCallLowBandwidthToggleKey));
    await tester.pump();
    expect(media.isLowBandwidthMode, isTrue);

    await tester.tap(find.byKey(kCallQualityBadgeKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(kCallDiagnosticsDialogKey), findsOneWidget);
    expect(find.text('42 ms'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(kCallDiagnosticsDialogKey), findsNothing);

    await tester.tap(find.byKey(kCallEndButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(kCallScreenKey), findsNothing);
    expect(callCenter.isInCall, isFalse);

    callCenter.dispose();
    chatCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('WebSocket 着信イベントで別画面でも着信ポップアップが出て応答・拒否できる', (tester) async {
    final session = await _signedInSession(_u2);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callerId = 'caller-other';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {callerId: _u1.displayName, me.id: me.displayName},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(
        initialRemotes: [
          CallParticipantView(
            identity: callerId,
            displayName: '田中 太郎',
            isLocal: false,
            isAudioEnabled: true,
            isVideoEnabled: false,
            isScreenShareEnabled: false,
            isSpeaking: true,
          ),
        ],
      ),
      session: session,
      transport: transport,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('時間割画面'))),
        ),
      ),
    );
    // 着信していない間は 60fps 空回りアニメーションが無く pumpAndSettle が即座に完了すること
    await tester.pumpAndSettle();

    final incoming = ActiveCallInfo(
      callId: 'call:incoming1',
      roomId: directRoomId(callerId, me.id),
      kind: CallKind.audio,
      startedBy: callerId,
      startedByName: _u1.displayName,
      startedAt: DateTime.now(),
      participantIds: [callerId],
      roomKind: 'direct',
      roomName: '',
    );
    callRepo.seedActiveCall(incoming);

    // 1. 着信イベントを受信するとポップアップ表示 → 拒否で消える
    transport.emit(CallSignalEvent(type: 'call.incoming', call: incoming));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(kIncomingCallPopupKey), findsOneWidget);
    expect(find.text('田中 太郎'), findsOneWidget);

    await tester.tap(find.byKey(kIncomingCallDeclineKey));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(kIncomingCallPopupKey), findsNothing);

    // 2. 再度着信 → call.ended が届くと自動消去される
    callRepo.seedActiveCall(incoming);
    transport.emit(CallSignalEvent(type: 'call.incoming', call: incoming));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(kIncomingCallPopupKey), findsOneWidget);

    transport.emit(
      CallSignalEvent(
        type: 'call.ended',
        callId: incoming.callId,
        roomId: incoming.roomId,
        reason: 'cancelled',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(kIncomingCallPopupKey), findsNothing);

    // 3. 再度着信 → 応答タップで CallScreen に遷移
    callRepo.seedActiveCall(incoming);
    transport.emit(CallSignalEvent(type: 'call.incoming', call: incoming));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(kIncomingCallAcceptKey), findsOneWidget);

    await tester.tap(find.byKey(kIncomingCallAcceptKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(callCenter.isInCall, isTrue);

    await tester.tap(find.byKey(kCallEndButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('グループチャットで通話中バナーから途中参加し、3人グリッドが表示される', (tester) async {
    final session = await _signedInSession(_u3);
    final me = session.currentUser!;
    final chatRepo = InMemoryChatRepository();
    final groupId = await chatRepo.createGroupRoom(
      creatorId: _u1.id,
      name: '卒研ゼミ',
      memberIds: [_u1.id, _u2.id, me.id],
    );
    final chatCenter = ChatCenter(
      repository: chatRepo,
      notifications: InMemoryNotificationRepository(),
      session: session,
    );

    final transport = _FakeSignalTransport();
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {
        _u1.id: _u1.displayName,
        _u2.id: _u2.displayName,
        me.id: me.displayName,
      },
      roomNames: {groupId: '卒研ゼミ'},
      groupRoomIds: {groupId},
    );
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:grp1',
        roomId: groupId,
        kind: CallKind.video,
        startedBy: _u1.id,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: const ['u1', 'u2'],
        roomKind: 'group',
        roomName: '卒研ゼミ',
      ),
    );

    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(
        initialRemotes: const [
          CallParticipantView(
            identity: 'u1',
            displayName: '田中 太郎',
            isLocal: false,
            isAudioEnabled: true,
            isVideoEnabled: true,
            isScreenShareEnabled: false,
            isSpeaking: true,
          ),
          CallParticipantView(
            identity: 'u2',
            displayName: '佐藤 花子',
            isLocal: false,
            isAudioEnabled: true,
            isVideoEnabled: false,
            isScreenShareEnabled: false,
            isSpeaking: false,
          ),
        ],
      ),
      session: session,
      transport: transport,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          chat: chatCenter,
          callCenter: callCenter,
          user: me,
          initialRoomId: groupId,
          loadUsers: () async => [_u1, _u2, me],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(kChatActiveCallBannerKey), findsOneWidget);
    expect(find.textContaining('ビデオ通話が進行中（2人参加中）'), findsOneWidget);

    await tester.tap(find.byKey(kChatActiveCallJoinKey));
    await tester.pumpAndSettle();

    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(find.byKey(callParticipantTileKey('u1')), findsOneWidget);
    expect(find.byKey(callParticipantTileKey('u2')), findsOneWidget);
    expect(find.byKey(callParticipantTileKey(me.id)), findsOneWidget);
    expect(find.text('3人'), findsOneWidget);

    await tester.tap(find.byKey(kCallEndButtonKey));
    await tester.pumpAndSettle();

    callCenter.dispose();
    chatCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('WebSocket を取りこぼしても同期で着信ポップアップが出て、拒否後は再表示されない', (
    tester,
  ) async {
    final session = await _signedInSession(_u2);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callerId = 'caller-sync';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {callerId: _u1.displayName, me.id: me.displayName},
    );
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:sync1',
        roomId: 'D:$callerId:${me.id}',
        kind: CallKind.audio,
        startedBy: callerId,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: [callerId],
        roomKind: 'direct',
        roomName: '',
      ),
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('ホーム'))),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(kIncomingCallPopupKey), findsOneWidget);

    await tester.tap(find.byKey(kIncomingCallDeclineKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(kIncomingCallPopupKey), findsNothing);

    // 同じ通話がまだ残っていても、一度拒否した着信は再同期で再表示されない
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:sync1',
        roomId: 'D:$callerId:${me.id}',
        kind: CallKind.audio,
        startedBy: callerId,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: [callerId],
        roomKind: 'direct',
        roomName: '',
      ),
    );
    await callCenter.syncActiveCalls();
    await tester.pump();
    expect(find.byKey(kIncomingCallPopupKey), findsNothing);

    callCenter.dispose();
    callRepo.dispose();
  });

  test('音声通話中は近接センサー消灯が有効になり、スピーカー・カメラON・通話終了で解除される', () async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final states = <bool>[];
    final proximity = CallProximityController(onSetEnabled: states.add);
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(initialSpeaker: false);
        return media;
      },
      session: session,
      transport: transport,
      proximityController: proximity,
    );

    await callCenter.startOrJoinCall(
      roomId: 'D:${me.id}:${_u2.id}',
      kind: CallKind.audio,
    );
    expect(proximity.isEnabled, isTrue);

    await media.toggleSpeaker();
    expect(proximity.isEnabled, isFalse);

    await media.toggleSpeaker();
    expect(proximity.isEnabled, isTrue);

    await media.toggleCamera();
    expect(proximity.isEnabled, isFalse);

    await media.toggleCamera();
    expect(proximity.isEnabled, isTrue);

    await callCenter.leaveCurrentCall();
    expect(proximity.isEnabled, isFalse);
    expect(states, [true, false, true, false, true, false]);

    callCenter.dispose();
    callRepo.dispose();
  });

  test('着信時に標準着信音が開始され、拒否・終了で停止しプッシュトークンも登録/解除される', () async {
    final session = await _signedInSession(_u2);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {'caller-ring': _u1.displayName, me.id: me.displayName},
    );
    final ringEvents = <String>[];
    final endedCallIds = <String>[];
    const fakeReg = PushRegistration(
      token: 'fcm-test-token-1',
      platform: 'android',
      tokenType: 'fcm',
      appId: 'com.kcsk.nexus',
    );
    final pushService = CallPushService(
      onStartRinging: () => ringEvents.add('start'),
      onStopRinging: () => ringEvents.add('stop'),
      onReportCallEnded: endedCallIds.add,
      initialRegistrationLoader: () async => fakeReg,
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
      pushService: pushService,
    );

    // 初期プッシュトークン登録の非同期完了を待つ
    await Future<void>.delayed(Duration.zero);
    expect(callRepo.registeredPushTokens.length, 1);
    expect(callRepo.registeredPushTokens.first.token, 'fcm-test-token-1');

    transport.emit(
      CallSignalEvent(
        type: 'call.incoming',
        call: ActiveCallInfo(
          callId: 'call:ring1',
          roomId: 'D:caller-ring:${me.id}',
          kind: CallKind.audio,
          startedBy: 'caller-ring',
          startedByName: _u1.displayName,
          startedAt: DateTime.now(),
          participantIds: const ['caller-ring'],
          roomKind: 'direct',
          roomName: '',
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(ringEvents, ['start']);

    await callCenter.declineIncomingCall();
    expect(ringEvents, ['start', 'stop']);
    expect(endedCallIds, contains('call:ring1'));

    session.logout();
    await Future<void>.delayed(Duration.zero);
    expect(callRepo.registeredPushTokens, isEmpty);

    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('ロック画面着信の応答アクションを受け取ると自動で通話画面へ参加する', (
    tester,
  ) async {
    final session = await _signedInSession(_u2);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callerId = 'caller-lock';
    final roomId = 'D:$callerId:${me.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {callerId: _u1.displayName, me.id: me.displayName},
    );
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:lock1',
        roomId: roomId,
        kind: CallKind.audio,
        startedBy: callerId,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: [callerId],
        roomKind: 'direct',
        roomName: '',
      ),
    );
    final pushService = CallPushService(
      onStartRinging: () {},
      onStopRinging: () {},
      pendingActionLoader: () async => NativeCallAction(
        action: 'accept',
        callId: 'call:lock1',
        roomId: roomId,
        kind: CallKind.audio,
      ),
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
      pushService: pushService,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('ホーム'))),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(callCenter.isInCall, isTrue);

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('1対1通話では相手が繋がるまで「呼び出し中」となり、接続後から経過カウントが始まる', (
    tester,
  ) async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
    );

    final started = await callCenter.startOrJoinCall(
      roomId: roomId,
      kind: CallKind.audio,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: CallScreen(callCenter: callCenter),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(callCenter.peerConnectedAt, isNull);
    expect(find.text('呼び出し中'), findsOneWidget);

    // 相手が参加するとカウントが開始される
    transport.emit(
      CallSignalEvent(
        type: 'call.updated',
        call: started.copyWith(participantIds: [me.id, _u2.id]),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(callCenter.peerConnectedAt, isNotNull);
    expect(find.text('呼び出し中'), findsNothing);
    expect(find.textContaining('00:'), findsOneWidget);

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  test('1対1発信中は呼び出し音が鳴り、相手接続で止まる（グループでは鳴らない）', () async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final groupId = 'G:ringback-group';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
      groupRoomIds: {groupId},
      roomNames: {groupId: 'ゼミ'},
    );
    final ringbackEvents = <String>[];
    final pushService = CallPushService(
      onStartRinging: () {},
      onStopRinging: () {},
      onStartRingback: () => ringbackEvents.add('start'),
      onStopRingback: () => ringbackEvents.add('stop'),
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
      pushService: pushService,
    );

    final started = await callCenter.startOrJoinCall(
      roomId: 'D:${me.id}:${_u2.id}',
      kind: CallKind.audio,
    );
    expect(ringbackEvents, ['start']);

    // 相手が参加すると即座に呼び出し音が止まる
    transport.emit(
      CallSignalEvent(
        type: 'call.updated',
        call: started.copyWith(participantIds: [me.id, _u2.id]),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(ringbackEvents, ['start', 'stop']);

    await callCenter.leaveCurrentCall();

    // グループ通話の発信では呼び出し音は鳴らない
    ringbackEvents.clear();
    await callCenter.startOrJoinCall(roomId: groupId, kind: CallKind.audio);
    expect(ringbackEvents, isEmpty);

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('ログイン復元完了前に届いたロック画面応答アクションも破棄されずログイン後に自動参加する', (
    tester,
  ) async {
    final authRepo = InMemoryAuthRepository();
    final session = AuthSession(authRepo);
    await session.initialize();

    final transport = _FakeSignalTransport();
    final callerId = 'caller-prelogin';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => session.currentUser?.id ?? '',
      userNames: {callerId: _u1.displayName},
    );
    final pushService = CallPushService(
      onStartRinging: () {},
      onStopRinging: () {},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
      pushService: pushService,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('ホーム'))),
        ),
      ),
    );

    // まだログイン前（userId == null）のタイミングでネイティブ応答が届く
    const roomId = 'D:caller-prelogin:target';
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:prelogin1',
        roomId: roomId,
        kind: CallKind.audio,
        startedBy: callerId,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: [callerId],
        roomKind: 'direct',
        roomName: '',
      ),
    );
    pushService.emitCallAction(
      const NativeCallAction(
        action: 'accept',
        callId: 'call:prelogin1',
        roomId: roomId,
        kind: CallKind.audio,
      ),
    );
    await tester.pump();
    expect(callCenter.pendingAutoAccept, isNotNull);
    // ログイン完了するまでは参加しない
    expect(callCenter.isInCall, isFalse);

    // ログイン完了すると保留していた応答アクションで自動参加して CallScreen が開く
    await tester.runAsync(() => session.setUpAdmin(_u2.email, 'Password123!'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(callCenter.isInCall, isTrue);
    expect(find.byKey(kCallScreenKey), findsOneWidget);

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('1対1通話で相手が切断されても直後に「相手の接続を待っています」は出ず、未復帰で自動終了する', (
    tester,
  ) async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(
          initialSpeaker: false,
          initialRemotes: [
            CallParticipantView(
              identity: _u2.id,
              displayName: _u2.displayName,
              isLocal: false,
              isAudioEnabled: true,
              isVideoEnabled: false,
              isScreenShareEnabled: false,
              isSpeaking: false,
            ),
          ],
        );
        return media;
      },
      session: session,
      transport: transport,
      peerDisconnectTimeout: const Duration(milliseconds: 200),
    );

    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);

    await tester.pumpWidget(
      MaterialApp(
        home: CallScreen(callCenter: callCenter),
      ),
    );
    await tester.pump();
    expect(callCenter.peerConnectedAt, isNotNull);

    // 相手がアプリ強制終了などで LiveKit から切断
    media.setRemotes(const []);
    await tester.pump();

    expect(find.text('相手の接続を待っています…'), findsNothing);
    expect(find.text('通話終了を確認しています…'), findsOneWidget);

    // タイムアウト経過後に自動終了する
    await tester.pump(const Duration(milliseconds: 350));
    expect(callCenter.isInCall, isFalse);

    callCenter.dispose();
    callRepo.dispose();
  });

  test('connect() 実行中に call.ended が割り込んでも、connect 完了後に確実に disconnect() される', () async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    final connectGate = Completer<void>();
    late _FakeMediaSession media;
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(
          initialSpeaker: false,
          connectCompleter: connectGate,
        );
        return media;
      },
      session: session,
      transport: transport,
    );

    final started = await callCenter.startOrJoinCall(
      roomId: roomId,
      kind: CallKind.audio,
    );
    expect(media.isConnected, isFalse);

    // メディア接続完了前に相手側終了イベントが届く
    transport.emit(
      CallSignalEvent(
        type: 'call.ended',
        callId: started.callId,
        roomId: roomId,
        endedBy: _u2.id,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(callCenter.isInCall, isFalse);
    final countBeforeComplete = media.disconnectCount;

    // 遅れて connect() が完了しても、孤立セッションとして即座に追加 disconnect() される
    connectGate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(media.isConnected, isFalse);
    expect(media.disconnectCount, greaterThan(countBeforeComplete));

    callCenter.dispose();
    callRepo.dispose();
  });

  test('syncActiveCalls() でサーバー側から消えた通話が手元に残っていれば即座に切断される', () async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(initialSpeaker: false);
        return media;
      },
      session: session,
      transport: transport,
    );

    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    expect(callCenter.isInCall, isTrue);
    expect(media.isConnected, isTrue);

    // サーバー側だけ終了している状態（WebSocket 取りこぼしを模擬）
    await callRepo.leaveCall(roomId);
    await callCenter.syncActiveCalls();
    await Future<void>.delayed(Duration.zero);

    expect(callCenter.isInCall, isFalse);
    expect(media.isConnected, isFalse);

    callCenter.dispose();
    callRepo.dispose();
  });

  test('handleAppDetached() で通話中セッションが切断・退出され、無応答タイムアウトでも自動終了する', () async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(initialSpeaker: false);
        return media;
      },
      session: session,
      transport: transport,
      outgoingRingTimeout: const Duration(milliseconds: 120),
    );

    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    expect(callCenter.isInCall, isTrue);

    // 1) アプリ終了（detached）で即座に退出・切断
    await callCenter.handleAppDetached();
    expect(callCenter.isInCall, isFalse);
    expect(media.isConnected, isFalse);
    expect(await callRepo.roomCall(roomId), isNull);

    // 2) 再発信して相手が応答しないまま outgoingRingTimeout を過ぎると自動終了
    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    expect(callCenter.isInCall, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect(callCenter.isInCall, isFalse);
    expect(media.isConnected, isFalse);

    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('CallScreen 外にいる通話中はグローバル通話中バーが表示され、終了ボタンで切断できる', (
    tester,
  ) async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(initialSpeaker: false);
        return media;
      },
      session: session,
      transport: transport,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('ホーム'))),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(kActiveCallReturnBannerKey), findsNothing);

    // CallScreen を開かずに startOrJoinCall された（!mounted 等を模擬）
    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    await tester.pump();
    expect(find.byKey(kActiveCallReturnBannerKey), findsOneWidget);

    // 「戻る」で CallScreen が開くとバーは消える
    await tester.tap(find.byKey(kActiveCallReturnButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(callCenter.isCallScreenVisible, isTrue);

    // CallScreen の終了ボタンではなく、再度バー経由の終了をテストするため新規通話で確認
    await callCenter.leaveCurrentCall();
    await tester.pumpAndSettle();

    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    await tester.pump();
    expect(find.byKey(kActiveCallReturnBannerKey), findsOneWidget);

    await tester.tap(find.byKey(kActiveCallEndBarButtonKey));
    await tester.pumpAndSettle();

    expect(callCenter.isInCall, isFalse);
    expect(media.isConnected, isFalse);
    expect(find.byKey(kActiveCallReturnBannerKey), findsNothing);

    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('通話画面のスピーカーボタン切替と近接センサー連動、映像送受信中のみの省データボタン表示', (
    tester,
  ) async {
    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final roomId = 'D:${me.id}:${_u2.id}';
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    late _FakeMediaSession media;
    final proximityStates = <bool>[];
    final proximity = CallProximityController(onSetEnabled: proximityStates.add);
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () {
        media = _FakeMediaSession(initialSpeaker: false);
        return media;
      },
      session: session,
      transport: transport,
      proximityController: proximity,
    );

    // 音声のみで通話開始（双方カメラ OFF）
    await callCenter.startOrJoinCall(roomId: roomId, kind: CallKind.audio);
    await tester.pumpWidget(MaterialApp(home: CallScreen(callCenter: callCenter)));
    await tester.pump();

    // 音声のみのときはスピーカーボタンは表示され、省データボタンは非表示
    expect(find.byKey(kCallSpeakerToggleKey), findsOneWidget);
    expect(find.text('受話口'), findsOneWidget);
    expect(find.byKey(kCallLowBandwidthToggleKey), findsNothing);
    expect(proximity.isEnabled, isTrue);

    // スピーカーを ON にすると表記が「スピーカー」になり近接消灯も解除される
    await tester.tap(find.byKey(kCallSpeakerToggleKey));
    await tester.pump();
    expect(media.isSpeakerOn, isTrue);
    expect(find.text('スピーカー'), findsOneWidget);
    expect(proximity.isEnabled, isFalse);

    // 自分のカメラを ON（送信）にすると省データボタンが表示される
    await tester.tap(find.byKey(kCallCameraToggleKey));
    await tester.pump();
    expect(find.byKey(kCallLowBandwidthToggleKey), findsOneWidget);

    // 自分のカメラを OFF にすると省データボタンが再び非表示になる
    await tester.tap(find.byKey(kCallCameraToggleKey));
    await tester.pump();
    expect(find.byKey(kCallLowBandwidthToggleKey), findsNothing);

    // 相手側がカメラ ON（受信）にした場合も省データボタンが表示される
    media.setRemotes([
      CallParticipantView(
        identity: _u2.id,
        displayName: _u2.displayName,
        isLocal: false,
        isAudioEnabled: true,
        isVideoEnabled: true,
        isScreenShareEnabled: false,
        isSpeaking: false,
      ),
    ]);
    await tester.pump();
    expect(find.byKey(kCallLowBandwidthToggleKey), findsOneWidget);

    // 相手側もカメラ OFF になると非表示に戻る
    media.setRemotes([
      CallParticipantView(
        identity: _u2.id,
        displayName: _u2.displayName,
        isLocal: false,
        isAudioEnabled: true,
        isVideoEnabled: false,
        isScreenShareEnabled: false,
        isSpeaking: false,
      ),
    ]);
    await tester.pump();
    expect(find.byKey(kCallLowBandwidthToggleKey), findsNothing);

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('通信経路の表示名が通常ルート・迂回ルート・接続を確認中に変わっている', (
    tester,
  ) async {
    expect(CallTransportRoute.udp.detailLabel, '通常ルート（低遅延）');
    expect(CallTransportRoute.turn.detailLabel, '迂回ルート（制限回線向け）');
    expect(CallTransportRoute.unknown.detailLabel, '接続を確認中');

    final session = await _signedInSession(_u1);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    final callRepo = InMemoryCallRepository(
      currentUserId: () => me.id,
      userNames: {me.id: me.displayName, _u2.id: _u2.displayName},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
    );

    await callCenter.startOrJoinCall(
      roomId: 'D:${me.id}:${_u2.id}',
      kind: CallKind.audio,
    );
    await tester.pumpWidget(MaterialApp(home: CallScreen(callCenter: callCenter)));
    await tester.pump();

    await tester.tap(find.byKey(kCallQualityBadgeKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('通常ルート（低遅延）'), findsOneWidget);

    await tester.tap(find.text('閉じる'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await callCenter.leaveCurrentCall();
    callCenter.dispose();
    callRepo.dispose();
  });

  testWidgets('ロック画面からの応答時は接続完了までプライバシーカバーを表示し通話終了で解除する', (
    tester,
  ) async {
    final session = await _signedInSession(_u2);
    final me = session.currentUser!;
    final transport = _FakeSignalTransport();
    const callerId = 'caller-locked';
    final roomId = 'D:$callerId:${me.id}';
    final joinGate = Completer<void>();
    final callRepo = _DelayedJoinCallRepository(
      joinGate: joinGate,
      currentUserId: () => me.id,
      userNames: {callerId: _u1.displayName, me.id: me.displayName},
    );
    callRepo.seedActiveCall(
      ActiveCallInfo(
        callId: 'call:locked1',
        roomId: roomId,
        kind: CallKind.audio,
        startedBy: callerId,
        startedByName: _u1.displayName,
        startedAt: DateTime.now(),
        participantIds: const [callerId],
        roomKind: 'direct',
        roomName: '',
      ),
    );
    final pushService = CallPushService(
      onStartRinging: () {},
      onStopRinging: () {},
    );
    final callCenter = CallCenter(
      repository: callRepo,
      sessionFactory: () => _FakeMediaSession(initialSpeaker: false),
      session: session,
      transport: transport,
      pushService: pushService,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: IncomingCallOverlay(
          callCenter: callCenter,
          child: const Scaffold(body: Center(child: Text('チャット一覧'))),
        ),
      ),
    );
    await tester.pump();

    pushService.emitCallAction(
      NativeCallAction.tryFromMap({
        'action': 'accept',
        'callId': 'call:locked1',
        'roomId': roomId,
        'kind': 'audio',
        'fromLockScreen': 'true',
      })!,
    );

    // サーバー参加完了前（接続待ち中）は背面画面を隠すプライバシーカバーが表示されている
    await tester.pump();
    expect(callCenter.isLockScreenCallActive, isTrue);
    expect(find.byKey(kLockScreenCallCoverKey), findsOneWidget);

    // サーバー参加が完了し CallScreen へ遷移するとプライバシーカバーが外れて通話画面になる
    joinGate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(kCallScreenKey), findsOneWidget);
    expect(find.byKey(kLockScreenCallCoverKey), findsNothing);

    await callCenter.leaveCurrentCall();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(callCenter.isLockScreenCallActive, isFalse);

    callCenter.dispose();
    callRepo.dispose();
  });

  test('computeBitrateKbps はネイティブ(マイクロ秒)とWeb(ミリ秒)のタイムスタンプ単位を正しく kbps 換算する', () {
    // Android/iOS (isWeb: false): 3,000,000 us (= 3秒) で 9,000 bytes -> 24 kbps
    expect(
      computeBitrateKbps(
        bytesNow: 19000,
        bytesPrev: 10000,
        timestampNow: 1700003000000,
        timestampPrev: 1700000000000,
        isWeb: false,
      ),
      24,
    );
    // Android/iOS (isWeb: false): 3秒 で 150,000 bytes -> 400 kbps
    expect(
      computeBitrateKbps(
        bytesNow: 250000,
        bytesPrev: 100000,
        timestampNow: 6000000,
        timestampPrev: 3000000,
        isWeb: false,
      ),
      400,
    );
    // Web (isWeb: true): 3,000 ms (= 3秒) で 9,000 bytes -> 24 kbps
    expect(
      computeBitrateKbps(
        bytesNow: 19000,
        bytesPrev: 10000,
        timestampNow: 1700003000,
        timestampPrev: 1700000000,
        isWeb: true,
      ),
      24,
    );
    // 異常値・同値タイムスタンプは null
    expect(
      computeBitrateKbps(
        bytesNow: 100,
        bytesPrev: 200,
        timestampNow: 3000000,
        timestampPrev: 1000000,
        isWeb: false,
      ),
      isNull,
    );
    expect(
      computeBitrateKbps(
        bytesNow: 200,
        bytesPrev: 100,
        timestampNow: 1000000,
        timestampPrev: 1000000,
        isWeb: false,
      ),
      isNull,
    );
  });
}

class _DelayedJoinCallRepository extends InMemoryCallRepository {
  _DelayedJoinCallRepository({
    required this.joinGate,
    required super.currentUserId,
    super.userNames,
  });

  final Completer<void> joinGate;

  @override
  Future<CallJoinResult> joinCall({
    required String roomId,
    required CallKind kind,
  }) async {
    await joinGate.future;
    return super.joinCall(roomId: roomId, kind: kind);
  }
}
