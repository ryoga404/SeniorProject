/// 実行時に `--dart-define=GAME=true` を付けたときだけ true。
/// 付けなければ false（コンパイル時の定数）。
const bool kF24On = bool.fromEnvironment('GAME');
