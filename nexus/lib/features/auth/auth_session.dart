import 'package:flutter/foundation.dart';

import 'auth_repository.dart';
import 'otp.dart';
import 'user.dart';
import 'user_avatar.dart';

/// ログイン状態。アプリが起動している間だけ保持する（アプリを閉じるとログアウト）。
///
/// ログインは「メールアドレス + 認証コード」。コードの発行・確認は [AuthRepository]、
/// メールの送信は [OtpSender] が行う。パスワードはログインには使わない。
///
/// 変更すると通知されるので、画面は [ListenableBuilder] で購読する。
class AuthSession extends ChangeNotifier {
  /// [sender] を省略すると、コードをデバッグコンソールに出すだけの開発用になる
  AuthSession(this.repository, {OtpSender? sender})
    : sender = sender ?? const DebugOtpSender();

  final AuthRepository repository;
  final OtpSender sender;

  /// ユーザーのアイコン画像の入れ物。アイコンを表示する画面と、アイコンを変える画面で共有する
  late final UserIconCache icons = UserIconCache(repository);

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

  /// 認証コードの送信先の候補（伏せ字）。複数あればログイン画面で選ばせる
  Future<List<LoginDestination>> loginDestinations(String email) =>
      repository.loginDestinations(email);

  Future<void> loginWithEmail(String email) async {
    _currentUser = await repository.loginWithEmail(email);
    notifyListeners();
  }

  /// 認証コードを発行して、選んだ送信先にメールで送る。失敗すると [AuthException]。
  ///
  /// 登録のないアドレスは何も送らず [InvalidCredentialsException]（「ログインできません」）。
  Future<void> sendLoginCode(String email, EmailKind kind) async {
    final issued = await repository.issueLoginCode(email: email, kind: kind);
    if (issued == null) throw const InvalidCredentialsException();
    try {
      await sender.send(to: issued.to, code: issued.code);
    } catch (e, stack) {
      debugPrint('[認証コード] メール送信に失敗: $e\n$stack');
      // 送れなかったコードを未使用で残すと、再送の間隔制限ですぐにやり直せない
      await repository.discardLoginCode(email);
      if (e is AuthException) rethrow;
      throw const OtpSendException();
    }
  }

  /// 認証コードを確認してログインする。失敗すると [AuthException]
  Future<void> verifyLoginCode(String email, String code) async {
    _currentUser = await repository.verifyLoginCode(email: email, code: code);
    notifyListeners();
  }

  /// 初期管理者を作り、そのままログインする。失敗すると [AuthException]。
  ///
  /// ユーザーが1人もいないときだけ使える。初期設定はメール送信の準備（サーバーの用意）より前に
  /// 進められるよう、ここだけはコードなしでログインする。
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
