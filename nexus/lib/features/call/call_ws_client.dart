import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'call_models.dart';
import 'call_repository.dart';

/// リアルタイム通話シグナリング受信の抽象窓口（テスト時は偽ストリームに差し替える）。
abstract class CallSignalTransport {
  Stream<CallSignalEvent> get events;
  bool get isConnected;
  void start();
  void stop();
  void dispose();
}

/// API Gateway WebSocket API へ自動再接続・定期 ping 付きで接続するクライアント。
///
/// ping は DynamoDB のみを更新し Aurora Serverless v2 を起こさないため、
/// ログイン中のフォアグラウンドでは常時接続して即時着信ポップアップを受け取れる。
class WebSocketCallSignalTransport implements CallSignalTransport {
  WebSocketCallSignalTransport({
    required this.repository,
    this.onReconnected,
    this.pingInterval = const Duration(seconds: 45),
    this.pongTimeout = const Duration(seconds: 10),
    WebSocketChannel Function(Uri uri)? channelFactory,
  }) : _channelFactory = channelFactory ?? WebSocketChannel.connect;

  final CallRepository repository;
  final VoidCallback? onReconnected;
  final Duration pingInterval;
  final Duration pongTimeout;
  final WebSocketChannel Function(Uri uri) _channelFactory;

  final StreamController<CallSignalEvent> _controller =
      StreamController<CallSignalEvent>.broadcast();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _pongTimer;
  Timer? _reconnectTimer;

  bool _running = false;
  bool _disposed = false;
  bool _connected = false;
  bool _connecting = false;
  int _attempt = 0;

  @override
  Stream<CallSignalEvent> get events => _controller.stream;

  @override
  bool get isConnected => _connected;

  @override
  void start() {
    if (_disposed || _running) return;
    _running = true;
    _attempt = 0;
    unawaited(_connect());
  }

  @override
  void stop() {
    _running = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeChannel();
  }

  Future<void> _connect() async {
    if (!_running || _disposed || _connecting) return;
    _connecting = true;
    try {
      final ticket = await repository.issueWsTicket();
      if (!_running || _disposed) return;
      if (ticket.ticket.isEmpty || ticket.wsUrl.isEmpty) {
        _scheduleReconnect();
        return;
      }
      final channel = _channelFactory(ticket.connectUri);
      await channel.ready;
      if (!_running || _disposed) {
        unawaited(channel.sink.close());
        return;
      }
      _channel = channel;
      _connected = true;
      final wasReconnect = _attempt > 0;
      _attempt = 0;
      _startPing();
      _sub = channel.stream.listen(
        _onMessage,
        onError: (Object err, StackTrace st) {
          debugPrint('[通話WS] 受信エラー: $err');
          _handleDisconnect();
        },
        onDone: _handleDisconnect,
        cancelOnError: true,
      );
      if (wasReconnect) {
        onReconnected?.call();
      }
    } catch (e) {
      debugPrint('[通話WS] 接続失敗: $e');
      _handleDisconnect();
    } finally {
      _connecting = false;
    }
  }

  void _onMessage(dynamic raw) {
    if (_disposed || raw == null) return;
    _pongTimer?.cancel();
    _pongTimer = null;
    try {
      final dynamic decoded;
      if (raw is String) {
        decoded = jsonDecode(raw);
      } else if (raw is List<int>) {
        decoded = jsonDecode(utf8.decode(raw));
      } else {
        decoded = raw;
      }
      if (decoded is Map<String, dynamic>) {
        final ev = CallSignalEvent.tryParse(decoded);
        if (ev != null) {
          _controller.add(ev);
        }
      }
    } catch (e) {
      debugPrint('[通話WS] メッセージ解析失敗: $e');
    }
  }

  void _startPing() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(pingInterval, (_) {
      final ch = _channel;
      if (ch == null || !_connected) return;
      try {
        _pongTimer?.cancel();
        _pongTimer = Timer(pongTimeout, () {
          debugPrint('[通話WS] pong タイムアウトのため再接続します');
          _handleDisconnect();
        });
        ch.sink.add(jsonEncode({'action': 'ping'}));
      } catch (_) {
        _handleDisconnect();
      }
    });
  }

  void _handleDisconnect() {
    _closeChannel();
    if (_running && !_disposed) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (!_running || _disposed) return;
    _reconnectTimer?.cancel();
    final seconds = math.min(30, 1 << math.min(_attempt + 1, 5));
    _attempt++;
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      unawaited(_connect());
    });
  }

  void _closeChannel() {
    _connected = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _pongTimer?.cancel();
    _pongTimer = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        unawaited(ch.sink.close());
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    unawaited(_controller.close());
  }
}
