import 'package:flutter/material.dart';

import '../timetable/timetable_entry.dart';
import 'home_demo_data.dart';

/// ホーム画面の本体（お知らせ・重要系・今日の時間割・未読チャットのカード）。
///
/// 今日の時間割だけは [todayEntries]（時間割のデータ）から動的に作る。
/// それ以外のカードは [home_demo_data.dart] のデモデータを表示するだけ。
class HomeDashboard extends StatelessWidget {
  const HomeDashboard({
    super.key,
    required this.todayEntries,
    required this.showTimetable,
  });

  /// 今日の授業（時限順）。読み込み中は null
  final List<TimetableEntry>? todayEntries;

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
              _TodayTimetableCard(entries: todayEntries),
            ],
            const SizedBox(height: 16),
            const _UnreadChatCard(),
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

/// 今日の時間割。授業の入っているコマだけを、時限順に並べる
class _TodayTimetableCard extends StatelessWidget {
  const _TodayTimetableCard({required this.entries});

  final List<TimetableEntry>? entries;

  @override
  Widget build(BuildContext context) {
    final weekday = TimetableDay.values[DateTime.now().weekday - 1].label;
    final entries = this.entries;
    final primary = Theme.of(context).colorScheme.primary;

    return _DashboardCard(
      title: '今日の時間割（$weekday）',
      children: [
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

class _UnreadChatCard extends StatelessWidget {
  const _UnreadChatCard();

  @override
  Widget build(BuildContext context) {
    return _DashboardCard(
      title: '未読チャット',
      children: [
        for (final chat in demoUnreadChats)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    chat.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.black),
                  ),
                  child: Text(
                    '${chat.count}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
