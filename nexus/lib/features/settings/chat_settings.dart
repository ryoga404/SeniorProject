import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// チャットの入力欄で、メッセージを送るキー。
///
/// どちらの場合も、送信ボタンでは送れる。もう一方の組み合わせは改行になる。
enum ChatSendKey {
  /// Shift+Enter で送信し、Enter は改行（以前からの動作）
  shiftEnter(
    label: 'Shift+Enter で送信',
    description: 'Enter は改行になります',
    inputHint: 'Shift+Enter で送信',
    editHint: 'Shift+Enter で保存',
  ),

  /// Enter で送信し、Shift+Enter は改行
  enter(
    label: 'Enter で送信',
    description: 'Shift+Enter は改行になります',
    inputHint: 'Enter で送信・Shift+Enter で改行',
    editHint: 'Enter で保存',
  );

  const ChatSendKey({
    required this.label,
    required this.description,
    required this.inputHint,
    required this.editHint,
  });

  /// 設定画面に出す名前
  final String label;

  /// 設定画面に出す補足（もう一方のキーの動き）
  final String description;

  /// 入力欄のヒントに添える案内（メッセージを書くとき）
  final String inputHint;

  /// 入力欄のヒントに添える案内（送信したメッセージを編集するとき）
  final String editHint;
}

/// チャットの個人設定。端末内だけに保存し、AWSには送らない（テーマカラーと同じ）。
///
/// 変更すると通知されるので、[ListenableBuilder] などで購読すればすぐ画面に反映できる。
///
/// - [ChatSettings.load] で作ると、端末に保存された設定を復元し、変更のたびに保存する
/// - [ChatSettings.new] で作ると、[preferences] を渡さない限りメモリ上だけで動く（テストや省略時用）
class ChatSettings extends ChangeNotifier {
  ChatSettings({
    ChatSendKey sendKey = ChatSendKey.shiftEnter,
    SharedPreferences? preferences,
  }) : _sendKey = sendKey,
       _preferences = preferences;

  /// 端末に保存された設定を読み込む。保存が無ければ既定（Shift+Enter で送信）。
  static Future<ChatSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return ChatSettings.fromPreferences(preferences);
  }

  /// 読み込み済みの [preferences] から作る。知らない値が保存されていたら既定に戻す。
  factory ChatSettings.fromPreferences(SharedPreferences preferences) {
    final saved = preferences.getString(sendKeyStorageKey);
    final sendKey = ChatSendKey.values.firstWhere(
      (option) => option.name == saved,
      orElse: () => ChatSendKey.shiftEnter,
    );
    return ChatSettings(sendKey: sendKey, preferences: preferences);
  }

  /// 送信キーの保存キー
  @visibleForTesting
  static const sendKeyStorageKey = 'chat_send_key';

  ChatSendKey _sendKey;
  final SharedPreferences? _preferences;

  /// いま選んでいる送信キー
  ChatSendKey get sendKey => _sendKey;

  /// 送信キーを変える。端末に保存できなかったときは変えずに false を返す。
  Future<bool> setSendKey(ChatSendKey value) async {
    if (_sendKey == value) return true;
    final saved =
        await _preferences?.setString(sendKeyStorageKey, value.name) ?? true;
    if (!saved) return false;
    _sendKey = value;
    notifyListeners();
    return true;
  }
}
