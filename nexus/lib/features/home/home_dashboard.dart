import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../chat/chat.dart';
import '../chat/chat_center.dart';
import '../class_room/class_room.dart';
import '../class_room/class_room_post_widgets.dart';
import '../class_room/class_room_repository.dart';
import '../notification/important_colors.dart';
import '../timetable/timetable_entry.dart';

/// テスト用のキー
const Key kHomeChatOpenKey = ValueKey('home_chat_open');
Key homeUnreadChatKey(String roomId) => ValueKey('home_unread_chat_$roomId');
Key homeUnreadPostKey(int postId) => ValueKey('home_unread_post_$postId');
Key homeTaggedPostKey(int postId) => ValueKey('home_tagged_post_$postId');

/// ホーム画面の本体（重要・お知らせ・今日の時間割・未読チャットのカード）。
///
/// 「重要」は見落とさないよう、いちばん上に幅いっぱいで出す。
///
/// 今日の時間割は [todayEntries]（時間割のデータ）と [todayEvents]（今日の行事）から、
/// 未読チャットは [chatCenter] と [user]（チャットの会話一覧）から動的に作る。
/// お知らせは、各クラスの掲示板の未読の投稿を、重要は、タグ（重要・締切）の付いた
/// 投稿を、既読・未読にかかわらず [classRoom]（クラスルームの保存先）から動的に作る。
class HomeDashboard extends StatelessWidget {
  const HomeDashboard({
    super.key,
    required this.todayEntries,
    required this.showTimetable,
    this.todayEvents = const [],
    this.chatCenter,
    this.user,
    this.loadUsers,
    this.onOpenChat,
    this.onOpenTodayTimetable,
    this.classRoom,
    this.onOpenClassRoom,
    this.refresh,
  });

  /// クラスルームの保存先。省略するか [user] がいない（未ログイン）ときは、
  /// 重要・お知らせの代わりに案内を出す
  final ClassRoomRepository? classRoom;

  /// 重要・お知らせの投稿を押したとき（引数はそのクラスのID）。省略すると押せない
  final void Function(String classId)? onOpenClassRoom;

  /// 通知されたら、重要・お知らせを読み直す（ホームに戻ってきたときなど）
  final Listenable? refresh;

  /// チャット。省略するか [user] がいない（未ログイン）ときは、未読チャットの代わりに案内を出す
  final ChatCenter? chatCenter;

  /// ログイン中のユーザー（未読チャットを数える相手）
  final AppUser? user;

  /// 会話の相手の名前を引くためのユーザー一覧の読み込み（通常は `AuthRepository.allUsers`）
  final Future<List<AppUser>> Function()? loadUsers;

  /// 未読チャットの行を押したとき（[roomId] はその会話）、または「チャットを開く」を押したとき（null）。
  /// 省略すると押せない
  final void Function({String? roomId})? onOpenChat;

  /// 「今日の授業はありません」を押したときに今日の日別時間割を開く。省略すると押せない
  final VoidCallback? onOpenTodayTimetable;

  /// 今日の授業（時限順）。読み込み中は null
  final List<TimetableEntry>? todayEntries;

  /// 今日の行事（何限かは決まっていないその日の予定）。授業の上に出す
  final List<TimetableEvent> todayEvents;

  /// 時間割機能が有効か。無効なら「今日の時間割」カードを出さない
  final bool showTimetable;

  /// この幅以上なら2列、未満なら縦に積む
  static const double _twoColumnWidth = 760;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= _twoColumnWidth;
        final notices = _BoardDigestCard(
          kind: _BoardDigestKind.unread,
          repository: classRoom,
          user: user,
          refresh: refresh,
          onOpenClassRoom: onOpenClassRoom,
        );
        final important = _BoardDigestCard(
          kind: _BoardDigestKind.tagged,
          repository: classRoom,
          user: user,
          refresh: refresh,
          onOpenClassRoom: onOpenClassRoom,
        );
        final unreadChat = _UnreadChatCard(
          chat: chatCenter,
          user: user,
          loadUsers: loadUsers,
          onOpenChat: onOpenChat,
        );
        final side = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showTimetable) ...[
              _TodayTimetableCard(
                entries: todayEntries,
                events: todayEvents,
                onOpenTodayTimetable: onOpenTodayTimetable,
              ),
              const SizedBox(height: 16),
            ],
            // 2列のときは未読チャットを下まで伸ばし、お知らせの下端とそろえる
            // （縦に積むときは高さが決まらないので伸ばさない）
            if (twoColumns) Expanded(child: unreadChat) else unreadChat,
          ],
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            important,
            const SizedBox(height: 16),
            if (twoColumns)
              // 左右の高い方に合わせて両方を伸ばし、下端をそろえる
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: notices),
                    const SizedBox(width: 16),
                    Expanded(child: side),
                  ],
                ),
              )
            else ...[
              notices,
              const SizedBox(height: 16),
              side,
            ],
          ],
        );
      },
    );
  }
}

/// 一覧画面の `MonoPanel` と同じ見た目のカード。上に見出しを出し、中の行は区切り線で分ける。
///
/// [emphasized] のカードは、見出しを薄い赤地に濃い赤文字にし、枠も薄い赤にして目立たせる
class _DashboardCard extends StatelessWidget {
  const _DashboardCard({
    required this.title,
    required this.icon,
    required this.children,
    this.countLabel,
    this.emphasized = false,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  /// 見出しの横に出す件数。null なら出さない
  final String? countLabel;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final imp = ImportantPalette.of(context);
    final foreground = emphasized ? imp.ink : p.ink;
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: emphasized ? imp.line : p.line,
          width: emphasized ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: emphasized ? imp.soft : null,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 18, color: foreground),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
                if (countLabel != null) ...[
                  const SizedBox(width: 10),
                  Text(
                    countLabel!,
                    style: TextStyle(
                      fontSize: 13,
                      color: emphasized ? imp.ink : p.grey,
                    ),
                  ),
                ],
              ],
            ),
          ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0 || !emphasized) Divider(height: 1, color: p.line),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 掲示板の投稿のカードの種類
enum _BoardDigestKind {
  /// お知らせ: 入れるクラスの、まだ読んでいない投稿
  unread,

  /// 重要: タグ（重要・締切）の付いた投稿（既読・未読を問わない）
  tagged,
}

/// 各クラスの掲示板の投稿を、ホームに並べるカード。
///
/// 行を押すと、その投稿のあるクラスのクラスルームを開く。
/// [refresh] が通知されたとき（ホームに戻ってきたとき）に読み直すので、掲示板で読んだ投稿は
/// 「お知らせ」から消え、タグを付け外しした投稿は「重要」に反映される。
class _BoardDigestCard extends StatefulWidget {
  const _BoardDigestCard({
    required this.kind,
    required this.repository,
    required this.user,
    required this.refresh,
    required this.onOpenClassRoom,
  });

  final _BoardDigestKind kind;
  final ClassRoomRepository? repository;
  final AppUser? user;
  final Listenable? refresh;
  final void Function(String classId)? onOpenClassRoom;

  @override
  State<_BoardDigestCard> createState() => _BoardDigestCardState();
}

class _BoardDigestCardState extends State<_BoardDigestCard> {
  /// 出す件数。これを超える分は「ほかにもあります」と出す
  static const int _shownCount = 5;

  /// 表示する投稿。読み込み中は null（[_shownCount] + 1 件まで読んで、超えたかどうかを知る）
  List<ClassPostDigest>? _items;
  bool _loading = false;
  bool _reloadAgain = false;

  bool get _available => widget.repository != null && widget.user != null;

  bool get _isUnread => widget.kind == _BoardDigestKind.unread;

  @override
  void initState() {
    super.initState();
    widget.refresh?.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(_BoardDigestCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      oldWidget.refresh?.removeListener(_reload);
      widget.refresh?.addListener(_reload);
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.user?.id != widget.user?.id) {
      _items = null;
      _reload();
    }
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final repository = widget.repository;
    final user = widget.user;
    if (repository == null || user == null) return;
    // 読み込み中にまた呼ばれたら、終わってからもう一度読む
    if (_loading) {
      _reloadAgain = true;
      return;
    }
    _loading = true;
    try {
      final items = _isUnread
          ? await repository.unreadPosts(
              userId: user.id,
              role: user.role,
              limit: _shownCount + 1,
            )
          : await repository.taggedPosts(
              userId: user.id,
              role: user.role,
              limit: _shownCount + 1,
            );
      if (!mounted ||
          widget.repository != repository ||
          widget.user?.id != user.id) {
        return;
      }
      setState(() => _items = items);
    } catch (_) {
      // 失敗しても、ホームは止めない（前の表示のまま。初回なら「なし」にする）
      if (mounted && _items == null) setState(() => _items = const []);
    } finally {
      _loading = false;
      if (_reloadAgain) {
        _reloadAgain = false;
        if (mounted) unawaited(_reload());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return _DashboardCard(
      title: _isUnread ? 'お知らせ' : '重要',
      icon: _isUnread ? Icons.campaign_outlined : Icons.priority_high,
      emphasized: !_isUnread,
      countLabel: items == null || items.isEmpty
          ? null
          : items.length > _shownCount
              ? '$_shownCount件以上'
              : '${items.length}件',
      children: [
        if (!_available)
          const _EmptyNote('ログインすると各クラスの掲示板の投稿が表示されます')
        else if (items == null)
          const SizedBox.shrink()
        else if (items.isEmpty)
          _EmptyNote(_isUnread ? '未読の掲示板の投稿はありません' : '重要・締切のタグが付いた投稿はありません')
        else ...[
          for (final item in items.take(_shownCount)) _buildRow(item),
          if (items.length > _shownCount)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _isUnread ? 'ほかにも未読の投稿があります' : 'ほかにもタグ付きの投稿があります',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  color: MonoPalette.of(context).grey,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildRow(ClassPostDigest item) {
    final p = MonoPalette.of(context);
    final post = item.post;
    final onOpen = widget.onOpenClassRoom;
    final created = post.createdAt;
    final title = post.title.isEmpty ? '(タイトルなし)' : post.title;
    return InkWell(
      key: _isUnread ? homeUnreadPostKey(post.id) : homeTaggedPostKey(post.id),
      onTap: onOpen == null ? null : () => onOpen(post.classId),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (post.tags.isNotEmpty) ...[
                    ClassPostTagChips(tags: post.tags),
                    const SizedBox(height: 4),
                  ],
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${created.month}/${created.day} ・ ${item.className}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.grey),
                  ),
                ],
              ),
            ),
            if (onOpen != null)
              Icon(Icons.chevron_right, color: p.grey),
          ],
        ),
      ),
    );
  }
}

/// 今日の時間割。行事（何限かは決まっていない予定）を上に、
/// 授業の入っているコマだけを時限順に並べる
class _TodayTimetableCard extends StatelessWidget {
  const _TodayTimetableCard({
    required this.entries,
    required this.events,
    required this.onOpenTodayTimetable,
  });

  final List<TimetableEntry>? entries;
  final List<TimetableEvent> events;
  final VoidCallback? onOpenTodayTimetable;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final weekday = TimetableDay.values[DateTime.now().weekday - 1].label;
    final entries = this.entries;

    return _DashboardCard(
      title: '今日の時間割（$weekday）',
      icon: Icons.calendar_today_outlined,
      children: [
        for (final event in events)
          InkWell(
            onTap: onOpenTodayTimetable,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      '行事',
                      style: TextStyle(fontSize: 13, color: p.grey),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      event.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: p.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (entries == null)
          const SizedBox.shrink()
        else if (entries.isEmpty)
          InkWell(
            onTap: onOpenTodayTimetable,
            child: const _EmptyNote('今日の授業はありません'),
          )
        else
          for (final entry in entries)
            InkWell(
              onTap: onOpenTodayTimetable,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      child: Text(
                        '${entry.period}限',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: p.ink,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        entry.subjectName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: p.ink),
                      ),
                    ),
                    if (entry.room.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Text(
                          entry.room,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.grey),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// 未読チャット。チャット機能の会話一覧から、未読のある会話だけを新しい順に出す。
///
/// 行は「相手の名前：最後のメッセージの要約」と未読件数。押すとその会話を開く。
/// 送信・既読（同じプロセス内の変更）と、[ChatCenter] の未読数の更新（別の端末からの新着）の
/// どちらでも読み直すので、チャット画面で読んだ会話は、ホームに戻ると消える。
class _UnreadChatCard extends StatefulWidget {
  const _UnreadChatCard({
    required this.chat,
    required this.user,
    required this.loadUsers,
    required this.onOpenChat,
  });

  final ChatCenter? chat;
  final AppUser? user;
  final Future<List<AppUser>> Function()? loadUsers;
  final void Function({String? roomId})? onOpenChat;

  @override
  State<_UnreadChatCard> createState() => _UnreadChatCardState();
}

class _UnreadChatCardState extends State<_UnreadChatCard> {
  /// 未読のある会話。読み込み中は null
  List<ChatRoomSummary>? _unread;
  Map<String, AppUser> _users = const {};
  bool _loading = false;
  bool _reloadAgain = false;

  bool get _available => widget.chat != null && widget.user != null;

  @override
  void initState() {
    super.initState();
    _attach(widget.chat);
    _loadUsers();
    _reload();
  }

  @override
  void didUpdateWidget(_UnreadChatCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != widget.chat) {
      _detach(oldWidget.chat);
      _attach(widget.chat);
    }
    if (oldWidget.chat != widget.chat || oldWidget.user?.id != widget.user?.id) {
      _unread = null;
      _reload();
    }
  }

  @override
  void dispose() {
    _detach(widget.chat);
    super.dispose();
  }

  void _attach(ChatCenter? chat) {
    chat?.repository.changes.addListener(_reload);
    chat?.addListener(_reload);
  }

  void _detach(ChatCenter? chat) {
    chat?.repository.changes.removeListener(_reload);
    chat?.removeListener(_reload);
  }

  Future<void> _loadUsers() async {
    final load = widget.loadUsers;
    if (load == null) return;
    try {
      final users = await load();
      if (!mounted) return;
      setState(() => _users = {for (final u in users) u.id: u});
    } catch (_) {
      // 読めなくても、相手の名前が「ユーザー」と出るだけ
    }
  }

  Future<void> _reload() async {
    final chat = widget.chat;
    final user = widget.user;
    if (chat == null || user == null) return;
    // 読み込み中に変更があったら、終わってからもう一度読む
    if (_loading) {
      _reloadAgain = true;
      return;
    }
    _loading = true;
    try {
      final rooms = await chat.repository.rooms(user.id);
      if (!mounted || widget.chat != chat || widget.user?.id != user.id) return;
      final unread = [
        for (final room in rooms)
          if (room.unreadCount > 0) room,
      ];
      // 相手がまだ一覧に無いとき（作成直後のユーザーなど）は、ユーザー一覧を読み直す
      final unknownPartner = unread.any((r) => !_users.containsKey(r.partnerId));
      setState(() => _unread = unread);
      if (unknownPartner) unawaited(_loadUsers());
    } catch (_) {
      // 失敗しても、ホームは止めない（前の表示のまま。初回なら「なし」にする）
      if (mounted && _unread == null) setState(() => _unread = const []);
    } finally {
      _loading = false;
      if (_reloadAgain) {
        _reloadAgain = false;
        if (mounted) unawaited(_reload());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return _DashboardCard(
      title: '未読チャット',
      icon: Icons.chat_bubble_outline,
      children: [
        if (!_available)
          const _EmptyNote('ログインするとチャットの未読が表示されます')
        else if (_unread == null)
          const SizedBox.shrink()
        else if (_unread!.isEmpty)
          const _EmptyNote('未読のチャットはありません')
        else ...[
          for (final room in _unread!.take(5)) _buildRow(room),
          if (_unread!.length > 5)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                'ほかにも未読のチャットがあります',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 12, color: p.grey),
              ),
            ),
        ],
        if (_available && widget.onOpenChat != null)
          Align(
            alignment: Alignment.centerRight,
            child: InkWell(
              key: kHomeChatOpenKey,
              onTap: () => widget.onOpenChat!(roomId: null),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Text(
                    'チャットを開く ＞',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRow(ChatRoomSummary room) {
    final p = MonoPalette.of(context);
    final name = _users[room.partnerId]?.displayName ?? 'ユーザー';
    final preview = chatMessagePreview(room.lastMessage);
    final onOpen = widget.onOpenChat;
    return InkWell(
      key: homeUnreadChatKey(room.roomId),
      onTap: onOpen == null ? null : () => onOpen(roomId: room.roomId),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: p.grey),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.ink,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${room.unreadCount}',
                  style: TextStyle(fontSize: 12, color: p.onInk),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// カードの中の、内容が無いときの一言
class _EmptyNote extends StatelessWidget {
  const _EmptyNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: MonoPalette.of(context).grey),
      ),
    );
  }
}
