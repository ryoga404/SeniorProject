import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/user.dart';
import '../auth/user_avatar.dart';
import 'chat.dart';
import 'chat_center.dart';

/// テスト用のキー
const Key kChatNewButtonKey = ValueKey('chat_new_button');
const Key kChatInputKey = ValueKey('chat_input');
const Key kChatSendKey = ValueKey('chat_send');
const Key kChatSearchKey = ValueKey('chat_search');
const Key kChatBackKey = ValueKey('chat_back');

Key chatRoomTileKey(String roomId) => ValueKey('chat_room_$roomId');
Key chatUserTileKey(String userId) => ValueKey('chat_user_$userId');

/// この幅以上なら、会話一覧とメッセージ画面を左右に並べる。未満なら、どちらか一方を出す
const double kChatWideBreakpoint = 640;

/// 会話一覧の幅（横に並べるとき）
const double _kRoomListWidth = 320;

/// チャット画面（1対1のテキストチャット）。
///
/// 左に会話一覧、右に選んだ会話のメッセージを出す。幅が狭いときは、一覧と会話を切り替える。
/// 新しい会話は、右上の「新しい会話」からユーザーを選んで始める。
///
/// 新着は [ChatRepository.changes]（同じプロセス内の送信）と、[pollInterval] ごとの読み直し
/// （別の端末・プロセスからの送信）で拾う。[pollInterval] を省略すると読み直さない（テストでは省略する）。
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.chat,
    required this.user,
    required this.loadUsers,
    this.icons,
    this.initialRoomId,
    this.pollInterval,
  });

  final ChatCenter chat;

  /// ログイン中のユーザー
  final AppUser user;

  /// 会話の相手を選ぶためのユーザー一覧を読み込む（通常は `AuthRepository.allUsers`）
  final Future<List<AppUser>> Function() loadUsers;

  final UserIconCache? icons;

  /// 最初から開いておく会話（通知から開いたときなど）
  final String? initialRoomId;

  /// 会話一覧・メッセージを読み直す間隔。null なら読み直さない
  final Duration? pollInterval;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  Map<String, AppUser> _users = const {};
  List<ChatRoomSummary>? _rooms;
  String? _selectedRoomId;
  Timer? _timer;
  bool _loadingRooms = false;

  @override
  void initState() {
    super.initState();
    _selectedRoomId = widget.initialRoomId;
    widget.chat.repository.changes.addListener(_loadRooms);
    final interval = widget.pollInterval;
    if (interval != null) {
      _timer = Timer.periodic(interval, (_) => _loadRooms());
    }
    _loadUsers();
    _loadRooms();
  }

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 通知から別の会話を開き直したときは、その会話に切り替える
    if (widget.initialRoomId != oldWidget.initialRoomId &&
        widget.initialRoomId != null) {
      setState(() => _selectedRoomId = widget.initialRoomId);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.chat.repository.changes.removeListener(_loadRooms);
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await widget.loadUsers();
      if (!mounted) return;
      setState(() => _users = {for (final u in users) u.id: u});
    } catch (_) {
      // 読めなくても、相手の名前が「ユーザー」と出るだけで、チャットは使える
    }
  }

  Future<void> _loadRooms() async {
    if (_loadingRooms) return;
    _loadingRooms = true;
    try {
      final rooms = await widget.chat.repository.rooms(widget.user.id);
      if (!mounted) return;
      setState(() => _rooms = rooms);
    } catch (_) {
      if (mounted && _rooms == null) setState(() => _rooms = const []);
    } finally {
      _loadingRooms = false;
    }
  }

  AppUser? _partner(String partnerId) => _users[partnerId];

  String _partnerName(String partnerId) =>
      _partner(partnerId)?.displayName ?? 'ユーザー';

  Future<void> _startNewChat() async {
    // 相手の候補は最新のユーザー一覧から選ぶ（作成直後のユーザーも出るように読み直す）
    await _loadUsers();
    if (!mounted) return;
    final candidates = _users.values.where((u) => u.id != widget.user.id).toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final partner = await showDialog<AppUser>(
      context: context,
      builder: (_) => _NewChatDialog(candidates: candidates, icons: widget.icons),
    );
    if (partner == null || !mounted) return;
    try {
      final roomId = await widget.chat.repository.openDirectRoom(
        userId: widget.user.id,
        partnerId: partner.id,
      );
      if (!mounted) return;
      setState(() => _selectedRoomId = roomId);
    } on ChatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= kChatWideBreakpoint;
        final selected = _selectedRoomId;
        final conversation = selected == null
            ? null
            : _ChatConversation(
                key: ValueKey(selected),
                chat: widget.chat,
                user: widget.user,
                roomId: selected,
                resolvePartner: _resolvePartner,
                icons: widget.icons,
                pollInterval: widget.pollInterval,
                onBack:
                    wide ? null : () => setState(() => _selectedRoomId = null),
              );

        // 狭い画面で会話を開いているときは、会話側のヘッダーを使うので AppBar は出さない
        final showAppBar = wide || conversation == null;
        return Scaffold(
          backgroundColor: Colors.white,
          appBar: showAppBar
              ? AppBar(
                  title: const Text('チャット'),
                  actions: [
                    IconButton(
                      key: kChatNewButtonKey,
                      tooltip: '新しい会話',
                      icon: const Icon(Icons.edit_square),
                      onPressed: _startNewChat,
                    ),
                  ],
                )
              : null,
          body: wide
              ? Row(
                  children: [
                    SizedBox(width: _kRoomListWidth, child: _buildRoomList()),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: conversation ??
                          const Center(child: Text('会話を選んでください')),
                    ),
                  ],
                )
              : (conversation ?? _buildRoomList()),
        );
      },
    );
  }

  /// 会話の相手を、ユーザー一覧から引く（まだ読み込めていなければ null）
  Future<AppUser?> _resolvePartner(String roomId) async {
    final partnerId = await widget.chat.repository.partnerOf(
      roomId: roomId,
      userId: widget.user.id,
    );
    if (!_users.containsKey(partnerId)) await _loadUsers();
    return _users[partnerId];
  }

  Widget _buildRoomList() {
    final rooms = _rooms;
    if (rooms == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (rooms.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'まだ会話がありません\n右上の「新しい会話」から始められます',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: rooms.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) => _buildRoomTile(rooms[i]),
    );
  }

  Widget _buildRoomTile(ChatRoomSummary room) {
    final theme = Theme.of(context);
    final name = _partnerName(room.partnerId);
    final last = room.lastMessage;
    final mine = last.senderId == widget.user.id;
    final unread = room.unreadCount;
    return ListTile(
      key: chatRoomTileKey(room.roomId),
      selected: room.roomId == _selectedRoomId,
      leading: UserAvatar(
        userId: room.partnerId,
        name: name,
        cache: widget.icons,
        radius: 22,
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: unread > 0 ? FontWeight.bold : null),
      ),
      subtitle: Text(
        '${mine ? 'あなた: ' : ''}${chatPreview(last.body)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(_listTime(last.sentAt), style: theme.textTheme.bodySmall),
          if (unread > 0) ...[
            const SizedBox(height: 4),
            Container(
              key: ValueKey('chat_unread_${room.roomId}'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$unread',
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onPrimary,
                ),
              ),
            ),
          ],
        ],
      ),
      onTap: () => setState(() => _selectedRoomId = room.roomId),
    );
  }
}

/// 一覧に出す時刻。今日なら「13:05」、それ以外は「10/9」
String _listTime(DateTime t) {
  final now = DateTime.now();
  if (t.year == now.year && t.month == now.month && t.day == now.day) {
    return _hhmm(t);
  }
  return '${t.month}/${t.day}';
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 日付の区切りに出す文字（例: 2026年10月24日）
String _dayLabel(DateTime t) => '${t.year}年${t.month}月${t.day}日';

/// 新しい会話の相手を選ぶダイアログ。名前・番号・ロールで絞り込める
class _NewChatDialog extends StatefulWidget {
  const _NewChatDialog({required this.candidates, this.icons});

  final List<AppUser> candidates;
  final UserIconCache? icons;

  @override
  State<_NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends State<_NewChatDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final shown = [
      for (final u in widget.candidates)
        if (query.isEmpty ||
            u.displayName.toLowerCase().contains(query) ||
            (u.number ?? '').toLowerCase().contains(query) ||
            u.role.label.toLowerCase().contains(query))
          u,
    ];
    return AlertDialog(
      title: const Text('新しい会話'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              key: kChatSearchKey,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '名前・番号・ロールで検索',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? const Center(child: Text('該当するユーザーがいません'))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final u = shown[i];
                        return ListTile(
                          key: chatUserTileKey(u.id),
                          leading: UserAvatar(
                            userId: u.id,
                            name: u.displayName,
                            cache: widget.icons,
                            radius: 18,
                          ),
                          title: Text(u.displayName),
                          subtitle: Text(
                            u.number == null || u.number!.isEmpty
                                ? u.role.label
                                : '${u.role.label} ・ ${u.number}',
                          ),
                          onTap: () => Navigator.of(context).pop(u),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
      ],
    );
  }
}

/// 1つの会話のメッセージ画面。上に相手の名前、真ん中にメッセージ、下に入力欄。
///
/// 開いている間は、その会話の新着を読むたびに既読にし、その会話の通知（OSの通知を含む）を抑える。
/// 会話を切り替えるときは、呼び出し側が [key] に会話のIDを渡して作り直す。
class _ChatConversation extends StatefulWidget {
  const _ChatConversation({
    super.key,
    required this.chat,
    required this.user,
    required this.roomId,
    required this.resolvePartner,
    this.partner,
    this.icons,
    this.pollInterval,
    this.onBack,
  });

  final ChatCenter chat;
  final AppUser user;
  final String roomId;

  /// 相手。分かっていれば渡す（無ければ [resolvePartner] で調べる）
  final AppUser? partner;
  final Future<AppUser?> Function(String roomId) resolvePartner;
  final UserIconCache? icons;
  final Duration? pollInterval;

  /// 戻るボタンを押したとき。null なら戻るボタンを出さない（横に並べているとき）
  final VoidCallback? onBack;

  @override
  State<_ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<_ChatConversation> {
  final TextEditingController _controller = TextEditingController();
  final List<ChatMessage> _messages = [];
  AppUser? _partner;
  bool _loaded = false;
  bool _loading = false;
  bool _sending = false;
  String? _error;
  Timer? _timer;

  int get _lastId => _messages.isEmpty ? 0 : _messages.last.id;

  @override
  void initState() {
    super.initState();
    _partner = widget.partner;
    widget.chat.setActiveRoom(widget.roomId);
    widget.chat.repository.changes.addListener(_loadNew);
    final interval = widget.pollInterval;
    if (interval != null) {
      _timer = Timer.periodic(interval, (_) => _loadNew());
    }
    _loadPartner();
    _loadNew();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.chat.repository.changes.removeListener(_loadNew);
    widget.chat.clearActiveRoom(widget.roomId);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadPartner() async {
    try {
      final partner = await widget.resolvePartner(widget.roomId);
      if (!mounted) return;
      setState(() => _partner = partner);
    } catch (_) {
      // 名前が出ないだけで、メッセージのやり取りはできる
    }
  }

  /// 新着を読み込む。初回は新しい方から、以降は最後に見たメッセージより新しいものだけ
  Future<void> _loadNew() async {
    if (_loading || !mounted) return;
    _loading = true;
    try {
      final fetched = await widget.chat.repository.messages(
        widget.roomId,
        userId: widget.user.id,
        afterId: _loaded ? _lastId : null,
      );
      if (!mounted) return;
      final fromPartner = fetched.any((m) => m.senderId != widget.user.id);
      if (fetched.isNotEmpty || !_loaded || _error != null) {
        setState(() {
          _messages.addAll(fetched);
          _loaded = true;
          _error = null;
        });
      }
      // 相手のメッセージを見たら既読にする
      if (fromPartner) {
        unawaited(widget.chat.markRoomRead(widget.roomId));
      }
    } on ChatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && !_loaded) {
        setState(() => _error = 'メッセージを読み込めませんでした');
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    setState(() => _sending = true);
    // 送信を待つ間に入力欄を空にする。失敗したら元に戻す
    _controller.clear();
    try {
      await widget.chat.send(
        sender: widget.user,
        roomId: widget.roomId,
        body: text,
      );
      await _loadNew();
    } on ChatException catch (e) {
      if (!mounted) return;
      _controller.text = text;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      _controller.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('送信できませんでした。もう一度お試しください')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        const Divider(height: 1),
        Expanded(child: _buildMessages()),
        const Divider(height: 1),
        _buildInput(),
      ],
    );
  }

  Widget _buildHeader() {
    final theme = Theme.of(context);
    final partner = _partner;
    final name = partner?.displayName ?? 'ユーザー';
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 12),
      child: Row(
        children: [
          if (widget.onBack != null)
            IconButton(
              key: kChatBackKey,
              tooltip: '会話一覧へ',
              icon: const Icon(Icons.arrow_back),
              onPressed: widget.onBack,
            )
          else
            const SizedBox(width: 8),
          if (partner != null)
            UserAvatar(
              userId: partner.id,
              name: name,
              cache: widget.icons,
              radius: 18,
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                if (partner != null)
                  Text(
                    partner.role.label,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessages() {
    if (_error != null && _messages.isEmpty) {
      return Center(child: Text(_error!));
    }
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_messages.isEmpty) {
      return const Center(child: Text('メッセージを送って会話を始めましょう'));
    }
    // 最新を下に置くため、新しい順に並べて reverse で描く
    final newestFirst = _messages.reversed.toList();
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: newestFirst.length,
      itemBuilder: (context, i) {
        final message = newestFirst[i];
        final older = i + 1 < newestFirst.length ? newestFirst[i + 1] : null;
        final startsDay = older == null || !_sameDay(older.sentAt, message.sentAt);
        return Column(
          children: [
            if (startsDay) _DayDivider(label: _dayLabel(message.sentAt)),
            _MessageBubble(
              key: ValueKey('chat_message_${message.id}'),
              message: message,
              mine: message.senderId == widget.user.id,
            ),
          ],
        );
      },
    );
  }

  Widget _buildInput() {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              // 改行は Enter、送信は送信ボタンか Ctrl+Enter（日本語入力の確定の Enter で送信されないように）
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter, control: true):
                      _send,
                  const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                      _send,
                },
                child: TextField(
                  key: kChatInputKey,
                  controller: _controller,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: kMaxChatMessageLength,
                  buildCounter: (
                    _, {
                    required currentLength,
                    required isFocused,
                    required maxLength,
                  }) =>
                      null,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: 'メッセージを入力（Ctrl+Enter で送信）',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filled(
              key: kChatSendKey,
              tooltip: '送信',
              icon: const Icon(Icons.send),
              style: IconButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.colorScheme.onPrimary,
              ),
              onPressed: _sending ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}

class _DayDivider extends StatelessWidget {
  const _DayDivider({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        label,
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
      ),
    );
  }
}

/// メッセージの吹き出し。自分のものは右、相手のものは左に寄せる
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({super.key, required this.message, required this.mine});

  final ChatMessage message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.7,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment:
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: SelectableText(message.body),
              ),
              const SizedBox(height: 2),
              Text(
                _hhmm(message.sentAt),
                style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
