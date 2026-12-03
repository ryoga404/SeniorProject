import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../class_room/local_file_service.dart';
import '../school_class/class_repository.dart';
import 'auth_repository.dart';
import 'kana_auto_fill.dart';
import 'student_course_picker.dart';
import 'user.dart';
import 'user_csv_import_view.dart';

/// 画面をテストで探すためのキー
const Key kNewUserLastNameKey = ValueKey('new_user_last_name');
const Key kNewUserFirstNameKey = ValueKey('new_user_first_name');
const Key kNewUserLastKanaKey = ValueKey('new_user_last_kana');
const Key kNewUserFirstKanaKey = ValueKey('new_user_first_kana');
const Key kNewUserGenderKey = ValueKey('new_user_gender');
const Key kNewUserBirthDateKey = ValueKey('new_user_birth_date');
const Key kNewUserAddressKey = ValueKey('new_user_address');
const Key kNewUserPhone1Key = ValueKey('new_user_phone1');
const Key kNewUserPhone2Key = ValueKey('new_user_phone2');
const Key kNewUserSchoolEmail1Key = ValueKey('new_user_school_email1');
const Key kNewUserSchoolEmail2Key = ValueKey('new_user_school_email2');
const Key kNewUserContactEmailKey = ValueKey('new_user_contact_email');
const Key kNewUserNumberKey = ValueKey('new_user_number');
const Key kNewUserEmailKey = ValueKey('new_user_email');
const Key kNewUserPasswordKey = ValueKey('new_user_password');
const Key kNewUserSubmitKey = ValueKey('new_user_submit');
const Key kNewUserRoleKey = ValueKey('new_user_role');
const Key kNewUserTabsKey = ValueKey('new_user_tabs');

/// ユーザー作成画面。作れる役割は作る人の役割で決まる。
///
/// - 管理者: 教員(すべての職種)と学生
/// - 教員（上位）: 教員（通常）・就職・事務・広報
/// - 教員（通常）: 学生のみ
/// - それ以外: 作れない
///
/// 作れる役割は [UserRole.creatableRoles] で決まり、作れない役割は選べない
/// （保存先でも同じ制限をかけている）。作成に成功したら入力を空にして、続けて作れる。
///
/// 学生を作れる人（管理者・教員（上位・通常））には、上部のタブで「単一ユーザー」（1人ずつ作る）と
/// 「CSV一括登録」（学生アカウントだけをCSVからまとめて作る）を出す。学生を作れない人は、
/// タブを出さず1人ずつ作る画面だけを出す。
class UserCreateScreen extends StatefulWidget {
  const UserCreateScreen({
    super.key,
    required this.repository,
    required this.creator,
    this.fileService = const FilePickerLocalFileService(),
    this.classRepository,
  });

  final AuthRepository repository;

  /// ユーザーを作る人（ログイン中のユーザー）
  final AppUser creator;

  /// CSV一括登録で、ファイルを選ぶ・ひな形を保存する窓口（テストでは偽物に差し替える）
  final LocalFileService fileService;

  /// 学生の所属学科を選ぶための学科一覧の取得元。省略すると、所属学科の選択欄は出さない
  final ClassRepository? classRepository;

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
  final _address = TextEditingController();
  final _birthDate = TextEditingController();
  final _phone1 = TextEditingController();
  final _phone2 = TextEditingController();
  final _schoolEmail1 = TextEditingController();
  final _schoolEmail2 = TextEditingController();
  final _contactEmail = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  late UserRole _role;
  String _gender = '';
  String? _genderError;

  /// 選んだ所属学科のID（学生のみ。選んだ順で、先頭が主となる学科）
  List<String> _courseIds = [];

  /// 姓・名の入力に合わせて、ふりがなを自動で入れる（あとから編集できる）
  late final KanaAutoFill _lastKanaFill;
  late final KanaAutoFill _firstKanaFill;
  bool _obscure = true;
  bool _saving = false;
  String? _emailError;
  String? _numberError;

  List<UserRole> get _roles => widget.creator.role.creatableRoles;

  bool get _needsPersonal => _role != UserRole.admin;

  String get _numberLabel => _role == UserRole.student ? '学籍番号' : '教員番号';

  /// 入力欄すべて（破棄・クリアをまとめて行うため）
  List<TextEditingController> get _controllers => [
    _lastName,
    _firstName,
    _lastKana,
    _firstKana,
    _number,
    _address,
    _birthDate,
    _phone1,
    _phone2,
    _schoolEmail1,
    _schoolEmail2,
    _contactEmail,
    _email,
    _password,
  ];

  /// 入力チェック関数を、フォームの validator が返すエラーメッセージ（問題なしなら null）に変える
  String? _check(void Function() validate) {
    try {
      validate();
    } on InvalidUserInputException catch (e) {
      return e.message;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    // 作れる役割の先頭（作れない役割のときは、画面側で案内を出す）
    _role = _roles.isEmpty ? UserRole.student : _roles.first;
    _lastKanaFill = KanaAutoFill(source: _lastName, target: _lastKana);
    _firstKanaFill = KanaAutoFill(source: _firstName, target: _firstKana);
  }

  @override
  void dispose() {
    _lastKanaFill.dispose();
    _firstKanaFill.dispose();
    for (final c in _controllers) {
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
      _genderError = null;
    });
    final formValid = _formKey.currentState?.validate() ?? false;
    // 性別は必須（未回答・その他は廃止）
    if (_needsPersonal && _gender.isEmpty) {
      setState(() => _genderError = '性別を選択してください');
      return;
    }
    if (!formValid) return;

    setState(() => _saving = true);
    try {
      final created = await widget.repository.createUser(
        creatorRole: widget.creator.role,
        user: NewUser(
          role: _role,
          email: _email.text,
          password: _role.usesPassword ? _password.text : '',
          lastName: _lastName.text,
          firstName: _firstName.text,
          lastNameKana: _lastKana.text,
          firstNameKana: _firstKana.text,
          number: _number.text,
          gender: _gender,
          address: _address.text,
          birthDate: _birthDate.text,
          schoolEmail1: _schoolEmail1.text,
          schoolEmail2: _schoolEmail2.text,
          phone1: _phone1.text,
          phone2: _phone2.text,
          contactEmail: _contactEmail.text,
          courseIds: _role == UserRole.student ? List.of(_courseIds) : const [],
        ),
      );
      if (!mounted) return;
      _formKey.currentState?.reset();
      for (final c in _controllers) {
        c.clear();
      }
      setState(() {
        _gender = '';
        _genderError = null;
        _courseIds = [];
        _saving = false;
      });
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
    if (_roles.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('ユーザーの作成')),
        body: const SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('この役割ではユーザーを作成できません'),
            ),
          ),
        ),
      );
    }
    // 一括登録（CSV）は学生だけ。学生を作れない役割には、タブを出さず1人ずつの画面だけを出す
    if (!_roles.contains(UserRole.student)) {
      return Scaffold(
        appBar: AppBar(title: const Text('ユーザーの作成')),
        body: SafeArea(child: _buildForm(context)),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('ユーザーの作成'),
          bottom: const TabBar(
            key: kNewUserTabsKey,
            tabs: [
              Tab(text: '単一ユーザー'),
              Tab(text: 'CSV一括登録（学生のみ）'),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [
              // タブを切り替えても、入力途中の内容を失わないようにする
              _KeepAliveTab(child: _buildForm(context)),
              _KeepAliveTab(
                child: UserCsvImportView(
                  repository: widget.repository,
                  creator: widget.creator,
                  fileService: widget.fileService,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);

    return Form(
      key: _formKey,
      // 項目が多いので、すべて確実に構築されるよう ListView ではなく Column をスクロールさせる
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('作成するユーザーの役割', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            if (_roles.length == 1)
              Align(
                alignment: Alignment.centerLeft,
                child: Chip(label: Text(_role.label)),
              )
            else
              DropdownButtonFormField<UserRole>(
                key: kNewUserRoleKey,
                initialValue: _role,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final role in _roles)
                    DropdownMenuItem<UserRole>(
                      value: role,
                      child: Text(role.label),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (role) {
                        if (role == null) return;
                        setState(() {
                          _role = role;
                          _numberError = null;
                          // パスワードを持たない役割に切り替えたとき、入力済みのものを残さない
                          if (!_role.usesPassword) _password.clear();
                        });
                      },
              ),
            const SizedBox(height: 4),
            Text(
              '${widget.creator.role.label}は、${_roles.map((r) => r.label).join('・')}を作成できます',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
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
                        labelText: 'せい（ふりがな・自動入力、編集可）',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          _check(() => validateKana(v ?? '', 'せい（ふりがな）')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      key: kNewUserFirstKanaKey,
                      controller: _firstKana,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'めい（ふりがな・自動入力、編集可）',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          _check(() => validateKana(v ?? '', 'めい（ふりがな）')),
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
              if (_role == UserRole.student &&
                  widget.classRepository != null) ...[
                const SizedBox(height: 20),
                StudentCoursePicker(
                  classRepository: widget.classRepository!,
                  selected: _courseIds,
                  enabled: !_saving,
                  onChanged: (ids) => setState(() => _courseIds = ids),
                ),
              ],
              const SizedBox(height: 20),
              Text('性別（必須）', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                key: kNewUserGenderKey,
                showSelectedIcon: false,
                emptySelectionAllowed: true,
                segments: [
                  for (final g in kGenderOptions)
                    ButtonSegment<String>(value: g, label: Text(g)),
                ],
                selected: _gender.isEmpty ? <String>{} : {_gender},
                onSelectionChanged: (selection) => setState(() {
                  _gender = selection.isEmpty ? '' : selection.first;
                  _genderError = null;
                }),
              ),
              if (_genderError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _genderError!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              const SizedBox(height: 16),
              TextFormField(
                key: kNewUserBirthDateKey,
                controller: _birthDate,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(8),
                ],
                decoration: const InputDecoration(
                  labelText: '生年月日（8桁・例: 20050401）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _check(() => validateBirthDate(v ?? '')),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: kNewUserAddressKey,
                controller: _address,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '住所（住民票に登録されている所在地）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _check(() => validateAddress(v ?? '')),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: kNewUserPhone1Key,
                controller: _phone1,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '電話番号①（固定電話・任意）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _check(
                  () => validatePhone(v ?? '', '電話番号①', required: false),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: kNewUserPhone2Key,
                controller: _phone2,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '電話番号②（携帯電話）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _check(
                  () => validatePhone(v ?? '', '電話番号②', required: true),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: kNewUserSchoolEmail1Key,
                controller: _schoolEmail1,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '学校配布メールアドレス①（Microsoft・任意）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _check(
                  () => validateOptionalEmail(v ?? '', '学校配布メールアドレス①'),
                ),
              ),
              const SizedBox(height: 16),
              if (_role == UserRole.student) ...[
                TextFormField(
                  key: kNewUserSchoolEmail2Key,
                  controller: _schoolEmail2,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '学校配布メールアドレス②（Google・任意）',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => _check(
                    () => validateOptionalEmail(v ?? '', '学校配布メールアドレス②'),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              TextFormField(
                key: kNewUserContactEmailKey,
                controller: _contactEmail,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '連絡用メールアドレス（個人・任意）',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    _check(() => validateOptionalEmail(v ?? '', '連絡用メールアドレス')),
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              key: kNewUserEmailKey,
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'メールアドレス（ログインID・認証コードの送り先）',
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
            if (_role.usesPassword)
              TextFormField(
                key: kNewUserPasswordKey,
                controller: _password,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: '初期パスワード（$kMinPasswordLength文字以上・情報変更時の本人確認用）',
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
              )
            else
              Text(
                '学生はパスワードなしで、メールアドレスだけで登録します。'
                'ログインは、メールで届く認証コードで行います',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 32),
            FilledButton(
              key: kNewUserSubmitKey,
              onPressed: _saving ? null : _save,
              child: const Text('作成する'),
            ),
          ],
        ),
      ),
    );
  }
}

/// タブを切り替えても、中身（入力途中の内容など）を捨てないための入れ物
class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
