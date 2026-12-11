/// チャット通話機能（音声通話・ビデオ通話）の制限フラグ。
///
/// true : 通話機能が有効（通話ボタンが押せ、着信ポップアップも出る）
/// false: 通話機能を無効にする
///   - チャット画面の通話アイコン（音声・ビデオ）と「参加する」ボタンをグレーアウトして押せなくする
///   - 他の人からの着信ポップアップを出さない
///   - 通話の開始・参加そのものも拒否する（画面を経由しない呼び出しも止める）
///
/// 本番で通話機能を止めたいときは false（既定）にしてビルドする。
/// APK など特定のビルドだけ有効にしたいときは
/// `--dart-define=CALL_FEATURE_ENABLED=true` を渡してビルドする。
const bool kCallFeatureEnabled = bool.fromEnvironment(
  'CALL_FEATURE_ENABLED',
  defaultValue: false,
);

/// [kCallFeatureEnabled] が false のとき、通話アイコンのツールチップや通知に出す文言
const String kCallFeatureDisabledMessage = '通話機能は現在ご利用いただけません';
