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

  /// 保存されている API 認証トークン（JWT）。なければ null
  Future<String?> loadToken() async => null;

  /// API 認証トークン（JWT）を保存する
  Future<void> saveToken(String token) async {}

  /// 端末に記憶している教育機関コード。なければ null
  Future<String?> loadInstitutionCode() async => null;

  /// 選択した教育機関コードを端末に保存する
  Future<void> saveInstitutionCode(String code) async {}

  /// 端末に記憶している教育機関コードを消す
  Future<void> clearInstitutionCode() async {}
}

/// メモリ上だけに持つ実装（アプリ終了で消える）。テスト用
class InMemorySessionStore implements SessionStore {
  InMemorySessionStore([this._userId, this._token, this._institutionCode]);

  String? _userId;
  String? _token;
  String? _institutionCode;

  @override
  Future<String?> load() async => _userId;

  @override
  Future<void> save(String userId) async => _userId = userId;

  @override
  Future<void> clear() async {
    _userId = null;
    _token = null;
  }

  @override
  Future<String?> loadToken() async => _token;

  @override
  Future<void> saveToken(String token) async => _token = token;

  @override
  Future<String?> loadInstitutionCode() async => _institutionCode;

  @override
  Future<void> saveInstitutionCode(String code) async =>
      _institutionCode = code;

  @override
  Future<void> clearInstitutionCode() async => _institutionCode = null;
}

/// 端末内（shared_preferences）に保存する実装
class SharedPreferencesSessionStore implements SessionStore {
  const SharedPreferencesSessionStore();

  /// 保存に使うキー
  static const String storageKey = 'auth.current_user_id';
  static const String tokenStorageKey = 'auth.access_token';
  static const String institutionCodeStorageKey = 'auth.institution_code';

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
    await preferences.remove(tokenStorageKey);
  }

  @override
  Future<String?> loadToken() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(tokenStorageKey);
  }

  @override
  Future<void> saveToken(String token) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(tokenStorageKey, token);
  }

  @override
  Future<String?> loadInstitutionCode() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(institutionCodeStorageKey);
  }

  @override
  Future<void> saveInstitutionCode(String code) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(institutionCodeStorageKey, code);
  }

  @override
  Future<void> clearInstitutionCode() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(institutionCodeStorageKey);
  }
}
