import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../24/f24_flag.dart';
import '../24/f24_gate.dart';
import '../24/f24_view.dart';
import '../ar/ar_gate.dart';
import '../ar/ar_view.dart';
import 'mono_form_theme.dart';
import 'auth_repository.dart';
import 'auth_dev_config.dart';
import 'auth_session.dart';
import 'otp.dart';
import 'user.dart';

/// 画面をテストで探すためのキー
const Key kLoginEmailKey = ValueKey('login_email');
const Key kLoginDisplayNameKey = ValueKey('login_display_name');
const Key kLoginAdminGenderKey = ValueKey('login_admin_gender');
const Key kLoginAdminBirthDateKey = ValueKey('login_admin_birth_date');
const Key kLoginAdminAddressKey = ValueKey('login_admin_address');
const Key kLoginAdminPhone1Key = ValueKey('login_admin_phone1');
const Key kLoginAdminPhone2Key = ValueKey('login_admin_phone2');
const Key kLoginPasswordKey = ValueKey('login_password');
const Key kLoginConfirmKey = ValueKey('login_confirm');
const Key kLoginSubmitKey = ValueKey('login_submit');
const Key kLoginCodeKey = ValueKey('login_code');
const Key kLoginResendKey = ValueKey('login_resend');
const Key kLoginBackKey = ValueKey('login_back');

/// 認証コードの送信先の選択肢（種類ごと）を探すキー
Key loginDestinationKey(EmailKind kind) =>
    ValueKey('login_destination_${kind.dbValue}');

/// ログインの手順
enum _Step {
  /// メールアドレスを入力する
  email,

  /// 登録アドレスが複数あるとき、認証コードの送り先を選ぶ
  choose,

  /// 届いた認証コードを入力する
  code,
}

/// ログイン画面。
///
/// ログインは「メールアドレス → （複数登録していれば）送信先を選ぶ → 認証コードを入力」。
/// パスワードは使わない。
///
/// ユーザーが1人もいないとき（[AuthSession.needsSetup]）は、同じ画面が
/// 「初期管理者の作成」になる。作った管理者でそのままログインする。
/// ログインに成功すると [AuthSession] が変わるので、画面の切り替えは呼び出し側が行う。
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.session,
    this.institutionName = '',
    this.onChangeInstitution,
  });

  final AuthSession session;
  final String institutionName;
  final VoidCallback? onChangeInstitution;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _displayName = TextEditingController();
  final _adminAddress = TextEditingController();
  final _adminBirthDate = TextEditingController();
  final _adminPhone1 = TextEditingController();
  final _adminPhone2 = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();

  bool _obscure = true;
  bool _busy = false;
  String? _error;
  String _adminGender = '';

  _Step _step = _Step.email;
  List<LoginDestination> _destinations = const [];
  EmailKind? _selected;

  /// 認証コードを送った先（再送と案内文に使う）
  EmailKind? _sentKind;
  String _sentTo = '';

  bool get _setup => widget.session.needsSetup;

  final _f24Gate = F24Gate();

  @override
  void initState() {
    super.initState();
    // どこにもフォーカスがないときも受け取れるよう、キーボード全体を見る
    if (kF24On) HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  /// true を返すと、そのキーは入力欄に渡らない
  bool _onHardwareKey(KeyEvent event) {
    // この画面が一番手前で、メールアドレスを入力する手順のとき、
    // かつ入力欄を使っていないときだけ数える
    final typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<EditableTextState>() !=
        null;
    final active =
        !typing &&
        !_busy &&
        !_setup &&
        _step == _Step.email &&
        (ModalRoute.of(context)?.isCurrent ?? false);
    if (!active) {
      _f24Gate.clear();
      return false;
    }
    if (!_f24Gate.accept(event)) return false;
    _openF24();
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _email.dispose();
    _displayName.dispose();
    _adminAddress.dispose();
    _adminBirthDate.dispose();
    _adminPhone1.dispose();
    _adminPhone2.dispose();
    _password.dispose();
    _confirm.dispose();
    _code.dispose();
    super.dispose();
  }

  /// 処理の間はボタンを無効にし、想定内のエラーは画面に出す
  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
    // ログインに成功すると、この画面は呼び出し側に置き換えられて消える
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_setup && _step == _Step.email && ArGate.matches(_email.text)) {
      _openAr();
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_setup) {
      await _run(
        () => widget.session.setUpAdmin(
          _email.text,
          _password.text,
          displayName: _displayName.text,
          gender: _adminGender,
          address: _adminAddress.text,
          birthDate: _adminBirthDate.text,
          phone1: _adminPhone1.text,
          phone2: _adminPhone2.text,
        ),
      );
      return;
    }
    switch (_step) {
      case _Step.email:
        await _run(_lookup);
      case _Step.choose:
        final destination = _destinations.firstWhere(
          (d) => d.kind == _selected,
        );
        await _run(() => _sendCode(destination));
      case _Step.code:
        await _run(
          () => widget.session.verifyLoginCode(_email.text, _code.text),
        );
    }
  }

  /// 画面を重ねて開く。戻ったときに入力が残らないよう、先に消す
  void _openF24() {
    if (!kF24On) return;
    _email.clear();
    setState(() => _error = null);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const F24View()));
  }

  void _openAr() {
    FocusScope.of(context).unfocus();
    _email.clear();
    setState(() => _error = null);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const ArView()));
  }

  /// 送信先の候補を調べる。1つだけならそのまま送り、複数なら選ばせる
  Future<void> _lookup() async {
    if (kEmailOnlyLoginForDevelopment) {
      await widget.session.loginWithEmail(_email.text);
      return;
    }
    final list = await widget.session.loginDestinations(_email.text);
    if (!mounted) return;
    if (list.length == 1) {
      await _sendCode(list.first);
      return;
    }
    setState(() {
      _destinations = list;
      _selected = list
          .firstWhere((d) => d.matchesInput, orElse: () => list.first)
          .kind;
      _step = _Step.choose;
    });
  }

  Future<void> _sendCode(LoginDestination destination) async {
    await widget.session.sendLoginCode(_email.text, destination.kind);
    if (!mounted) return;
    setState(() {
      _sentKind = destination.kind;
      _sentTo = destination.masked;
      _code.clear();
      _step = _Step.code;
    });
  }

  Future<void> _resend() => _run(
    () => _sendCode(
      LoginDestination(kind: _sentKind!, masked: _sentTo, matchesInput: false),
    ),
  );

  void _backToEmail() {
    setState(() {
      _step = _Step.email;
      _error = null;
      _code.clear();
    });
  }

  String get _submitLabel {
    if (_setup) return '管理者を作成してログイン';
    switch (_step) {
      case _Step.email:
        return 'コードを送信';
      case _Step.choose:
        return 'このアドレスにコードを送信';
      case _Step.code:
        return 'ログイン';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = monoFormTheme(Theme.of(context));
    final setup = _setup;
    final dark = theme.brightness == Brightness.dark;
    final surface = dark
        ? theme.colorScheme.surfaceContainerHigh
        : Colors.white;
    final borderColor = dark ? theme.colorScheme.outlineVariant : kMonoLine;
    final mutedForeground = dark
        ? theme.colorScheme.onSurfaceVariant
        : kMonoGrey;

    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: dark ? theme.colorScheme.surface : kMonoBackground,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 480;
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 16 : 24,
                  vertical: 28,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 56).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Container(
                        padding: EdgeInsets.all(compact ? 22 : 32),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: borderColor),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x0A000000),
                              blurRadius: 28,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Container(
                                  width: 76,
                                  height: 76,
                                  decoration: BoxDecoration(
                                    color: dark
                                        ? theme
                                              .colorScheme
                                              .surfaceContainerHighest
                                        : kMonoSoft,
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  child: Center(
                                    child: Image.asset(
                                      'assets/icon/icon_toka.png',
                                      height: 58,
                                      cacheWidth:
                                          (58 *
                                                  MediaQuery.devicePixelRatioOf(
                                                    context,
                                                  ))
                                              .ceil(),
                                      fit: BoxFit.contain,
                                      semanticLabel: 'NEXUS',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'NEXUS',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2,
                                ),
                              ),
                              if (widget.institutionName.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  widget.institutionName,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: mutedForeground,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 20),
                              Text(
                                setup ? '初期管理者の作成' : 'ログイン',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _guide(),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: mutedForeground,
                                  height: 1.5,
                                ),
                              ),
                              const SizedBox(height: 24),
                              if (setup)
                                ..._setupFields(theme)
                              else
                                ..._loginFields(theme),
                              if (_error != null) ...[
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFEEEE),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.error_outline,
                                        color: theme.colorScheme.error,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _error!,
                                          style: TextStyle(
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 24),
                              FilledButton(
                                key: kLoginSubmitKey,
                                onPressed: _busy ? null : _submit,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: _busy
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              _submitLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          const Icon(
                                            Icons.arrow_forward_rounded,
                                            size: 18,
                                          ),
                                        ],
                                      ),
                              ),
                              if (!setup && _step == _Step.code) ...[
                                const SizedBox(height: 8),
                                TextButton(
                                  key: kLoginResendKey,
                                  onPressed: _busy ? null : _resend,
                                  child: const Text('コードを再送する'),
                                ),
                              ],
                              if (!setup && _step != _Step.email)
                                TextButton(
                                  key: kLoginBackKey,
                                  onPressed: _busy ? null : _backToEmail,
                                  child: const Text('メールアドレスを入力し直す'),
                                ),
                              if (widget.onChangeInstitution != null &&
                                  _step == _Step.email &&
                                  !setup)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : widget.onChangeInstitution,
                                  child: const Text('教育機関を変更'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// 画面の見出しの下に出す案内文
  String _guide() {
    if (_setup) {
      return 'まだユーザーがいません。最初の管理者を作成してください';
    }
    switch (_step) {
      case _Step.email:
        return '登録しているメールアドレスに、ログイン用の認証コードを送ります';
      case _Step.choose:
        return '認証コードを受け取るメールアドレスを選んでください';
      case _Step.code:
        return '$_sentToに$kOtpLength桁の認証コードを送りました。'
            '${kOtpLifetime.inMinutes}分以内に入力してください';
    }
  }

  List<Widget> _setupFields(ThemeData theme) {
    return [
      TextFormField(
        key: kLoginDisplayNameKey,
        controller: _displayName,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: '管理者名',
          prefixIcon: Icon(Icons.person_outline),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) {
          try {
            validateDisplayName(value ?? '');
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 16),
      Text('基本情報（任意）', style: theme.textTheme.titleSmall),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        key: kLoginAdminGenderKey,
        initialValue: _adminGender.isEmpty ? null : _adminGender,
        decoration: const InputDecoration(
          labelText: '性別',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        items: [
          for (final gender in kGenderOptions)
            DropdownMenuItem(value: gender, child: Text(gender)),
        ],
        onChanged: (value) => setState(() => _adminGender = value ?? ''),
      ),
      const SizedBox(height: 12),
      TextFormField(
        key: kLoginAdminBirthDateKey,
        controller: _adminBirthDate,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: '生年月日',
          helperText: '数字8桁（例: 20050401）',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) {
          if ((value ?? '').isEmpty) return null;
          try {
            validateBirthDate(value!);
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      TextFormField(
        key: kLoginAdminAddressKey,
        controller: _adminAddress,
        decoration: const InputDecoration(
          labelText: '住所',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) {
          if ((value ?? '').trim().isEmpty) return null;
          try {
            validateAddress(value!);
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      TextFormField(
        key: kLoginAdminPhone1Key,
        controller: _adminPhone1,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(
          labelText: '電話番号①（固定・任意）',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) {
          try {
            validatePhone(value ?? '', '電話番号①', required: false);
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      TextFormField(
        key: kLoginAdminPhone2Key,
        controller: _adminPhone2,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(
          labelText: '電話番号②（携帯・任意）',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) {
          try {
            validatePhone(value ?? '', '電話番号②', required: false);
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 16),
      TextFormField(
        key: kLoginEmailKey,
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: 'メールアドレス',
          prefixIcon: Icon(Icons.mail_outline),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: _validateEmail,
      ),
      const SizedBox(height: 16),
      TextFormField(
        key: kLoginPasswordKey,
        controller: _password,
        obscureText: _obscure,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: 'パスワード',
          helperText: '情報変更時の本人確認用（8文字以上）',
          prefixIcon: const Icon(Icons.lock_outline),
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          suffixIcon: IconButton(
            tooltip: _obscure ? '表示する' : '隠す',
            icon: Icon(
              _obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        validator: (value) {
          try {
            validatePassword(value ?? '');
          } on InvalidUserInputException catch (e) {
            return e.message;
          }
          return null;
        },
      ),
      const SizedBox(height: 16),
      TextFormField(
        key: kLoginConfirmKey,
        controller: _confirm,
        obscureText: _obscure,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _submit(),
        decoration: const InputDecoration(
          labelText: 'パスワード（確認）',
          prefixIcon: Icon(Icons.lock_outline),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
        validator: (value) => value != _password.text ? 'パスワードが一致しません' : null,
      ),
    ];
  }

  List<Widget> _loginFields(ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final surface = dark
        ? theme.colorScheme.surfaceContainerHigh
        : Colors.white;
    final borderColor = dark ? theme.colorScheme.outlineVariant : kMonoLine;
    final mutedForeground = dark
        ? theme.colorScheme.onSurfaceVariant
        : kMonoGrey;
    switch (_step) {
      case _Step.email:
        return [
          TextFormField(
            key: kLoginEmailKey,
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.email],
            onFieldSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'メールアドレス',
              prefixIcon: Icon(Icons.mail_outline),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
            ),
            validator: _validateEmail,
          ),
        ];
      case _Step.choose:
        return [
          for (final d in _destinations) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: d.kind == _selected
                    ? theme.colorScheme.secondaryContainer
                    : surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: d.kind == _selected
                      ? theme.colorScheme.secondary
                      : borderColor,
                ),
              ),
              child: ListTile(
                key: loginDestinationKey(d.kind),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                leading: Icon(
                  d.kind == _selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: d.kind == _selected
                      ? theme.colorScheme.onSecondaryContainer
                      : mutedForeground,
                ),
                title: Text(d.kind.label),
                subtitle: Text(d.masked),
                onTap: _busy ? null : () => setState(() => _selected = d.kind),
              ),
            ),
          ],
        ];
      case _Step.code:
        return [
          TextFormField(
            key: kLoginCodeKey,
            controller: _code,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(kOtpLength),
            ],
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
            ),
            onFieldSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: '認証コード',
              prefixIcon: Icon(Icons.pin_outlined),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
            ),
            validator: (value) => (value ?? '').trim().length != kOtpLength
                ? '$kOtpLength桁の認証コードを入力してください'
                : null,
          ),
        ];
    }
  }

  String? _validateEmail(String? value) {
    try {
      validateEmail(value ?? '');
    } on InvalidUserInputException catch (e) {
      return e.message;
    }
    return null;
  }
}
