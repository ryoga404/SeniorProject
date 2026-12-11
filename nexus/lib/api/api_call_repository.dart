import '../features/call/call_models.dart';
import '../features/call/call_repository.dart';
import 'api_client.dart';

/// AWS HTTP API（`routes/call.py`）を使う [CallRepository] 実装。
class ApiCallRepository implements CallRepository {
  ApiCallRepository(this._client);

  final ApiClient _client;

  Never _rethrowCall(ApiException e) {
    throw CallException(e.message, code: e.code);
  }

  @override
  Future<WsTicket> issueWsTicket() async {
    try {
      final data = await _client.postJson('/chat/ws-ticket');
      return WsTicket(
        ticket: (data['ticket'] as String?) ?? '',
        wsUrl: (data['wsUrl'] as String?) ?? '',
        expiresInSeconds: (data['expiresIn'] as num?)?.toInt() ?? 60,
      );
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<List<ActiveCallInfo>> listActiveCalls() async {
    try {
      final data = await _client.getJson('/chat/calls/active');
      final raw = (data['calls'] as List?) ?? const [];
      return [
        for (final item in raw)
          if (item is Map<String, dynamic>) ActiveCallInfo.fromJson(item),
      ];
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<ActiveCallInfo?> roomCall(String roomId) async {
    try {
      final encoded = Uri.encodeComponent(roomId);
      final data = await _client.getJson('/chat/rooms/$encoded/call');
      final raw = data['activeCall'];
      if (raw is Map<String, dynamic>) {
        return ActiveCallInfo.fromJson(raw);
      }
      return null;
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<CallJoinResult> joinCall({
    required String roomId,
    required CallKind kind,
  }) async {
    try {
      final encoded = Uri.encodeComponent(roomId);
      final data = await _client.postJson(
        '/chat/rooms/$encoded/call/join',
        body: {'kind': kind.apiValue},
      );
      return CallJoinResult(
        call: ActiveCallInfo.fromJson(data['call'] as Map<String, dynamic>),
        livekitUrl: (data['livekitUrl'] as String?) ?? '',
        token: (data['token'] as String?) ?? '',
        startedNew: (data['startedNew'] as bool?) ?? false,
      );
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<bool> heartbeat(String roomId) async {
    try {
      final encoded = Uri.encodeComponent(roomId);
      final data = await _client.postJson('/chat/rooms/$encoded/call/heartbeat');
      return (data['active'] as bool?) ?? false;
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<bool> leaveCall(String roomId) async {
    try {
      final encoded = Uri.encodeComponent(roomId);
      final data = await _client.postJson('/chat/rooms/$encoded/call/leave');
      return (data['ended'] as bool?) ?? false;
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<bool> declineCall(String roomId) async {
    try {
      final encoded = Uri.encodeComponent(roomId);
      final data = await _client.postJson('/chat/rooms/$encoded/call/decline');
      return (data['ended'] as bool?) ?? false;
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<void> registerPushToken(PushRegistration registration) async {
    try {
      await _client.postJson('/chat/push-tokens', body: registration.toJson());
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }

  @override
  Future<void> unregisterPushToken(PushRegistration registration) async {
    try {
      await _client.deleteJson(
        '/chat/push-tokens',
        query: registration.toQuery(),
      );
    } on ApiException catch (e) {
      _rethrowCall(e);
    }
  }
}
