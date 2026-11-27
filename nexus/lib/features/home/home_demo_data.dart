/// ホーム画面に表示するデモ用のデータ。
///
/// お知らせ・重要系は、機能ができるまでの仮の固定データ。
/// 本物のデータに差し替えるときは、これらを各機能のリポジトリから取得した値に置き換える。
/// （今日の時間割・未読チャットと、サイドバーの通知バッジは、実際のデータから作られる）
library;

/// お知らせ1件
class DemoNotice {
  const DemoNotice({required this.date, required this.title});

  /// 表示用の日付（例: 10/21）
  final String date;
  final String title;
}

const List<DemoNotice> demoNotices = [
  DemoNotice(date: '10/21', title: '期末試験の日程について'),
  DemoNotice(date: '10/20', title: '学園祭 実行委員募集のお知らせ'),
  DemoNotice(date: '10/19', title: '戸田のお知らせ'),
  DemoNotice(date: '10/16', title: '冬季休業中の学内施設利用について'),
  DemoNotice(date: '10/14', title: '履修登録の変更期間について'),
];

const List<String> demoImportantItems = [
  '【重要】期末試験の日程が更新されました',
  '【締切】レポート提出：10/25（日）',
];
