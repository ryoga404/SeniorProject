import 'package:flutter/material.dart';

import 'auth_repository.dart';
import 'user.dart';

/// 画面をテストで探すためのキー
const Key kNewUserLastNameKey = ValueKey('new_user_last_name');
const Key kNewUserFirstNameKey = ValueKey('new_user_first_name');
const Key kNewUserLastKanaKey = ValueKey('new_user_last_kana');
const Key kNewUserFirstKanaKey = ValueKey('new_user_first_kana');
const Key kNewUserNumberKey = ValueKey('new_user_number');
const Key kNewUserEmailKey = ValueKey('new_user_email');
const Key kNewUserPasswordKey = ValueKey('new_user_password');
const Key kNewUserSubmitKey = ValueKey('new_user_submit');

/// ユーザー作成画面。管理者は教員アカウント、教員は学生アカウントだけを作る。
///
/// - 管理者: 教員だけ作れる
/// - 教員: 学生だけ作れる
///
/// 作れる役割は [creator] のロールで決まり、ありえない役割は選べない
/// （保存先でも同じ制限をかけている）。作成に成功したら入力を空にして、続けて作れる。
class UserCreateScreen extends StatefulWidget {
  const UserCreateScreen({
    super.key,
    required this.repository,
    required this.creator,
  });

  final AuthRepository repository;

  /// ユーザーを作る人（ログイン中のユーザー）
  final AppUser creator;

  @override
  State<UserCreateScreen> createState() => _UserCreateScreenState();
}

class _UserCreateScreenState extends State<UserCreateScreen> {
  final _formKey = GlobalKey<FormState>();
  final _lastName = TextEditingController();
  final _firstName = TextEditingController();
  final _lastKana = TextEditingController();
  final _firstKana = TextEditingController();
  final _number = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  late UserRole _role;
  bool _obscure = true;
  bool _saving = false;
  String? _emailError;
  String? _numberError;

  List<UserRole> get _roles => widget.creator.role.creatableRoles;

  bool get _needsPersonal => _role != UserRole.admin;

  String get _numberLabel => _role == UserRole.student ? '学籍番号' : '教員番号';

  @override
  void initState() {
    super.initState();
    // 作れる役割の先頭（作れない役割のときは、画面側で案内を出す）
    _role = _roles.isEmpty ? UserRole.student : _roles.first;
  }

  @override
  void dispose() {
    for (final c in [
      _lastName,
      _firstName,
      _lastKana,
      _firstKana,
      _number,
      _email,
      _password,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? value, String label) =>
      (value ?? '').trim().isEmpty ? '$labelを入力してください' : null;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _emailError = null;
      _numberError = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _saving = true);
    try {
      final created = await widget.repository.createUser(
        creatorRole: widget.creator.role,
        user: NewUser(
          role: _role,
          email: _email.text,
          password: _password.text,
          lastName: _lastName.text,
          firstName: _firstName.text,
          lastNameKana: _lastKana.text,
          firstNameKana: _firstKana.text,
          number: _number.text,
        ),
      );
      if (!mounted) return;
      _formKey.currentState?.reset();
      for (final c in [
        _lastName,
        _firstName,
        _lastKana,
        _firstKana,
        _number,
        _email,
        _password,
      ]) {
        c.clear();
      }
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${created.role.label}「${created.displayName}」を作成しました',
            ),
          ),
        );
    } on DuplicateEmailException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _emailError = e.message;
      });
      _formKey.currentState?.validate();
    } on DuplicateUserNumberException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _numberError = e.message;
      });
      _formKey.currentState?.validate();
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ユーザーの作成')),
      body: SafeArea(
        child: _roles.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('この役割ではユーザーを作成できません'),
                ),
              )
            : _buildForm(context),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('作成するユーザーの役割', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          if (_roles.length == 1)
            Align(
              alignment: Alignment.centerLeft,
              child: Chip(label: Text(_role.label)),
            )
          else
            SegmentedButton<UserRole>(
              segments: [
                for (final role in _roles)
                  ButtonSegment<UserRole>(value: role, label: Text(role.label)),
              ],
              selected: {_role},
              onSelectionChanged: (selection) => setState(() {
                _role = selection.first;
                _numberError = null;
              }),
            ),
          const SizedBox(height: 4),
          Text(
            '${widget.creator.role.label}は、${_roles.map((r) => r.label).join('・')}を作成できます',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          if (_needsPersonal) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: kNewUserLastNameKey,
                    controller: _lastName,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '姓',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _required(v, '姓'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: kNewUserFirstNameKey,
                    controller: _firstName,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '名',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _required(v, '名'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: kNewUserLastKanaKey,
                    controller: _lastKana,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '姓（フリガナ）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: kNewUserFirstKanaKey,
                    controller: _firstKana,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '名（フリガナ）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: kNewUserNumberKey,
              controller: _number,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: _numberLabel,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_numberError != null) setState(() => _numberError = null);
              },
              validator: (v) => _numberError ?? _required(v, _numberLabel),
            ),
            const SizedBox(height: 16),
          ],
          TextFormField(
            key: kNewUserEmailKey,
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'メールアドレス（ログインID）',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_emailError != null) setState(() => _emailError = null);
            },
            validator: (value) {
              if (_emailError != null) return _emailError;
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
            key: kNewUserPasswordKey,
            controller: _password,
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '初期パスワード（$kMinPasswordLength文字以上）',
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
              try {
                validatePassword(value ?? '');
              } on InvalidUserInputException catch (e) {
                return e.message;
              }
              return null;
            },
          ),
          const SizedBox(height: 32),
          FilledButton(
            key: kNewUserSubmitKey,
            onPressed: _saving ? null : _save,
            child: const Text('作成する'),
          ),
        ],
      ),
    );
  }
}
