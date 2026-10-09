import 'package:flutter/material.dart';

import 'auth_repository.dart';
import 'auth_session.dart';

/// 画面をテストで探すためのキー
const Key kLoginEmailKey = ValueKey('login_email');
const Key kLoginPasswordKey = ValueKey('login_password');
const Key kLoginConfirmKey = ValueKey('login_confirm');
const Key kLoginSubmitKey = ValueKey('login_submit');

/// ログイン画面。
///
/// ユーザーが1人もいないとき（[AuthSession.needsSetup]）は、同じ画面が
/// 「初期管理者の作成」になる。作った管理者でそのままログインする。
/// ログインに成功すると [AuthSession] が変わるので、画面の切り替えは呼び出し側が行う。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.session});

  final AuthSession session;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  bool _obscure = true;
  bool _busy = false;
  String? _error;

  bool get _setup => widget.session.needsSetup;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_setup) {
        await widget.session.setUpAdmin(_email.text, _password.text);
      } else {
        await widget.session.login(_email.text, _password.text);
      }
      // 成功すると、呼び出し側がこの画面をホームに置き換える
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final setup = _setup;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.hub_outlined,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'NEXUS',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      setup ? '初期管理者の作成' : 'ログイン',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (setup) ...[
                      const SizedBox(height: 8),
                      Text(
                        'まだユーザーがいません。最初の管理者を作成してください',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    TextFormField(
                      key: kLoginEmailKey,
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(
                        labelText: 'メールアドレス',
                        prefixIcon: Icon(Icons.mail_outline),
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        try {
                          validateEmail(value ?? '');
                        } on InvalidUserInputException catch (e) {
                          return e.message;
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: kLoginPasswordKey,
                      controller: _password,
                      obscureText: _obscure,
                      textInputAction:
                          setup ? TextInputAction.next : TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      onFieldSubmitted: setup ? null : (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'パスワード',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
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
                        if (!setup) {
                          return (value ?? '').isEmpty
                              ? 'パスワードを入力してください'
                              : null;
                        }
                        try {
                          validatePassword(value ?? '');
                        } on InvalidUserInputException catch (e) {
                          return e.message;
                        }
                        return null;
                      },
                    ),
                    if (setup) ...[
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
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) => value != _password.text
                            ? 'パスワードが一致しません'
                            : null,
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      key: kLoginSubmitKey,
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(setup ? '管理者を作成してログイン' : 'ログイン'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
