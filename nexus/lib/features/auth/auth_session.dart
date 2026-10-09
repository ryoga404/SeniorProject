import 'package:flutter/foundation.dart';

import 'auth_repository.dart';
import 'user.dart';

/// ログイン状態。アプリが起動している間だけ保持する（アプリを閉じるとログアウト）。
///
/// 変更すると通知されるので、画面は [ListenableBuilder] で購読する。
class AuthSession extends ChangeNotifier {
  AuthSession(this.repository);

  final AuthRepository repository;

  AppUser? _currentUser;
  bool _ready = false;
  bool _needsSetup = false;

  /// ログイン中のユーザー。ログアウト中は null
  AppUser? get currentUser => _currentUser;

  /// [initialize] が終わったか
  bool get ready => _ready;

  /// ユーザーが1人もいない（初期管理者の作成が必要）
  bool get needsSetup => _needsSetup;

  /// 起動時に1回呼ぶ。ユーザーがいるかを調べる
  Future<void> initialize() async {
    _needsSetup = !await repository.hasUsers();
    _ready = true;
    notifyListeners();
  }

  /// ログインする。失敗すると [AuthException]
  Future<void> login(String email, String password) async {
    _currentUser = await repository.login(email: email, password: password);
    notifyListeners();
  }

  /// 初期管理者を作り、そのままログインする。失敗すると [AuthException]
  Future<void> setUpAdmin(String email, String password) async {
    _currentUser = await repository.createInitialAdmin(
      email: email,
      password: password,
    );
    _needsSetup = false;
    notifyListeners();
  }

  void logout() {
    if (_currentUser == null) return;
    _currentUser = null;
    notifyListeners();
  }
}
