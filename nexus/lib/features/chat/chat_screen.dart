import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_file_selector/flutter_web_file_selector.dart';

import '../auth/mono_form_theme.dart';
import '../auth/image_picker_service.dart';
import '../auth/user.dart';
import '../auth/user_avatar.dart';
import '../auth/user_profile_dialog.dart';
import '../application/application_mono.dart';
import '../call/call_center.dart';
import '../call/call_config.dart';
import '../call/call_models.dart';
import '../call/call_screen.dart';
import '../class_room/file_preview.dart';
import '../class_room/local_file_service.dart';
import '../settings/chat_settings.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'chat.dart';
import 'chat_center.dart';
import 'chat_group_avatar.dart';
import 'chat_group_dialog.dart';
import 'chat_online_avatar.dart';

/// この幅未満をスマホとみなす（Material の compact 幅。入力欄のショートカット案内を出さない）
const double _kChatPhoneWidth = 600;

/// テスト用のキー
const Key kChatNewButtonKey = ValueKey('chat_new_button');
const Key kChatInputKey = ValueKey('chat_input');
const Key kChatSendKey = ValueKey('chat_send');
const Key kChatSearchKey = ValueKey('chat_search');
const Key kChatBackKey = ValueKey('chat_back');
const Key kChatRoomMenuKey = ValueKey('chat_room_menu');
const Key kChatVoiceCallButtonKey = ValueKey('chat_voice_call_button');
const Key kChatVideoCallButtonKey = ValueKey('chat_video_call_button');
const Key kChatActiveCallBannerKey = ValueKey('chat_active_call_banner');
const Key kChatActiveCallJoinKey = ValueKey('chat_active_call_join');
const Key kChatHideMenuItemKey = ValueKey('chat_hide_menu_item');
const Key kChatHideConfirmKey = ValueKey('chat_hide_confirm');
const Key kChatImageButtonKey = ValueKey('chat_image_button');
const Key kChatImageRemoveKey = ValueKey('chat_image_remove');
const Key kChatPendingImageKey = ValueKey('chat_pending_image');
const Key kChatFileButtonKey = ValueKey('chat_file_button');
const Key kChatFileRemoveKey = ValueKey('chat_file_remove');
const Key kChatPendingFileKey = ValueKey('chat_pending_file');
const Key kChatEditBannerKey = ValueKey('chat_edit_banner');
const Key kChatEditCancelKey = ValueKey('chat_edit_cancel');
const Key kChatEditMenuItemKey = ValueKey('chat_edit_menu_item');
const Key kChatWithdrawMenuItemKey = ValueKey('chat_withdraw_menu_item');

/// 新しい会話ダイアログの、1対1とグループの切り替え・グループ名・作成ボタン、グループ会話のヘッダー
const Key kChatGroupToggleKey = ValueKey('chat_group_toggle');
const Key kChatGroupNameKey = ValueKey('chat_group_name');
const Key kChatGroupCreateKey = ValueKey('chat_group_create');
const Key kChatGroupHeaderKey = ValueKey('chat_group_header');

/// グループ会話のヘッダー（アイコン・名前）をタップしてグループ情報を開く部分
const Key kChatGroupInfoOpenKey = ValueKey('chat_group_info_open');

Key chatRoomTileKey(String roomId) => ValueKey('chat_room_$roomId');
Key chatUserTileKey(String userId) => ValueKey('chat_user_$userId');
Key chatMessageKey(int messageId) => ValueKey('chat_message_$messageId');
Key chatMessageMenuKey(int messageId) => ValueKey('chat_message_menu_$messageId');
Key chatImageKey(int messageId) => ValueKey('chat_image_$messageId');
Key chatFileKey(int messageId) => ValueKey('chat_file_$messageId');

/// 自分のメッセージの横に出る既読マーク（目のマーク）と、タップして開く既読者のポップアップ
Key chatReadMarkKey(int messageId) => ValueKey('chat_read_$messageId');
const Key kChatReadersDialogKey = ValueKey('chat_readers_dialog');
Key chatReaderTileKey(String userId) => ValueKey('chat_reader_$userId');

/// ファイルの大きさの表示（例: 512 B / 1.5 KB / 3.2 MB）
String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 会話の幅がこれ以上なら、ファイルをメッセージの右のビューで開く。これより狭いときは全画面で開く
const double kChatFileSplitMinWidth = 820;

/// この幅以上なら、会話一覧とメッセージ画面を左右に並べる。未満なら、どちらか一方を出す
const double kChatWideBreakpoint = 640;

/// 会話一覧の幅（横に並べるとき）
const double _kRoomListWidth = 320;

/// チャット画面（1対1とグループのチャット。画像の送信、送信後の編集・取り消しができる）。
///
/// 左に会話一覧、右に選んだ会話のメッセージを出す。幅が狭いときは、一覧と会話を切り替える。
/// 新しい会話は、右上の「新しい会話」からユーザーを選んで始める。
/// 会話一覧には、会話の相手の名前とアイコンを出す（自分の名前ではない）。
///
/// 新着・編集・送信取り消しは [ChatRepository.changes]（同じプロセス内の変更）と、[pollInterval] ごとの読み直し
/// （別の端末・プロセスからの変更）で拾う。[pollInterval] を省略すると読み直さない（テストでは省略する）。
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.chat,
    required this.user,
    required this.loadUsers,
    this.callCenter,
    this.loadProfile,
    this.icons,
    this.initialRoomId,
    this.pollInterval,
    this.imagePicker = const FilePickerImagePicker(),
    this.fileService = const FilePickerLocalFileService(),
    this.chatSettings,
  });

  final ChatCenter chat;

  /// チャットの個人設定（メッセージを送るキー）。省略すると既定（Shift+Enter で送信）。
  /// 画面の狭いスマホ表示では、この設定にかかわらず送信ボタンで送る
  final ChatSettings? chatSettings;

  /// 音声／ビデオ通話の窓口（省略すると通話ボタン・通話中バナーは出ない）
  final CallCenter? callCenter;

  /// 画像以外のファイルを選んで送る・受け取ったファイルを保存する端末側の窓口（テストでは偽物に差し替える）
  final LocalFileService fileService;

  /// 相手のアイコンを押したときのポップアップに、名前のふりがなを出すための個人情報の読み込み
  /// （通常は `AuthRepository.profile`）。省略するとふりがなは出ない
  final UserProfileLoader? loadProfile;

  /// ログイン中のユーザー
  final AppUser user;

  /// 会話の相手を選ぶためのユーザー一覧を読み込む（通常は `AuthRepository.allUsers`）
  final Future<List<AppUser>> Function() loadUsers;

  final UserIconCache? icons;

  /// 最初から開いておく会話（通知から開いたときなど）
  final String? initialRoomId;

  /// 会話一覧・メッセージを読み直す間隔。null なら読み直さない
  final Duration? pollInterval;

  /// 送る画像を端末から選ぶ窓口（テストでは偽物に差し替える）
  final ImagePickerService imagePicker;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  Map<String, AppUser> _users = const {};
  List<ChatRoomSummary>? _rooms;
  String? _selectedRoomId;
  Timer? _timer;
  bool _loadingRooms = false;

  /// 会話画面のキー。GlobalKey にすることで、画面幅が変わって配置が切り替わっても、
  /// 入力中の文章や添付などを保ったまま移せる。会話を切り替えると作り直す
  GlobalKey? _conversationKey;
  String? _conversationKeyRoomId;

  Key _conversationKeyFor(String roomId) {
    if (_conversationKeyRoomId != roomId) {
      _conversationKeyRoomId = roomId;
      _conversationKey = GlobalKey();
    }
    return _conversationKey!;
  }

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

  /// 確認のうえで、会話を自分の一覧から消す
  Future<void> _hideRoom(String roomId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('チャットを削除'),
        content: const Text(
          '自分の一覧からこのチャットを削除しますか？\n'
          '相手の画面には残ります。新しいメッセージが届くと、再び表示されます。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: kChatHideConfirmKey,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.chat.hideRoom(roomId, userId: widget.user.id);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('削除できませんでした。もう一度お試しください')),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      if (_selectedRoomId == roomId) _selectedRoomId = null;
      _rooms = _rooms?.where((r) => r.roomId != roomId).toList();
    });
  }

  /// ユーザーの表示名（まだ一覧に無いときは「ユーザー」）
  String _userName(String userId) => _users[userId]?.displayName ?? 'ユーザー';

  AppUser? _partner(String partnerId) => _users[partnerId];

  Future<void> _startNewChat() async {
    // 相手の候補は最新のユーザー一覧から選ぶ（作成直後のユーザーも出るように読み直す）
    await _loadUsers();
    if (!mounted) return;
    final candidates = _users.values.where((u) => u.id != widget.user.id).toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final result = await showDialog<_NewChatResult>(
      context: context,
      builder: (_) => _NewChatDialog(
        candidates: candidates,
        icons: widget.icons,
        chat: widget.chat,
      ),
    );
    if (result == null || !mounted) return;
    try {
      final repository = widget.chat.repository;
      final partner = result.partner;
      final roomId = partner != null
          ? await repository.openDirectRoom(
              userId: widget.user.id,
              partnerId: partner.id,
            )
          : await repository.createGroupRoom(
              creatorId: widget.user.id,
              name: result.groupName,
              memberIds: result.memberIds,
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
                key: _conversationKeyFor(selected),
                chat: widget.chat,
                callCenter: widget.callCenter,
                user: widget.user,
                roomId: selected,
                resolveRoom: _resolveRoom,
                userOf: (id) => _users[id],
                loadProfile: widget.loadProfile,
                icons: widget.icons,
                pollInterval: widget.pollInterval,
                imagePicker: widget.imagePicker,
                fileService: widget.fileService,
                chatSettings: widget.chatSettings,
                loadUsers: widget.loadUsers,
                onBack:
                    wide ? null : () => setState(() => _selectedRoomId = null),
                onHide: () => _hideRoom(selected),
                // グループから退出したら、会話を閉じて一覧に戻る（広い画面でも選択を解除する）
                onLeft: () {
                  setState(() => _selectedRoomId = null);
                  _loadRooms();
                },
              );

        final shellEmbedded = MobileShellHost.isEmbedded(context);
        // 狭い画面で会話を開いているときや、外側単一シェル内の一覧時は重複するヘッダーを出さない
        final showHeader = wide || (conversation == null && !shellEmbedded);
        final showMobileNewFab = !wide && conversation == null && shellEmbedded;
        final content = wide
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
            : (conversation ?? _buildRoomList(bottomInset: showMobileNewFab ? 80 : 0));
        return PopScope(
          canPop: wide || _selectedRoomId == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !wide && _selectedRoomId != null) {
              setState(() => _selectedRoomId = null);
            }
          },
          child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            floatingActionButton: showMobileNewFab
                ? FloatingActionButton(
                    key: kChatNewButtonKey,
                    tooltip: '新しい会話',
                    onPressed: _startNewChat,
                    child: const Icon(Icons.edit_square),
                  )
                : null,
            body: showHeader
                ? SafeArea(
                    child: Column(
                      children: [
                        _buildHeader(),
                        _buildFullScreenPermissionBanner(),
                        Expanded(child: content),
                      ],
                    ),
                  )
                : SafeArea(
                    top: !shellEmbedded,
                    bottom: false,
                    child: Column(
                      children: [
                        _buildFullScreenPermissionBanner(),
                        Expanded(child: content),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _buildFullScreenPermissionBanner() {
    final center = widget.callCenter;
    if (center == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: center,
      builder: (context, _) {
        if (!center.needsFullScreenCallPermission) {
          return const SizedBox.shrink();
        }
        final r = center.sleepCallReadiness;
        final missing = <String>[
          if (!r.notificationsEnabled) '通知',
          if (!r.fullScreenIntentAllowed) '全画面通知',
          if (!r.ignoringBatteryOptimizations) 'バッテリー制限なし',
        ];
        final label = missing.isEmpty
            ? 'スリープ中に着信画面を表示するにはアプリ権限を許可してください'
            : 'スリープ着信には「${missing.join('・')}」の許可が必要です';
        final dark = Theme.of(context).brightness == Brightness.dark;
        final bg = dark ? const Color(0xFF332712) : const Color(0xFFFFF8E1);
        final accent = dark ? const Color(0xFFFBBF24) : const Color(0xFFE65100);
        final fg = dark ? const Color(0xFFFEF3C7) : const Color(0xFF4E342E);
        return Material(
          color: bg,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.notifications_active_outlined,
                  size: 18,
                  color: accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 12, color: fg),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: accent),
                  onPressed: () =>
                      unawaited(center.openFullScreenCallPermissionSettings()),
                  child: const Text('設定を開く'),
                ),
                IconButton(
                  tooltip: '閉じる',
                  iconSize: 18,
                  color: fg,
                  visualDensity: VisualDensity.compact,
                  onPressed: center.dismissFullScreenCallPermissionNotice,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    final p = MonoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Icon(Icons.chat_bubble_outline, color: p.ink),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'チャット',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: p.ink,
              ),
            ),
          ),
          IconButton(
            key: kChatNewButtonKey,
            tooltip: '新しい会話',
            icon: Icon(Icons.edit_square, color: p.ink),
            onPressed: _startNewChat,
          ),
        ],
      ),
    );
  }

  /// 会話の情報（種類・グループ名・参加者）を読む。参加者のうちユーザー一覧に無い人がいれば、一覧を読み直す
  Future<ChatRoomInfo> _resolveRoom(String roomId) async {
    final info = await widget.chat.repository.roomInfo(
      roomId,
      userId: widget.user.id,
    );
    if (info.memberIds.any((id) => !_users.containsKey(id))) {
      await _loadUsers();
    }
    return info;
  }

  Widget _buildRoomList({double bottomInset = 0}) {
    final rooms = _rooms;
    if (rooms == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (rooms.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'まだ会話がありません\n「新しい会話」から始められます',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.only(bottom: bottomInset),
      itemCount: rooms.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) => _buildRoomTile(rooms[i]),
    );
  }

  Widget _buildRoomTile(ChatRoomSummary room) {
    final theme = Theme.of(context);
    // 一覧に出すのは、1対1なら会話の相手（自分ではない）の名前とアイコン、グループならグループ名
    final isGroup = room.isGroup;
    final name = isGroup ? room.name : _userName(room.partnerId);
    final last = room.lastMessage;
    final mine = last.senderId == widget.user.id;
    final unread = room.unreadCount;
    // グループでは、最後のメッセージが誰の発言かも出す
    final speaker = mine ? 'あなた' : (isGroup ? _userName(last.senderId) : null);
    final preview = chatMessagePreview(last);
    return ListTile(
      key: chatRoomTileKey(room.roomId),
      selected: room.roomId == _selectedRoomId,
      leading: isGroup
          ? ChatGroupAvatar(
              repository: widget.chat.repository,
              roomId: room.roomId,
              userId: widget.user.id,
              iconUpdatedAt: room.iconUpdatedAt,
              radius: 22,
            )
          : ChatOnlineAvatar(
              chat: widget.chat,
              userId: room.partnerId,
              child: UserAvatarButton(
                userId: room.partnerId,
                name: name,
                role: _partner(room.partnerId)?.role,
                loadProfile: widget.loadProfile,
                icons: widget.icons,
                radius: 22,
              ),
            ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: unread > 0 ? FontWeight.bold : null),
      ),
      subtitle: Text(
        speaker == null ? preview : '$speaker: $preview',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      // 文字を大きくしても ListTile の高さからはみ出ないよう、入りきらないときだけ縮める
      trailing: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(_listTime(last.sentAt), style: theme.textTheme.bodySmall),
            if (unread > 0) ...[
              const SizedBox(height: 4),
              Container(
                key: ValueKey('chat_unread_${room.roomId}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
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
      ),
      onTap: () => setState(() => _selectedRoomId = room.roomId),
      onLongPress: () => _hideRoom(room.roomId),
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

/// 「新しい会話」ダイアログの選択結果。
/// 1対1なら [partner]、グループなら、[groupName] と参加する人の [memberIds]（自分を除く）
class _NewChatResult {
  const _NewChatResult.direct(this.partner)
      : groupName = '',
        memberIds = const [];

  const _NewChatResult.group({required this.groupName, required this.memberIds})
      : partner = null;

  final AppUser? partner;
  final String groupName;
  final List<String> memberIds;
}

/// 新しい会話を始めるダイアログ。名前・番号・ロールで絞り込める。
///
/// 「1対1」では相手をタップするだけで始められる。「グループ」ではグループ名を入れ、
/// 自分のほかに [kMinChatGroupOtherMembers] 人以上を選んで「作成」を押す
class _NewChatDialog extends StatefulWidget {
  const _NewChatDialog({
    required this.candidates,
    required this.chat,
    this.icons,
  });

  final List<AppUser> candidates;
  final ChatCenter chat;
  final UserIconCache? icons;

  @override
  State<_NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends State<_NewChatDialog> {
  String _query = '';

  /// グループを作るモードか。グループ名と、選んだ人のユーザーID
  bool _group = false;
  final TextEditingController _name = TextEditingController();
  final Set<String> _selected = {};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canCreate =>
      _name.text.trim().isNotEmpty &&
      _selected.length >= kMinChatGroupOtherMembers;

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
    final theme = Theme.of(context);
    final compact = isCompactViewport(context);
    return ResponsiveMonoDialog(
      title: const Text('新しい会話'),
      desktopWidth: 420,
      desktopMaxHeight: 460,
      body: Column(
        children: [
          SegmentedButton<bool>(
            key: kChatGroupToggleKey,
            showSelectedIcon: false,
            segments: const [
              ButtonSegment<bool>(
                value: false,
                label: Text('1対1'),
                icon: Icon(Icons.person_outline),
              ),
              ButtonSegment<bool>(
                value: true,
                label: Text('グループ'),
                icon: Icon(Icons.groups_outlined),
              ),
            ],
            selected: {_group},
            onSelectionChanged: (selection) =>
                setState(() => _group = selection.first),
          ),
          const SizedBox(height: 8),
          if (_group) ...[
            TextField(
              key: kChatGroupNameKey,
              controller: _name,
              maxLength: kMaxChatGroupNameLength,
              decoration: const InputDecoration(
                labelText: 'グループ名',
                border: OutlineInputBorder(),
                isDense: true,
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            key: kChatSearchKey,
            autofocus: !compact,
            decoration: const InputDecoration(
              hintText: '名前・番号・ロールで検索',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          if (_group)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '自分のほかに$kMinChatGroupOtherMembers人以上を選んでください'
                  '（${_selected.length}人選択中）',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: shown.isEmpty
                ? const Center(child: Text('該当するユーザーがいません'))
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final u = shown[i];
                      final avatar = ChatOnlineAvatar(
                        chat: widget.chat,
                        userId: u.id,
                        child: UserAvatar(
                          userId: u.id,
                          name: u.displayName,
                          cache: widget.icons,
                          radius: 18,
                        ),
                      );
                      final subtitle = Text(
                        u.number == null || u.number!.isEmpty
                            ? u.role.label
                            : '${u.role.label} ・ ${u.number}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                      if (_group) {
                        return CheckboxListTile(
                          key: chatUserTileKey(u.id),
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          controlAffinity: ListTileControlAffinity.leading,
                          secondary: avatar,
                          title: Text(
                            u.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: subtitle,
                          value: _selected.contains(u.id),
                          onChanged: (checked) => setState(() {
                            if (checked == true) {
                              _selected.add(u.id);
                            } else {
                              _selected.remove(u.id);
                            }
                          }),
                        );
                      }
                      return ListTile(
                        key: chatUserTileKey(u.id),
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        leading: avatar,
                        title: Text(
                          u.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: subtitle,
                        onTap: () => Navigator.of(context)
                            .pop(_NewChatResult.direct(u)),
                      );
                    },
                  ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        if (_group)
          FilledButton(
            key: kChatGroupCreateKey,
            onPressed: _canCreate
                ? () => Navigator.of(context).pop(
                      _NewChatResult.group(
                        groupName: _name.text.trim(),
                        memberIds: _selected.toList(),
                      ),
                    )
                : null,
            child: const Text('作成'),
          ),
      ],
    );
  }
}

/// 1つの会話のメッセージ画面。上に相手の名前、真ん中にメッセージ、下に入力欄。
///
/// 入力欄の上には、画像・ファイルの添付のボタンがある。
/// 自分のメッセージは、横のメニューから編集・送信取り消しができる（編集中は入力欄にそのメッセージが入る）。
///
/// 開いている間は、その会話の新着を読むたびに既読にし、その会話の通知（OSの通知を含む）を抑える。
/// 会話を切り替えるときは、呼び出し側が [key] に会話のIDを渡して作り直す。
class _ChatConversation extends StatefulWidget {
  const _ChatConversation({
    super.key,
    required this.chat,
    required this.user,
    required this.roomId,
    required this.resolveRoom,
    required this.userOf,
    required this.imagePicker,
    required this.fileService,
    required this.loadUsers,
    required this.onHide,
    this.callCenter,
    this.loadProfile,
    this.icons,
    this.pollInterval,
    this.onBack,
    this.onLeft,
    this.chatSettings,
  });

  final LocalFileService fileService;

  /// メッセージを送るキーの個人設定（省略すると Shift+Enter で送信）
  final ChatSettings? chatSettings;

  final ChatCenter chat;
  final CallCenter? callCenter;
  final AppUser user;
  final String roomId;

  /// 会話の情報（種類・グループ名・参加者）を調べる
  final Future<ChatRoomInfo> Function(String roomId) resolveRoom;

  /// ユーザー一覧から名前を引く（まだ読み込めていない人は null）
  final AppUser? Function(String userId) userOf;
  final ImagePickerService imagePicker;

  /// グループ情報ポップアップで、メンバーの名前を引く・招待する人を選ぶためのユーザー一覧の読み込み
  final Future<List<AppUser>> Function() loadUsers;
  final UserProfileLoader? loadProfile;
  final UserIconCache? icons;
  final Duration? pollInterval;

  /// 戻るボタンを押したとき。null なら戻るボタンを出さない（横に並べているとき）
  final VoidCallback? onBack;

  /// メニューで「チャットを削除」を選んだとき
  final VoidCallback onHide;

  /// グループから退出したとき。呼び出し側はこの会話を閉じて一覧に戻る
  final VoidCallback? onLeft;

  @override
  State<_ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<_ChatConversation> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final List<ChatMessage> _messages = [];

  /// メッセージID → 画像（読み込み中・読み込み済み）。同じ画像を何度も読まないように持っておく
  final Map<int, Future<ChatImage?>> _imageFutures = {};
  ChatRoomInfo? _info;

  /// グループから外されて、この会話を開けなくなったか
  bool _removed = false;
  bool _loaded = false;
  bool _loading = false;
  bool _sending = false;
  String? _error;
  Timer? _timer;

  /// 送る前に選んだ画像
  ChatImage? _pendingImage;

  /// 送る前に選んだ画像以外のファイル（画像とは同時に送れない）
  ChatFile? _pendingFile;

  /// 右のビューで開いているファイルつきメッセージと、その中身（読み込み中のFuture）
  ChatMessage? _viewing;
  Future<ChatFile?>? _viewingFile;

  /// 直近の描画で、右のビューを並べられる幅だったか
  bool _splitView = false;

  /// 編集中のメッセージ。null なら新しいメッセージを書いている
  ChatMessage? _editing;

  /// 編集を始める前に入力欄に書いていた下書き（編集を終えたら戻す）
  String _draft = '';

  /// ここまでに見た、いちばん新しい編集・取り消しの時刻。これより後の変更だけを取りに行く
  DateTime _editMark = DateTime.fromMillisecondsSinceEpoch(0);

  /// 参加者ごとの「最後に読んだメッセージID」（ユーザーID → メッセージID）。既読マーク（目）用
  Map<String, int> _reads = const {};
  bool _loadingReads = false;

  int get _lastId => _messages.isEmpty ? 0 : _messages.last.id;

  @override
  void initState() {
    super.initState();
    widget.chatSettings?.addListener(_onChatSettingsChanged);
    widget.chat.setActiveRoom(widget.roomId);
    unawaited(widget.callCenter?.refreshRoomCall(widget.roomId));
    widget.chat.repository.changes.addListener(_loadNew);
    widget.chat.repository.changes.addListener(_loadRoom);
    widget.chat.repository.changes.addListener(_loadReads);
    final interval = widget.pollInterval;
    if (interval != null) {
      _timer = Timer.periodic(interval, (_) {
        _loadNew();
        // グループ名・メンバー・アイコンの変更（他の端末からのものも）を拾う
        _loadRoom();
        // 相手が読んだかどうか（既読マーク）を拾う
        _loadReads();
        // WebSocket が切れていた場合でも進行中の通話バナーを拾えるように同期する
        unawaited(widget.callCenter?.refreshRoomCall(widget.roomId));
      });
    }
    _loadRoom();
    _loadNew();
    _loadReads();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.chat.repository.changes.removeListener(_loadNew);
    widget.chat.repository.changes.removeListener(_loadRoom);
    widget.chat.repository.changes.removeListener(_loadReads);
    widget.chatSettings?.removeListener(_onChatSettingsChanged);
    widget.chat.clearActiveRoom(widget.roomId);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// 送信キーの設定が変わったとき、入力欄のヒントを更新する
  void _onChatSettingsChanged() {
    if (mounted) setState(() {});
  }

  /// 参加者ごとの既読位置を読む。読めなくても、既読マークが出ないだけでチャットは使える
  Future<void> _loadReads() async {
    if (_loadingReads || !mounted) return;
    _loadingReads = true;
    try {
      final reads = await widget.chat.repository.readPositions(
        widget.roomId,
        userId: widget.user.id,
      );
      if (!mounted) return;
      if (!mapEquals(reads, _reads)) setState(() => _reads = reads);
    } catch (_) {
      // 既読マークが出ないだけ
    } finally {
      _loadingReads = false;
    }
  }

  /// [message]（自分が送ったもの）を読んだ人のユーザーID。自分は含めない。
  /// 参加者の並び順（会話の情報があれば）で返す
  List<String> _readersOf(ChatMessage message) {
    if (message.isDeleted) return const [];
    final order = _info?.memberIds ?? _reads.keys.toList();
    return [
      for (final id in order)
        if (id != widget.user.id && (_reads[id] ?? 0) >= message.id) id,
    ];
  }

  /// 既読者の一覧をポップアップで見せる
  Future<void> _showReaders(List<String> readerIds) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: kChatReadersDialogKey,
        title: Text('既読 ${readerIds.length}人'),
        content: SizedBox(
          width: 320,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final id in readerIds)
                ListTile(
                  key: chatReaderTileKey(id),
                  contentPadding: EdgeInsets.zero,
                  leading: ChatOnlineAvatar(
                    chat: widget.chat,
                    userId: id,
                    child: UserAvatar(
                      userId: id,
                      name: widget.userOf(id)?.displayName ?? 'ユーザー',
                      cache: widget.icons,
                      radius: 18,
                    ),
                  ),
                  title: Text(
                    widget.userOf(id)?.displayName ?? 'ユーザー',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadRoom() async {
    try {
      final info = await widget.resolveRoom(widget.roomId);
      if (!mounted) return;
      setState(() => _info = info);
    } on ChatRoomAccessException {
      // グループから外された（会話が開けなくなった）
      if (mounted && !_removed) setState(() => _removed = true);
    } catch (_) {
      // 名前が出ないだけで、メッセージのやり取りはできる
    }
  }

  void _trackEdits(Iterable<ChatMessage> messages) {
    for (final m in messages) {
      for (final at in [m.editedAt, m.deletedAt]) {
        if (at != null && at.isAfter(_editMark)) _editMark = at;
      }
    }
  }

  /// 新着と、相手の編集・取り消しを読み込む。初回は新しい方から読み込む
  Future<void> _loadNew() async {
    if (_loading || !mounted) return;
    _loading = true;
    try {
      final repository = widget.chat.repository;
      final fetched = await repository.messages(
        widget.roomId,
        userId: widget.user.id,
        afterId: _loaded ? _lastId : null,
      );
      // 新着を先に足してから変更を当てる（取得順にかかわらず最新の状態を残す）
      final edited = _loaded
          ? await repository.editedMessages(
              widget.roomId,
              userId: widget.user.id,
              after: _editMark,
            )
          : const <ChatMessage>[];
      if (!mounted) return;
      _trackEdits(fetched);
      _trackEdits(edited);
      final fromPartner = fetched.any((m) => m.senderId != widget.user.id);
      if (fetched.isNotEmpty ||
          edited.isNotEmpty ||
          !_loaded ||
          _error != null) {
        setState(() {
          _messages.addAll(fetched);
          for (final m in edited) {
            _replaceMessage(m);
          }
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

  void _replaceMessage(ChatMessage message) {
    final index = _messages.indexWhere((m) => m.id == message.id);
    if (index >= 0) _messages[index] = message;
  }

  Future<ChatImage?> _imageFor(int messageId) {
    return _imageFutures.putIfAbsent(
      messageId,
      () => widget.chat.repository
          .image(messageId, userId: widget.user.id)
          .then<ChatImage?>((image) => image, onError: (_) => null),
    );
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ---- 送信・編集 ----

  Future<void> _send() async {
    if (_sending) return;
    final editing = _editing;
    if (editing != null) return _saveEdit(editing);

    final text = _controller.text;
    final image = _pendingImage;
    final file = _pendingFile;
    if (text.trim().isEmpty && image == null && file == null) return;
    setState(() {
      _sending = true;
      _pendingImage = null;
      _pendingFile = null;
    });
    // 送信を待つ間に入力欄を空にする。失敗したら元に戻す
    _controller.clear();
    try {
      await widget.chat.send(
        sender: widget.user,
        roomId: widget.roomId,
        body: text,
        image: image,
        file: file,
      );
      await _loadNew();
    } on ChatException catch (e) {
      if (!mounted) return;
      _controller.text = text;
      setState(() {
        _pendingImage = image;
        _pendingFile = file;
      });
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _controller.text = text;
      setState(() {
        _pendingImage = image;
        _pendingFile = file;
      });
      _showMessage('送信できませんでした。もう一度お試しください');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 入力欄で使う送信キー。画面の狭いスマホ表示では設定にかかわらず、以前どおり Shift+Enter
  /// （外付けキーボード用）のままにする。スマホでは送信ボタンで送るのが基本
  ChatSendKey _effectiveSendKey() {
    if (MediaQuery.sizeOf(context).width < _kChatPhoneWidth) {
      return ChatSendKey.shiftEnter;
    }
    return widget.chatSettings?.sendKey ?? ChatSendKey.shiftEnter;
  }

  /// 入力欄で Enter を押したときの扱い。設定した送信キーの組み合わせなら送信し、
  /// それ以外は何もせず（[KeyEventResult.ignored]）、あとは入力欄に任せて改行させる。
  ///
  /// 日本語入力の変換中（変換の確定の Enter）は、送信せず入力方式に任せる。
  /// Enter で送信する設定でも、確定のつもりの Enter で送信されてしまわないようにするため
  KeyEventResult _onInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final composing = _controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    // Ctrl / Alt / Cmd を併せて押した Enter は、ここでは扱わない
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final shift = keyboard.isShiftPressed;
    final sendsOnThisPress = switch (_effectiveSendKey()) {
      ChatSendKey.enter => !shift,
      ChatSendKey.shiftEnter => shift,
    };
    if (!sendsOnThisPress) return KeyEventResult.ignored;
    unawaited(_send());
    return KeyEventResult.handled;
  }

  void _startEdit(ChatMessage message) {
    if (_sending) return;
    setState(() {
      // すでに別のメッセージを編集中なら、最初の下書きを残す
      if (_editing == null) _draft = _controller.text;
      _editing = message;
      _pendingImage = null;
      _pendingFile = null;
      _controller.value = TextEditingValue(
        text: message.body,
        selection: TextSelection.collapsed(offset: message.body.length),
      );
    });
    _focusNode.requestFocus();
  }

  void _endEdit() {
    setState(() {
      _editing = null;
      _controller.value = TextEditingValue(
        text: _draft,
        selection: TextSelection.collapsed(offset: _draft.length),
      );
      _draft = '';
    });
  }

  Future<void> _saveEdit(ChatMessage message) async {
    setState(() => _sending = true);
    try {
      final updated = await widget.chat.edit(
        sender: widget.user,
        messageId: message.id,
        body: _controller.text,
      );
      if (!mounted) return;
      setState(() => _replaceMessage(updated));
      _endEdit();
    } on ChatException catch (e) {
      _showMessage(e.message);
    } catch (_) {
      _showMessage('保存できませんでした。もう一度お試しください');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _withdrawMessage(ChatMessage message) async {
    if (_sending || message.isDeleted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('送信を取り消す'),
        content: const Text('このメッセージの送信を取り消しますか？相手の画面からも非表示になります。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('送信を取り消す'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _sending = true);
    try {
      final updated = await widget.chat.withdraw(
        sender: widget.user,
        messageId: message.id,
      );
      if (!mounted) return;
      setState(() {
        _replaceMessage(updated);
        _imageFutures.remove(message.id);
        if (_viewing?.id == message.id) {
          _viewing = null;
          _viewingFile = null;
        }
        if (_editing?.id == message.id) {
          _editing = null;
          _draft = '';
          _controller.clear();
        }
      });
    } on ChatException catch (e) {
      _showMessage(e.message);
    } catch (_) {
      _showMessage('送信を取り消せませんでした。もう一度お試しください');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // ---- 画像・装飾 ----

  Future<void> _pickImage() async {
    await _attachImage(widget.imagePicker.pickImage);
  }

  /// [pick] で選ばれた画像を、送る前の状態にする（選び方は端末ごとに違うので、呼び出し側が渡す）
  Future<void> _attachImage(Future<PickedLocalFile?> Function() pick) async {
    if (_editing != null || _sending) return;
    try {
      final picked = await pick();
      if (picked == null) return;
      // 大きすぎる画像は、読み込む前に断る
      if (picked.size > kMaxChatImageBytes) {
        throw const InvalidChatInputException(
          '画像が大きすぎます（${kMaxChatImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
        );
      }
      final image = chatImageFromBytes(await picked.readBytes());
      if (!mounted) return;
      // 画像とファイルは同時に送れないので、選んだほうに入れ替える
      setState(() {
        _pendingImage = image;
        _pendingFile = null;
      });
      _focusNode.requestFocus();
    } on ChatException catch (e) {
      _showMessage(e.message);
    } catch (_) {
      _showMessage('画像を読み込めませんでした');
    }
  }

  /// 画像以外のファイルを端末から選んで、送る前の状態にする
  Future<void> _pickFile() async {
    if (_editing != null || _sending) return;
    try {
      final picked = await widget.fileService.pickFiles();
      if (picked.isEmpty) return;
      final file = picked.first;
      // 大きすぎる・空のファイルは、読み込む前に断る
      validateChatFile(name: file.name, size: file.size);
      final bytes = await file.readBytes();
      if (!mounted) return;
      setState(() {
        _pendingFile = ChatFile(name: file.name, bytes: bytes);
        _pendingImage = null;
      });
      _focusNode.requestFocus();
    } on ChatException catch (e) {
      _showMessage(e.message);
    } catch (_) {
      _showMessage('ファイルを読み込めませんでした');
    }
  }

  Future<ChatFile?> _loadFile(ChatMessage message) => widget.chat.repository
      .file(message.id, userId: widget.user.id)
      .then<ChatFile?>((file) => file, onError: (_) => null);

  /// ファイルをその場で開く（クラスルームのファイルと同じビュー）。
  /// 広いときは会話の右のビュー、狭いときは全画面で開く
  void _openFile(ChatMessage message) {
    final future = _loadFile(message);
    if (_splitView) {
      setState(() {
        _viewing = message;
        _viewingFile = future;
      });
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(message.fileName ?? 'ファイル'),
            actions: [
              IconButton(
                tooltip: 'ダウンロード',
                icon: const Icon(Icons.download_outlined),
                onPressed: () => _saveFile(message),
              ),
            ],
          ),
          body: _filePreviewBody(message, future),
        ),
      ),
    );
  }

  /// 中身を読み込んでから [FilePreview] を出す
  Widget _filePreviewBody(ChatMessage message, Future<ChatFile?> future) {
    return FutureBuilder<ChatFile?>(
      key: ValueKey('chat_file_preview_${message.id}'),
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final file = snapshot.data;
        if (snapshot.hasError || file == null) {
          return const Center(child: Text('ファイルを開けませんでした'));
        }
        return FilePreview(
          name: file.name,
          bytes: file.bytes,
          onDownload: () => _saveFile(message),
        );
      },
    );
  }

  /// 右のビュー（開いているファイルの名前・ダウンロード・閉じる）
  Widget _buildFilePane(ChatMessage message) {
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('chat_file_pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  message.fileName ?? 'ファイル',
                  style: theme.textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'ダウンロード',
                icon: const Icon(Icons.download_outlined),
                onPressed: () => _saveFile(message),
              ),
              IconButton(
                tooltip: '閉じる',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _viewing = null;
                  _viewingFile = null;
                }),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _filePreviewBody(message, _viewingFile!)),
      ],
    );
  }

  /// ファイルを、保存先を選んで保存する
  Future<void> _saveFile(ChatMessage message) async {
    try {
      final file = await widget.chat.repository
          .file(message.id, userId: widget.user.id);
      if (file == null) {
        _showMessage('ファイルが見つかりません');
        return;
      }
      final saved = await widget.fileService.saveFile(file.name, file.bytes);
      if (saved) _showMessage('「${file.name}」を保存しました');
    } on ChatException catch (e) {
      _showMessage(e.message);
    } catch (_) {
      _showMessage('ファイルを保存できませんでした');
    }
  }

  // ---- 表示 ----

  @override
  Widget build(BuildContext context) {
    if (_removed) return _buildRemoved();
    final conversation = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        if (widget.callCenter != null) _buildActiveCallBanner(widget.callCenter!),
        const Divider(height: 1),
        Expanded(child: _buildMessages()),
        const Divider(height: 1),
        _buildInput(),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        _splitView = constraints.maxWidth >= kChatFileSplitMinWidth;
        final viewing = _viewing;
        if (!_splitView || viewing == null || _viewingFile == null) {
          return conversation;
        }
        // 広いときは、メッセージの右に、開いたファイルのビューを並べる
        return Row(
          children: [
            Expanded(child: conversation),
            const VerticalDivider(width: 1),
            Expanded(child: _buildFilePane(viewing)),
          ],
        );
      },
    );
  }

  /// グループから外されたときの表示（メッセージも入力欄も出さない）
  Widget _buildRemoved() {
    return Center(
      key: const ValueKey('chat_removed'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('このグループから外されました'),
          if (widget.onBack != null)
            TextButton(
              key: kChatBackKey,
              onPressed: widget.onBack,
              child: const Text('会話一覧へ'),
            ),
        ],
      ),
    );
  }

  /// グループの情報ポップアップ（招待・メンバー削除・メンバー情報・アイコン・グループ名・退出）を開く。
  /// 退出して閉じたときは、会話を閉じて一覧に戻る
  Future<void> _openGroupInfo() async {
    final left = await showChatGroupDialog(
      context,
      repository: widget.chat.repository,
      chat: widget.chat,
      user: widget.user,
      roomId: widget.roomId,
      loadUsers: widget.loadUsers,
      imagePicker: widget.imagePicker,
      loadProfile: widget.loadProfile,
      icons: widget.icons,
    );
    if (left && mounted) widget.onLeft?.call();
  }

  /// ルームから音声／ビデオ通話を開始・参加し、通話画面を開く。
  Future<void> _startCall(CallKind kind, {String? titleOverride}) async {
    final center = widget.callCenter;
    if (center == null) return;
    try {
      await center.startOrJoinCall(roomId: widget.roomId, kind: kind);
      if (!mounted || !center.isInCall || center.isCallScreenVisible) return;
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => CallScreen(
              callCenter: center,
              icons: widget.icons,
              titleOverride: titleOverride,
            ),
          ),
        ),
      );
    } on CallException catch (e) {
      _showMessage(e.message);
    } catch (e) {
      _showMessage('通話を開始できませんでした: $e');
    }
  }

  Widget _buildActiveCallBanner(CallCenter center) {
    return ListenableBuilder(
      listenable: center,
      builder: (context, _) {
        final active = center.activeCallForRoom(widget.roomId);
        if (active == null) return const SizedBox.shrink();
        final inThisCall = center.currentCall?.callId == active.callId;
        final count = active.participantIds.length;
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Material(
          key: kChatActiveCallBannerKey,
          color: dark ? const Color(0xFF163022) : const Color(0xFFE8F5E9),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(
                  active.kind.isVideo ? Icons.videocam : Icons.call,
                  size: 18,
                  color: dark
                      ? const Color(0xFF4ADE80)
                      : const Color(0xFF2E7D32),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${active.kind.label}が進行中（$count人参加中）',
                    style: TextStyle(
                      color: dark
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFF1B5E20),
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
                FilledButton(
                  key: kChatActiveCallJoinKey,
                  onPressed: center.isJoining || !kCallFeatureEnabled
                      ? null
                      : () => _startCall(active.kind),
                  style: FilledButton.styleFrom(
                    backgroundColor: dark
                        ? const Color(0xFF22863A)
                        : const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                  ),
                  child: Text(inThisCall ? '通話へ戻る' : '参加する'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    final theme = Theme.of(context);
    final info = _info;
    final isGroup = info?.isGroup ?? false;
    final partnerId = info?.partnerOf(widget.user.id);
    final partner = partnerId == null ? null : widget.userOf(partnerId);

    final String name;
    final String? subtitle;
    if (isGroup) {
      // グループは、グループ名と参加者（人数・名前）を出す
      name = info!.name;
      final names = [
        for (final id in info.memberIds)
          widget.userOf(id)?.displayName ?? 'ユーザー',
      ];
      subtitle = '${info.memberIds.length}人: ${names.join('、')}';
    } else {
      name = partner?.displayName ?? 'ユーザー';
      subtitle = partner?.role.label;
    }
    final titleContent = Row(
      children: [
        if (isGroup)
          ChatGroupAvatar(
            repository: widget.chat.repository,
            roomId: widget.roomId,
            userId: widget.user.id,
            iconUpdatedAt: info!.iconUpdatedAt,
            radius: 18,
          )
        else if (partner != null)
          ChatOnlineAvatar(
            chat: widget.chat,
            userId: partner.id,
            child: UserAvatarButton(
              userId: partner.id,
              name: name,
              role: partner.role,
              loadProfile: widget.loadProfile,
              icons: widget.icons,
              radius: 18,
            ),
          ),
        const SizedBox(width: 10),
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
              if (subtitle != null)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (isGroup)
          Icon(
            Icons.chevron_right,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(
        key: isGroup ? kChatGroupHeaderKey : null,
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
          Expanded(
            child: isGroup
                ? InkWell(
                    key: kChatGroupInfoOpenKey,
                    borderRadius: BorderRadius.circular(10),
                    onTap: _openGroupInfo,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: titleContent,
                    ),
                  )
                : titleContent,
          ),
          if (widget.callCenter != null) ...[
            // 通話機能が無効（kCallFeatureEnabled が false）のときは、グレーアウトして押せなくする
            IconButton(
              key: kChatVoiceCallButtonKey,
              tooltip: kCallFeatureEnabled ? '音声通話' : kCallFeatureDisabledMessage,
              icon: const Icon(Icons.call_outlined),
              onPressed: kCallFeatureEnabled
                  ? () => _startCall(CallKind.audio, titleOverride: name)
                  : null,
            ),
            IconButton(
              key: kChatVideoCallButtonKey,
              tooltip:
                  kCallFeatureEnabled ? 'ビデオ通話' : kCallFeatureDisabledMessage,
              icon: const Icon(Icons.videocam_outlined),
              onPressed: kCallFeatureEnabled
                  ? () => _startCall(CallKind.video, titleOverride: name)
                  : null,
            ),
          ],
          PopupMenuButton<String>(
            key: kChatRoomMenuKey,
            tooltip: 'チャットのメニュー',
            icon: const Icon(Icons.more_vert),
            onSelected: (_) => widget.onHide(),
            itemBuilder: (_) => const [
              PopupMenuItem(
                key: kChatHideMenuItemKey,
                value: 'hide',
                child: Text('チャットを削除'),
              ),
            ],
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
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      itemCount: newestFirst.length,
      itemBuilder: (context, i) {
        final message = newestFirst[i];
        final older = i + 1 < newestFirst.length ? newestFirst[i + 1] : null;
        final startsDay = older == null || !_sameDay(older.sentAt, message.sentAt);
        final mine = message.senderId == widget.user.id;
        if (message.isSystem) {
          return Column(
            children: [
              if (startsDay) _DayDivider(label: _dayLabel(message.sentAt)),
              Padding(
                key: chatMessageKey(message.id),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      message.body,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        // 自分のメッセージを読んだ人（グループでも、1人以上いれば目のマークを出す）
        final readers = mine ? _readersOf(message) : const <String>[];
        return Column(
          children: [
            if (startsDay) _DayDivider(label: _dayLabel(message.sentAt)),
            _MessageBubble(
              key: chatMessageKey(message.id),
              message: message,
              mine: mine,
              readCount: readers.length,
              // タップで既読者を見られるのはグループだけ（1対1は相手が読んだとわかればよい）
              onShowReaders: readers.isNotEmpty && (_info?.isGroup ?? false)
                  ? () => _showReaders(readers)
                  : null,
              // グループでは、他の人のメッセージに発言者の名前を出す
              senderName: (_info?.isGroup ?? false) && !mine
                  ? (widget.userOf(message.senderId)?.displayName ?? 'ユーザー')
                  : null,
              imageFuture: !message.isDeleted && message.hasImage
                  ? _imageFor(message.id)
                  : null,
              onOpenFile: !message.isDeleted && message.hasFile
                  ? () => _openFile(message)
                  : null,
              highlighted: message.id == _editing?.id,
              onEdit: mine && !message.isDeleted
                  ? () => _startEdit(message)
                  : null,
              onWithdraw: mine && !message.isDeleted
                  ? () => _withdrawMessage(message)
                  : null,
            ),
          ],
        );
      },
    );
  }

  Widget _buildInput() {
    final theme = Theme.of(context);
    final editing = _editing != null;
    final hasImage = _pendingImage != null;
    final hasFile = _pendingFile != null;
    // スマホの幅では、キーボードのショートカット（Shift+Enter など）の案内は要らないので出さない
    final isPhone = MediaQuery.sizeOf(context).width < _kChatPhoneWidth;
    final sendKey = _effectiveSendKey();
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(isPhone ? 4 : 16, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (editing) _buildEditBanner(),
            if (hasImage) _buildPendingImage(_pendingImage!),
            if (hasFile) _buildPendingFile(_pendingFile!),
            if (!isPhone) _buildToolbar(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (isPhone) _buildToolbar(inline: true),
                Expanded(
                  // 送信は送信ボタンか、設定した送信キー（Enter または Shift+Enter。もう一方は改行）。
                  // 日本語入力の変換中の Enter では送信しない（[_onInputKeyEvent]）
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _onInputKeyEvent,
                    child: TextField(
                      key: kChatInputKey,
                      controller: _controller,
                      focusNode: _focusNode,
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
                        hintText: editing
                            ? (isPhone
                                ? 'メッセージを編集'
                                : 'メッセージを編集（${sendKey.editHint}）')
                            : hasImage || hasFile
                                ? '${hasFile ? 'ファイル' : '画像'}に添えるメッセージ（省略できます）'
                                : (isPhone
                                    ? 'メッセージを入力'
                                    : 'メッセージを入力（${sendKey.inputHint}）'),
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
                  tooltip: editing ? '保存' : '送信',
                  icon: Icon(editing ? Icons.check : Icons.send),
                  style: IconButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.onPrimary,
                  ),
                  onPressed: _sending ? null : _send,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar({bool inline = false}) {
    final canPick = _editing == null && !_sending;
    Widget imageButton = IconButton(
      key: kChatImageButtonKey,
      tooltip: '画像を添付',
      iconSize: 22,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.image_outlined),
      // 編集では画像を差し替えられない。
      // iOS の Web では下の WebFileSelector がタップを受けて選択を開くので、押せる見た目にするだけ
      onPressed: !canPick
          ? null
          : (WebFileSelector.isIOSWeb ? () {} : _pickImage),
    );
    // iPhone の Safari では file_picker のメニューが謎の丸で出てしまうので、
    // ボタンの位置に出る WebFileSelector で選ぶ（押せないときは包まない）
    if (WebFileSelector.isIOSWeb && canPick) {
      imageButton = WebFileSelector(
        accept: 'image/*',
        multiple: false,
        onData: (files) => _attachImage(() async {
          if (files.isEmpty) return null;
          final file = files.first;
          return PickedLocalFile(
            name: file.name,
            size: await file.length(),
            readBytes: file.readAsBytes,
          );
        }),
        child: imageButton,
      );
    }
    return Row(
      mainAxisSize: inline ? MainAxisSize.min : MainAxisSize.max,
      children: [
        imageButton,
        IconButton(
          key: kChatFileButtonKey,
          tooltip: 'ファイルを添付',
          iconSize: 22,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.attach_file),
          // 編集ではファイルを差し替えられない
          onPressed: _editing != null || _sending ? null : _pickFile,
        ),
      ],
    );
  }

  /// 送る前に選んだファイル（名前と大きさ。×で取り消せる）
  Widget _buildPendingFile(ChatFile file) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: kChatPendingFileKey,
        margin: const EdgeInsets.only(top: 4, bottom: 4, right: 8),
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insert_drive_file_outlined,
                size: 18, color: scheme.onSecondaryContainer),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${file.name}（${_formatBytes(file.bytes.length)}）',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ),
            IconButton(
              key: kChatFileRemoveKey,
              tooltip: 'ファイルを取り消す',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close),
              onPressed: _sending ? null : () => setState(() => _pendingFile = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditBanner() {
    final theme = Theme.of(context);
    return Container(
      key: kChatEditBannerKey,
      margin: const EdgeInsets.only(top: 4, bottom: 4, right: 8),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.edit, size: 16, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'メッセージを編集中',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
          ),
          IconButton(
            key: kChatEditCancelKey,
            tooltip: '編集をやめる',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close),
            onPressed: _sending ? null : _endEdit,
          ),
        ],
      ),
    );
  }

  Widget _buildPendingImage(ChatImage image) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4, left: 8),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, right: 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  image.bytes,
                  key: kChatPendingImageKey,
                  width: 72,
                  height: 72,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox(
                    width: 72,
                    height: 72,
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton.filledTonal(
                key: kChatImageRemoveKey,
                tooltip: '画像を取り消す',
                iconSize: 16,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close),
                onPressed: _sending ? null : () => setState(() => _pendingImage = null),
              ),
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

/// メッセージの吹き出し。自分のものは右、相手のものは左に寄せる。
///
/// 画像があれば本文の上に出し、タップで大きく表示する。自分のメッセージには、横に編集のメニューが付く。
/// 編集したことがあれば、時刻の横に「編集済み」と出す
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    this.senderName,
    this.imageFuture,
    this.onOpenFile,
    this.highlighted = false,
    this.onEdit,
    this.onWithdraw,
    this.readCount = 0,
    this.onShowReaders,
  });

  final ChatMessage message;
  final bool mine;

  /// このメッセージを読んだ人数（自分を除く）。1人以上で、横に目のマークを出す
  final int readCount;

  /// 目のマークをタップしたとき（グループで既読者を見る）。null ならタップできない目だけ出す
  final VoidCallback? onShowReaders;

  /// ファイルつきのメッセージで、タップして保存するとき。ファイルが無ければ null
  final VoidCallback? onOpenFile;

  /// 発言者の名前（グループの他の人のメッセージだけ）。null なら出さない
  final String? senderName;

  /// 画像の読み込み。画像が無いメッセージは null
  final Future<ChatImage?>? imageFuture;

  /// 編集中のメッセージとして目立たせる
  final bool highlighted;

  /// 「編集」を選んだとき。null ならメニューを出さない（相手のメッセージ）
  final VoidCallback? onEdit;
  final VoidCallback? onWithdraw;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bubbleFg = mine ? scheme.onPrimaryContainer : scheme.onSurface;
    final bubbleMuted = mine
        ? scheme.onPrimaryContainer.withValues(alpha: 0.72)
        : scheme.onSurfaceVariant;
    final hasText = stripChatMarkup(message.body).trim().isNotEmpty;
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: highlighted ? Border.all(color: scheme.primary, width: 2) : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.isDeleted)
            Text(
              'メッセージの送信を取り消しました',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: bubbleMuted,
                fontStyle: FontStyle.italic,
              ),
            )
          else if (imageFuture != null)
            Padding(
              padding: EdgeInsets.only(bottom: hasText ? 8 : 0),
              child: _BubbleImage(messageId: message.id, future: imageFuture!),
            ),
          if (!message.isDeleted && message.hasFile)
            Padding(
              padding: EdgeInsets.only(bottom: hasText ? 8 : 0),
              child: InkWell(
                key: chatFileKey(message.id),
                onTap: onOpenFile,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.insert_drive_file_outlined,
                        color: mine ? bubbleFg : scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              message.fileName ?? '',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: bubbleFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${_formatBytes(message.fileSize)} ・ タップして開く',
                              style: theme.textTheme.labelSmall
                                  ?.copyWith(color: bubbleMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (!message.isDeleted && hasText)
            // 以前に装飾で送られたメッセージも、記号を取り除いて普通の文字で見せる
            SelectableText(
              stripChatMarkup(message.body),
              style: theme.textTheme.bodyMedium?.copyWith(color: bubbleFg),
            ),
        ],
      ),
    );

    final isPhone = isCompactViewport(context);
    final interactiveBubble = (onEdit != null && onWithdraw != null)
        ? GestureDetector(
            onLongPress: () => _showMessageSheet(context),
            child: bubble,
          )
        : bubble;

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * (isPhone ? 0.84 : 0.7),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment:
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (senderName != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2, left: 4),
                  child: Text(
                    senderName!,
                    key: ValueKey('chat_sender_${message.id}'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (onEdit != null && onWithdraw != null)
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: PopupMenuButton<String>(
                        key: chatMessageMenuKey(message.id),
                        tooltip: 'メニュー',
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        icon: Icon(
                          Icons.more_horiz,
                          color: scheme.onSurfaceVariant,
                        ),
                        onSelected: (value) {
                          if (value == 'edit') onEdit!();
                          if (value == 'withdraw') onWithdraw!();
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            key: kChatEditMenuItemKey,
                            value: 'edit',
                            child: Text('編集'),
                          ),
                          PopupMenuItem(
                            key: kChatWithdrawMenuItemKey,
                            value: 'withdraw',
                            child: Text('送信を取り消す'),
                          ),
                        ],
                      ),
                    ),
                  if (mine && !message.isDeleted && readCount > 0)
                    _ReadMark(
                      key: chatReadMarkKey(message.id),
                      onTap: onShowReaders,
                    ),
                  Flexible(child: interactiveBubble),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                message.isDeleted
                    ? '送信を取り消しました ・ ${_hhmm(message.sentAt)}'
                    : message.isEdited
                    ? '編集済み ・ ${_hhmm(message.sentAt)}'
                    : _hhmm(message.sentAt),
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showMessageSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('編集'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                onEdit?.call();
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                '送信を取り消す',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () {
                Navigator.of(sheetContext).pop();
                onWithdraw?.call();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 既読マーク（目のマーク）。自分のメッセージの横に出る。
/// [onTap] があれば（グループ）押せて、既読者のポップアップを開く
class _ReadMark extends StatelessWidget {
  const _ReadMark({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final icon = Icon(Icons.visibility_outlined, size: 18, color: color);
    if (onTap == null) {
      return Tooltip(
        message: '既読',
        child: Padding(padding: const EdgeInsets.all(6), child: icon),
      );
    }
    return Tooltip(
      message: '既読者を見る',
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: Padding(padding: const EdgeInsets.all(6), child: icon),
      ),
    );
  }
}

/// 吹き出しの中の画像。読み込みが終わるまでは読み込み中の表示を出し、タップすると拡大する
class _BubbleImage extends StatelessWidget {
  const _BubbleImage({required this.messageId, required this.future});

  final int messageId;
  final Future<ChatImage?> future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ChatImage?>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            width: 160,
            height: 120,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final image = snapshot.data;
        if (image == null) return const _BrokenImage();
        return GestureDetector(
          key: chatImageKey(messageId),
          onTap: () => _showFullImage(context, image),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260, maxHeight: 260),
              child: Image.memory(
                image.bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const _BrokenImage(),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showFullImage(BuildContext context, ChatImage image) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              maxScale: 5.0,
              child: Image.memory(
                image.bytes,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const _BrokenImage(),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filledTonal(
                tooltip: '閉じる',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 画像を読み込めなかったときの表示
class _BrokenImage extends StatelessWidget {
  const _BrokenImage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 160,
      height: 80,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, color: scheme.outline),
            Text(
              '画像を表示できません',
              style: TextStyle(fontSize: 12, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
