import 'package:shared_preferences/shared_preferences.dart';

/// ログイン中のユーザーIDを覚えておく保存先。アプリを閉じても、次の起動でログインしたままにするために使う。
///
/// 保存するのはユーザーIDだけ。ユーザーの情報（名前・ロールなど）は、起動時にDBから読み直す。
abstract class SessionStore {
  /// 保存されているユーザーID。なければ null
  Future<String?> load();

  /// ログインしたユーザーのIDを保存する（上書き）
  Future<void> save(String userId);

  /// 保存を消す（ログアウトしたとき）
  Future<void> clear();
}

/// メモリ上だけに持つ実装（アプリ終了で消える）。テスト用
class InMemorySessionStore implements SessionStore {
  InMemorySessionStore([this._userId]);

  String? _userId;

  @override
  Future<String?> load() async => _userId;

  @override
  Future<void> save(String userId) async => _userId = userId;

  @override
  Future<void> clear() async => _userId = null;
}

/// 端末内（shared_preferences）に保存する実装
class SharedPreferencesSessionStore implements SessionStore {
  const SharedPreferencesSessionStore();

  /// 保存に使うキー
  static const String storageKey = 'auth.current_user_id';

  @override
  Future<String?> load() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(storageKey);
  }

  @override
  Future<void> save(String userId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(storageKey, userId);
  }

  @override
  Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(storageKey);
  }
}
