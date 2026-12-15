import 'package:flutter/material.dart';

import 'auth_repository.dart';

Future<bool> requestPasswordConfirmation(
  BuildContext context, {
  required AuthRepository repository,
  required String userId,
  String message = '変更を保存するため、パスワードを入力してください',
}) async {
  final confirmed = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => PasswordConfirmationScreen(
        repository: repository,
        userId: userId,
        message: message,
      ),
    ),
  );
  return confirmed == true;
}

/// 重要な変更を保存する前に、現在のユーザーのパスワードを再確認する画面。
class PasswordConfirmationScreen extends StatefulWidget {
  const PasswordConfirmationScreen({
    super.key,
    required this.repository,
    required this.userId,
    this.title = 'パスワードを確認',
    this.message = '変更を保存するため、パスワードを入力してください',
  });

  final AuthRepository repository;
  final String userId;
  final String title;
  final String message;

  @override
  State<PasswordConfirmationScreen> createState() =>
      _PasswordConfirmationScreenState();
}

class _PasswordConfirmationScreenState
    extends State<PasswordConfirmationScreen> {
  final _password = TextEditingController();
  bool _checking = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_checking) return;
    if (_password.text.isEmpty) {
      setState(() => _error = 'パスワードを入力してください');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final matched = await widget.repository.confirmPassword(
        userId: widget.userId,
        password: _password.text,
      );
      if (!mounted) return;
      if (matched) {
        Navigator.of(context).pop(true);
      } else {
        setState(() => _error = 'パスワードが違います');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '確認できませんでした。通信状態を確認してください');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.message),
              const SizedBox(height: 20),
              TextField(
                controller: _password,
                autofocus: true,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _confirm(),
                decoration: InputDecoration(
                  labelText: 'パスワード',
                  errorText: _error,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? '表示する' : '隠す',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _checking ? null : _confirm,
                child: Text(_checking ? '確認中…' : '確認して保存'),
              ),
              TextButton(
                onPressed: _checking
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('キャンセル'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
