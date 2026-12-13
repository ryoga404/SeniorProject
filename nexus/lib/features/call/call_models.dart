import 'package:flutter/foundation.dart';

/// 通話の種別（音声のみ／ビデオあり）
enum CallKind {
  audio('audio'),
  video('video');

  const CallKind(this.apiValue);

  final String apiValue;

  bool get isVideo => this == CallKind.video;

  String get label => isVideo ? 'ビデオ通話' : '音声通話';

  static CallKind fromApi(String? value) {
    return value == 'video' ? CallKind.video : CallKind.audio;
  }
}

/// 通話関連の想定内エラー（そのまま画面に表示できる日本語メッセージを持つ）
class CallException implements Exception {
  const CallException(this.message, {this.code = 'CALL_ERROR'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// WebSocket 接続用の使い捨てチケット
@immutable
class WsTicket {
  const WsTicket({
    required this.ticket,
    required this.wsUrl,
    required this.expiresInSeconds,
  });

  final String ticket;
  final String wsUrl;
  final int expiresInSeconds;

  Uri get connectUri {
    final base = Uri.parse(wsUrl);
    return base.replace(
      queryParameters: {
        ...base.queryParameters,
        'ticket': ticket,
      },
    );
  }
}

/// チャットルームで進行中の通話情報
@immutable
class ActiveCallInfo {
  const ActiveCallInfo({
    required this.callId,
    required this.roomId,
    required this.kind,
    required this.startedBy,
    required this.startedByName,
    required this.startedAt,
    required this.participantIds,
    required this.roomKind,
    required this.roomName,
  });

  final String callId;
  final String roomId;
  final CallKind kind;
  final String startedBy;
  final String startedByName;
  final DateTime startedAt;
  final List<String> participantIds;
  final String roomKind;
  final String roomName;

  bool get isGroup => roomKind == 'group';

  /// ポップアップや通話画面の見出し（グループならグループ名、1対1なら発信者名）
  String get displayTitle {
    if (isGroup && roomName.trim().isNotEmpty) {
      return roomName.trim();
    }
    return startedByName.trim().isNotEmpty ? startedByName.trim() : startedBy;
  }

  ActiveCallInfo copyWith({
    List<String>? participantIds,
    CallKind? kind,
  }) {
    return ActiveCallInfo(
      callId: callId,
      roomId: roomId,
      kind: kind ?? this.kind,
      startedBy: startedBy,
      startedByName: startedByName,
      startedAt: startedAt,
      participantIds: participantIds ?? this.participantIds,
      roomKind: roomKind,
      roomName: roomName,
    );
  }

  factory ActiveCallInfo.fromJson(Map<String, dynamic> json) {
    final rawParticipants = (json['participantIds'] as List?) ?? const [];
    return ActiveCallInfo(
      callId: (json['callId'] as String?) ?? '',
      roomId: (json['roomId'] as String?) ?? '',
      kind: CallKind.fromApi(json['kind'] as String?),
      startedBy: (json['startedBy'] as String?) ?? '',
      startedByName: (json['startedByName'] as String?) ?? '',
      startedAt: DateTime.tryParse('${json['startedAt'] ?? ''}')?.toLocal() ??
          DateTime.now(),
      participantIds: [for (final p in rawParticipants) '$p'],
      roomKind: (json['roomKind'] as String?) ?? 'direct',
      roomName: (json['roomName'] as String?) ?? '',
    );
  }
}

/// 通話参加 API の返却値（LiveKit 接続先とトークンを含む）
@immutable
class CallJoinResult {
  const CallJoinResult({
    required this.call,
    required this.livekitUrl,
    required this.token,
    required this.startedNew,
  });

  final ActiveCallInfo call;
  final String livekitUrl;
  final String token;
  final bool startedNew;
}

/// WebSocket 経由で届くリアルタイム通話イベント
@immutable
class CallSignalEvent {
  const CallSignalEvent({
    required this.type,
    this.call,
    this.callId,
    this.roomId,
    this.reason,
    this.declinedBy,
    this.endedBy,
  });

  final String type;
  final ActiveCallInfo? call;
  final String? callId;
  final String? roomId;
  final String? reason;
  final String? declinedBy;
  final String? endedBy;

  static CallSignalEvent? tryParse(Map<String, dynamic> json) {
    final type = json['type'] as String?;
    if (type == null || type.isEmpty || type == 'pong') return null;
    final rawCall = json['call'];
    return CallSignalEvent(
      type: type,
      call: rawCall is Map<String, dynamic>
          ? ActiveCallInfo.fromJson(rawCall)
          : null,
      callId: json['callId'] as String?,
      roomId: json['roomId'] as String?,
      reason: json['reason'] as String?,
      declinedBy: json['declinedBy'] as String?,
      endedBy: json['endedBy'] as String?,
    );
  }
}

/// 通話の接続品質ランク
enum CallConnectionQuality {
  unknown('計測中'),
  excellent('良好'),
  good('標準'),
  poor('不安定');

  const CallConnectionQuality(this.label);

  final String label;
}

/// 実際の WebRTC 通信経路
enum CallTransportRoute {
  unknown('確認中'),
  udp('通常'),
  turn('迂回');

  const CallTransportRoute(this.shortLabel);

  final String shortLabel;

  String get detailLabel => switch (this) {
    CallTransportRoute.udp => '通常ルート（低遅延）',
    CallTransportRoute.turn => '迂回ルート（制限回線向け）',
    CallTransportRoute.unknown => '接続を確認中',
  };
}

/// 通話画面の診断 HUD へ表示するリアルタイム通信統計
@immutable
class CallConnectionMetrics {
  const CallConnectionMetrics({
    this.quality = CallConnectionQuality.unknown,
    this.route = CallTransportRoute.unknown,
    this.singlePeerConnection = true,
    this.audioJitterBufferMs,
    this.audioJitterMs,
    this.audioPacketsLost,
    this.audioKbps,
    this.videoFps,
    this.videoResolution,
    this.videoKbps,
    this.localVideoFps,
    this.localVideoResolution,
  });

  final CallConnectionQuality quality;
  final CallTransportRoute route;
  final bool singlePeerConnection;

  /// 音声ジッターバッファの平均保持遅延（ms）
  final int? audioJitterBufferMs;

  /// ネットワークジッター（ms）
  final int? audioJitterMs;

  /// 音声累積パケットロス数
  final int? audioPacketsLost;

  /// 音声受信ビットレート（kbps）
  final int? audioKbps;

  /// 映像受信 FPS
  final int? videoFps;

  /// 映像受信解像度（例: `640x360`）
  final String? videoResolution;

  /// 映像受信ビットレート（kbps）
  final int? videoKbps;

  /// 自分のカメラ送信 FPS
  final int? localVideoFps;

  /// 自分のカメラ送信解像度（例: `320x180`）
  final String? localVideoResolution;
}

/// 端末の着信プッシュ登録情報（Android FCM / 将来 iOS APNs VoIP 共通）。
@immutable
class PushRegistration {
  const PushRegistration({
    required this.token,
    required this.platform,
    required this.tokenType,
    this.environment = 'production',
    this.appId = '',
  });

  final String token;
  final String platform;
  final String tokenType;
  final String environment;
  final String appId;

  Map<String, Object?> toJson() => {
    'token': token,
    'platform': platform,
    'tokenType': tokenType,
    'environment': environment,
    if (appId.isNotEmpty) 'appId': appId,
  };

  Map<String, String> toQuery() => {
    'token': token,
    'platform': platform,
    'tokenType': tokenType,
  };

  static PushRegistration? tryFromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return null;
    final token = (raw['token'] as String?)?.trim() ?? '';
    final platform = (raw['platform'] as String?)?.trim() ?? '';
    final tokenType = (raw['tokenType'] as String?)?.trim() ?? '';
    if (token.isEmpty || platform.isEmpty || tokenType.isEmpty) return null;
    return PushRegistration(
      token: token,
      platform: platform,
      tokenType: tokenType,
      environment: (raw['environment'] as String?)?.trim() ?? 'production',
      appId: (raw['appId'] as String?)?.trim() ?? '',
    );
  }
}

/// ロック画面着信 UI / 通知 / CallKit からの応答・拒否アクション。
@immutable
class NativeCallAction {
  const NativeCallAction({
    required this.action,
    required this.callId,
    required this.roomId,
    required this.kind,
    this.fromLockScreen = false,
  });

  final String action;
  final String callId;
  final String roomId;
  final CallKind kind;
  final bool fromLockScreen;

  bool get isAccept => action == 'accept';

  static NativeCallAction? tryFromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return null;
    final action = (raw['action'] as String?)?.trim() ?? '';
    final roomId = (raw['roomId'] as String?)?.trim() ?? '';
    if (action.isEmpty || roomId.isEmpty) return null;
    final rawLock = raw['fromLockScreen'];
    return NativeCallAction(
      action: action,
      callId: (raw['callId'] as String?)?.trim() ?? '',
      roomId: roomId,
      kind: CallKind.fromApi(raw['kind'] as String?),
      fromLockScreen: rawLock == true || rawLock == 'true',
    );
  }
}
