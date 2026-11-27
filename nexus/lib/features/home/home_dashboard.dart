import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/user.dart';
import '../chat/chat.dart';
import '../chat/chat_center.dart';
import '../timetable/timetable_entry.dart';
import 'home_demo_data.dart';

/// テスト用のキー
const Key kHomeChatOpenKey = ValueKey('home_chat_open');
Key homeUnreadChatKey(String roomId) => ValueKey('home_unread_chat_$roomId');

/// ホーム画面の本体（お知らせ・重要系・今日の時間割・未読チャットのカード）。
///
/// 今日の時間割は [todayEntries]（時間割のデータ）と [todayEvents]（今日の行事）から、
/// 未読チャットは [chatCenter] と [user]（チャットの会話一覧）から動的に作る。
/// お知らせ・重要系のカードは [home_demo_data.dart] のデモデータを表示するだけ。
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
  });

  /// チャット。省略するか [user] がいない（未ログイン）ときは、未読チャットの代わりに案内を出す
  final ChatCenter? chatCenter;

  /// ログイン中のユーザー（未読チャットを数える相手）
  final AppUser? user;

  /// 会話の相手の名前を引くためのユーザー一覧の読み込み（通常は `AuthRepository.allUsers`）
  final Future<List<AppUser>> Function()? loadUsers;

  /// 未読チャットの行を押したとき（[roomId] はその会話）、または「チャットを開く」を押したとき（null）。
  /// 省略すると押せない
  final void Function({String? roomId})? onOpenChat;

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
        final notices = _NoticeCard(fillHeight: twoColumns);
        final side = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _ImportantCard(),
            if (showTimetable) ...[
              const SizedBox(height: 16),
              _TodayTimetableCard(entries: todayEntries, events: todayEvents),
            ],
            const SizedBox(height: 16),
            _UnreadChatCard(
              chat: chatCenter,
              user: user,
              loadUsers: loadUsers,
              onOpenChat: onOpenChat,
            ),
          ],
        );

        if (twoColumns) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: notices),
                const SizedBox(width: 24),
                Expanded(child: side),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [notices, const SizedBox(height: 16), side],
        );
      },
    );
  }
}

/// 角丸の枠で囲んだカード。上にタイトルを中央寄せで出す
class _DashboardCard extends StatelessWidget {
  const _DashboardCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.fillHeight});

  /// 右の列と高さをそろえるとき true（リンクをカードの下端に寄せる）
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    const link = Text(
      'お知らせ一覧へ ＞',
      style: TextStyle(decoration: TextDecoration.underline),
    );
    return _DashboardCard(
      title: 'お知らせ',
      children: [
        for (final notice in demoNotices)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.black26)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  notice.date,
                  style: const TextStyle(fontSize: 12, color: Colors.black45),
                ),
                const SizedBox(height: 2),
                Text(notice.title, style: const TextStyle(fontSize: 17)),
              ],
            ),
          ),
        if (fillHeight)
          const Expanded(
            child: Align(
              alignment: Alignment.bottomRight,
              child: Padding(padding: EdgeInsets.only(top: 16), child: link),
            ),
          )
        else
          const Align(
            alignment: Alignment.centerRight,
            child: Padding(padding: EdgeInsets.only(top: 16), child: link),
          ),
      ],
    );
  }
}

class _ImportantCard extends StatelessWidget {
  const _ImportantCard();

  @override
  Widget build(BuildContext context) {
    return _DashboardCard(
      title: '重要系',
      children: [
        for (final item in demoImportantItems)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(item, style: const TextStyle(fontSize: 15)),
          ),
      ],
    );
  }
}

/// 今日の時間割。行事（何限かは決まっていない予定）を上に、
/// 授業の入っているコマだけを時限順に並べる
class _TodayTimetableCard extends StatelessWidget {
  const _TodayTimetableCard({required this.entries, required this.events});

  final List<TimetableEntry>? entries;
  final List<TimetableEvent> events;

  @override
  Widget build(BuildContext context) {
    final weekday = TimetableDay.values[DateTime.now().weekday - 1].label;
    final entries = this.entries;
    final primary = Theme.of(context).colorScheme.primary;
    final tertiary = Theme.of(context).colorScheme.tertiary;

    return _DashboardCard(
      title: '今日の時間割（$weekday）',
      children: [
        for (final event in events)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    '行事',
                    style: TextStyle(fontSize: 15, color: tertiary),
                  ),
                ),
                Expanded(
                  child: Text(
                    event.title,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
              ],
            ),
          ),
        if (entries == null)
          const SizedBox.shrink()
        else if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '今日の授業はありません',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
          )
        else
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      '${entry.period}限',
                      style: TextStyle(fontSize: 15, color: primary),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      entry.subjectName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    entry.room,
                    style: const TextStyle(fontSize: 15, color: Colors.black45),
                  ),
                ],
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
    return _DashboardCard(
      title: '未読チャット',
      children: [
        if (!_available)
          const _EmptyNote('ログインするとチャットの未読が表示されます')
        else if (_unread == null)
          const SizedBox.shrink()
        else if (_unread!.isEmpty)
          const _EmptyNote('未読のチャットはありません')
        else
          for (final room in _unread!) _buildRow(room),
        if (_available && widget.onOpenChat != null)
          Align(
            alignment: Alignment.centerRight,
            child: InkWell(
              key: kHomeChatOpenKey,
              onTap: () => widget.onOpenChat!(roomId: null),
              child: const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'チャットを開く ＞',
                  style: TextStyle(decoration: TextDecoration.underline),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRow(ChatRoomSummary room) {
    final name = _users[room.partnerId]?.displayName ?? 'ユーザー';
    final onOpen = widget.onOpenChat;
    return InkWell(
      key: homeUnreadChatKey(room.roomId),
      onTap: onOpen == null ? null : () => onOpen(roomId: room.roomId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$name：${chatMessagePreview(room.lastMessage)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
            ),
            const SizedBox(width: 12),
            Container(
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.rectangle,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.black),
              ),
              child: Text(
                '${room.unreadCount}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.black54),
      ),
    );
  }
}
