import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'chat_repository.dart';

/// グループチャットの丸いアイコン。画像を設定していればそれを、無ければグループのマークを出す。
///
/// [iconUpdatedAt] は、グループのアイコンを設定した最後の時刻（`ChatRoomInfo.iconUpdatedAt` /
/// `ChatRoomSummary.iconUpdatedAt`）。null なら未設定で、画像は読まない。
/// この時刻が変わったときだけ画像を読み直す（読んだ画像はメモリに持つので、一覧をスクロールしても
/// 何度もDBを読まない）。
class ChatGroupAvatar extends StatefulWidget {
  const ChatGroupAvatar({
    super.key,
    required this.repository,
    required this.roomId,
    required this.userId,
    required this.iconUpdatedAt,
    this.radius = 20,
  });

  final ChatRepository repository;
  final String roomId;

  /// 画像を読む人（グループの参加者）
  final String userId;
  final DateTime? iconUpdatedAt;
  final double radius;

  @override
  State<ChatGroupAvatar> createState() => _ChatGroupAvatarState();
}

class _ChatGroupAvatarState extends State<ChatGroupAvatar> {
  /// 「会話ID|設定時刻」→ 読み込み済みの画像
  static final Map<String, Uint8List> _cache = {};

  Uint8List? _icon;

  String? get _cacheKey {
    final stamp = widget.iconUpdatedAt;
    return stamp == null
        ? null
        : '${widget.roomId}|${stamp.microsecondsSinceEpoch}';
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(ChatGroupAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId) _icon = null;
    if (oldWidget.roomId != widget.roomId ||
        oldWidget.iconUpdatedAt != widget.iconUpdatedAt) {
      _sync();
    }
  }

  void _sync() {
    final key = _cacheKey;
    if (key == null) {
      _icon = null;
      return;
    }
    final cached = _cache[key];
    if (cached != null) {
      _icon = cached;
      return;
    }
    // 読み込めるまでは、前の画像（あれば）を出したままにする
    _load(key);
  }

  Future<void> _load(String key) async {
    try {
      final icon = await widget.repository.groupIcon(
        widget.roomId,
        userId: widget.userId,
      );
      if (icon == null) return;
      _cache[key] = icon;
      if (!mounted || _cacheKey != key) return;
      setState(() => _icon = icon);
    } catch (_) {
      // 読めなくても、グループのマークが出るだけ
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = widget.iconUpdatedAt == null ? null : _icon;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'グループのアイコン',
      child: icon == null
          ? CircleAvatar(
              radius: widget.radius,
              backgroundColor: scheme.secondaryContainer,
              foregroundColor: scheme.onSecondaryContainer,
              child: Icon(Icons.groups, size: widget.radius * 1.1),
            )
          : CircleAvatar(
              radius: widget.radius,
              backgroundImage: MemoryImage(icon),
            ),
    );
  }
}
