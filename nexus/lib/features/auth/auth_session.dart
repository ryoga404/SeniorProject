import 'package:flutter/foundation.dart';

import 'auth_repository.dart';
import 'otp.dart';
import 'session_store.dart';
import 'user.dart';
import 'user_avatar.dart';

/// ログイン状態。[store] を渡すと、ログイン中のユーザーIDを端末に覚えておき、
/// アプリを閉じて開き直してもログインしたままにする（ログアウトすると忘れる）。
/// 省略すると、アプリが起動している間だけ保持する。
///
/// ログインは「メールアドレス + 認証コード」。コードの発行・確認は [AuthRepository]、
/// メールの送信は [OtpSender] が行う。パスワードはログインには使わない。
///
/// 変更すると通知されるので、画面は [ListenableBuilder] で購読する。
class AuthSession extends ChangeNotifier {
  /// [sender] を省略すると、コードをデバッグコンソールに出すだけの開発用になる。
  /// [store] を省略すると、ログイン状態は覚えない
  AuthSession(this.repository, {OtpSender? sender, this.store, this.onLogout})
    : sender = sender ?? const DebugOtpSender();

  final AuthRepository repository;
  final OtpSender sender;

  /// ログイン中のユーザーIDの保存先。null なら覚えない
  final SessionStore? store;

  /// ログアウトまたはセッション失効時に呼ばれるコールバック（API トークン破棄等）
  final VoidCallback? onLogout;

  /// ユーザーのアイコン画像の入れ物。アイコンを表示する画面と、アイコンを変える画面で共有する
  late final UserIconCache icons = UserIconCache(repository);

  AppUser? _currentUser;
  bool _ready = false;
  bool _needsSetup = false;
  String? _initError;

  /// ログイン中のユーザー。ログアウト中は null
  AppUser? get currentUser => _currentUser;

  /// [initialize] が終わったか
  bool get ready => _ready;

  /// ユーザーが1人もいない（初期管理者の作成が必要）
  bool get needsSetup => _needsSetup;

  /// [initialize] に失敗したときのエラー内容。正常または初期化中なら null
  String? get initError => _initError;

  /// 起動時に1回呼ぶ。ユーザーがいるかを調べ、覚えているログイン状態があれば復元する
  Future<void> initialize() async {
    if (_initError != null) {
      _initError = null;
      notifyListeners();
    }
    try {
      _needsSetup = !await repository.hasUsers();
      if (!_needsSetup) _currentUser = await _restoreUser();
      _ready = true;
      notifyListeners();
    } catch (e) {
      _initError = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// 覚えているユーザーIDから、ログイン中のユーザーを復元する。
  /// 何も覚えていない・ユーザーが削除されたなど復元できないときは null（覚えていた内容も消す）。
  ///
  /// ユーザー情報（名前・ロール）は保存せず、毎回DBから読むので、変更があっても最新になる
  Future<AppUser?> _restoreUser() async {
    final store = this.store;
    if (store == null) return null;
    try {
      final id = await store.load();
      if (id == null) return null;
      try {
        return (await repository.profile(id)).user;
      } on AuthException {
        // 覚えていたユーザーがもういない・トークン失効
        await store.clear();
        onLogout?.call();
        return null;
      }
    } catch (e, stack) {
      // 保存先を読めなくても、ログイン画面からやり直せるので起動は止めない
      debugPrint('[ログイン状態] 復元に失敗: $e\n$stack');
      return null;
    }
  }

  /// [user] をログイン中にして、次回起動のために覚える
  Future<void> _signIn(AppUser user) async {
    _currentUser = user;
    try {
      await store?.save(user.id);
    } catch (e, stack) {
      // 覚えられなくても、今回のログインは成功させる
      debugPrint('[ログイン状態] 保存に失敗: $e\n$stack');
    }
    notifyListeners();
  }

  /// 認証コードの送信先の候補（伏せ字）。複数あればログイン画面で選ばせる
  Future<List<LoginDestination>> loginDestinations(String email) =>
      repository.loginDestinations(email);

  Future<void> loginWithEmail(String email) async {
    await _signIn(await repository.loginWithEmail(email));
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
    await _signIn(await repository.verifyLoginCode(email: email, code: code));
  }

  /// ログイン中のユーザーを管理画面で更新したとき、画面にも新しい情報を反映する。
  void updateCurrentUser(AppUser user) {
    if (_currentUser?.id != user.id) return;
    _currentUser = user;
    notifyListeners();
  }

  /// 初期管理者を作り、そのままログインする。失敗すると [AuthException]。
  ///
  /// ユーザーが1人もいないときだけ使える。初期設定はメール送信の準備（サーバーの用意）より前に
  /// 進められるよう、ここだけはコードなしでログインする。
  Future<void> setUpAdmin(
    String email,
    String password, {
    String displayName = '',
    String gender = '',
    String address = '',
    String birthDate = '',
    String phone1 = '',
    String phone2 = '',
  }) async {
    final admin = await repository.createInitialAdmin(
      email: email,
      password: password,
      displayName: displayName,
      gender: gender,
      address: address,
      birthDate: birthDate,
      phone1: phone1,
      phone2: phone2,
    );
    _needsSetup = false;
    await _signIn(admin);
  }

  /// ログアウトする。覚えていたログイン状態も消すので、次の起動ではログイン画面になる
  void logout() {
    if (_currentUser == null) return;
    _currentUser = null;
    onLogout?.call();
    final cleared = store?.clear();
    cleared?.catchError((Object e) => debugPrint('[ログイン状態] 削除に失敗: $e'));
    notifyListeners();
  }
}
