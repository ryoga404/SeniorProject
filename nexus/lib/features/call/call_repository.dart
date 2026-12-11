import 'dart:async';

import 'call_models.dart';

/// チャット通話のバックエンド通信窓口。
///
/// 本番は [ApiCallRepository]、テストは [InMemoryCallRepository] を使う。
abstract class CallRepository {
  /// WebSocket 接続用のワンタイムチケットを発行する
  Future<WsTicket> issueWsTicket();

  /// ログイン中ユーザーが参加している全ルームのアクティブ通話一覧
  Future<List<ActiveCallInfo>> listActiveCalls();

  /// 指定ルームのアクティブ通話（無ければ null）
  Future<ActiveCallInfo?> roomCall(String roomId);

  /// 通話を開始または参加し、LiveKit の接続情報を取得する
  Future<CallJoinResult> joinCall({
    required String roomId,
    required CallKind kind,
  });

  /// 通話参加中の生存通知（heartbeat）。通話がまだ進行中なら true、終了済みなら false
  Future<bool> heartbeat(String roomId);

  /// 通話から退出する（最後の1人が抜けると通話終了）
  Future<bool> leaveCall(String roomId);

  /// 着信を拒否する（1対1は通話終了、グループは自身のみ拒否）
  Future<bool> declineCall(String roomId);

  /// スリープ時着信用プッシュトークンを登録する（Android FCM / 将来 iOS APNs VoIP 共通）
  Future<void> registerPushToken(PushRegistration registration) async {}

  /// ログアウト時に端末のプッシュトークンを解除する
  Future<void> unregisterPushToken(PushRegistration registration) async {}
}

/// テスト・オフライン検証向けのメモリ実装。
class InMemoryCallRepository implements CallRepository {
  InMemoryCallRepository({
    required this.currentUserId,
    this.userNames = const {},
    this.roomNames = const {},
    this.groupRoomIds = const {},
    this.wsUrl = 'wss://mock.local/prod',
    this.livekitUrl = 'wss://mock.livekit.local',
  });

  String Function() currentUserId;
  final Map<String, String> userNames;
  final Map<String, String> roomNames;
  final Set<String> groupRoomIds;
  final String wsUrl;
  final String livekitUrl;

  final Map<String, ActiveCallInfo> _activeByRoom = {};
  final List<PushRegistration> registeredPushTokens = [];
  final StreamController<CallSignalEvent> _events =
      StreamController<CallSignalEvent>.broadcast();
  int _seq = 0;

  /// テストでイベント発生を検証・転送するためのストリーム
  Stream<CallSignalEvent> get events => _events.stream;

  void seedActiveCall(ActiveCallInfo call) {
    _activeByRoom[call.roomId] = call;
  }

  @override
  Future<WsTicket> issueWsTicket() async {
    _seq++;
    return WsTicket(
      ticket: 'mock-ticket-$_seq',
      wsUrl: wsUrl,
      expiresInSeconds: 60,
    );
  }

  @override
  Future<List<ActiveCallInfo>> listActiveCalls() async {
    return _activeByRoom.values.toList();
  }

  @override
  Future<ActiveCallInfo?> roomCall(String roomId) async {
    return _activeByRoom[roomId];
  }

  @override
  Future<CallJoinResult> joinCall({
    required String roomId,
    required CallKind kind,
  }) async {
    final uid = currentUserId();
    final existing = _activeByRoom[roomId];
    if (existing == null) {
      _seq++;
      final isGroup = groupRoomIds.contains(roomId);
      final call = ActiveCallInfo(
        callId: 'call:mem-$_seq',
        roomId: roomId,
        kind: kind,
        startedBy: uid,
        startedByName: userNames[uid] ?? uid,
        startedAt: DateTime.now(),
        participantIds: [uid],
        roomKind: isGroup ? 'group' : 'direct',
        roomName: roomNames[roomId] ?? '',
      );
      _activeByRoom[roomId] = call;
      _events.add(CallSignalEvent(type: 'call.incoming', call: call));
      return CallJoinResult(
        call: call,
        livekitUrl: livekitUrl,
        token: 'mock-lk-token-$_seq',
        startedNew: true,
      );
    }

    final participants = [
      ...existing.participantIds,
      if (!existing.participantIds.contains(uid)) uid,
    ];
    final updated = existing.copyWith(participantIds: participants);
    _activeByRoom[roomId] = updated;
    _events.add(CallSignalEvent(type: 'call.updated', call: updated));
    return CallJoinResult(
      call: updated,
      livekitUrl: livekitUrl,
      token: 'mock-lk-token-${++_seq}',
      startedNew: false,
    );
  }

  @override
  Future<bool> heartbeat(String roomId) async => _activeByRoom.containsKey(roomId);

  @override
  Future<bool> leaveCall(String roomId) async {
    final uid = currentUserId();
    final existing = _activeByRoom[roomId];
    if (existing == null) return true;
    final remaining = [
      for (final p in existing.participantIds)
        if (p != uid) p,
    ];
    if (remaining.isEmpty) {
      _activeByRoom.remove(roomId);
      _events.add(
        CallSignalEvent(
          type: 'call.ended',
          callId: existing.callId,
          roomId: roomId,
          reason: 'completed',
        ),
      );
      return true;
    }
    final updated = existing.copyWith(participantIds: remaining);
    _activeByRoom[roomId] = updated;
    _events.add(CallSignalEvent(type: 'call.updated', call: updated));
    return false;
  }

  @override
  Future<bool> declineCall(String roomId) async {
    final uid = currentUserId();
    final existing = _activeByRoom[roomId];
    if (existing == null) return true;
    if (!existing.isGroup) {
      _activeByRoom.remove(roomId);
      _events.add(
        CallSignalEvent(
          type: 'call.declined',
          callId: existing.callId,
          roomId: roomId,
          declinedBy: uid,
        ),
      );
      _events.add(
        CallSignalEvent(
          type: 'call.ended',
          callId: existing.callId,
          roomId: roomId,
          reason: 'declined',
        ),
      );
      return true;
    }
    return false;
  }

  @override
  Future<void> registerPushToken(PushRegistration registration) async {
    registeredPushTokens.removeWhere(
      (r) => r.platform == registration.platform && r.token == registration.token,
    );
    registeredPushTokens.add(registration);
  }

  @override
  Future<void> unregisterPushToken(PushRegistration registration) async {
    registeredPushTokens.removeWhere(
      (r) => r.platform == registration.platform && r.token == registration.token,
    );
  }

  void dispose() {
    _events.close();
  }
}
