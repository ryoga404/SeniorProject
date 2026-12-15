import 'package:flutter/material.dart';

import '../school_class/class_repository.dart';
import 'auth_repository.dart';
import 'password_confirmation_screen.dart';
import 'student_course_picker.dart';
import 'user.dart';

/// 画面をテストで探すためのキー
const Key kEditUserLastNameKey = ValueKey('edit_user_last_name');
const Key kEditUserFirstNameKey = ValueKey('edit_user_first_name');
const Key kEditUserDisplayNameKey = ValueKey('edit_user_display_name');
const Key kEditUserLastKanaKey = ValueKey('edit_user_last_kana');
const Key kEditUserFirstKanaKey = ValueKey('edit_user_first_kana');
const Key kEditUserNumberKey = ValueKey('edit_user_number');
const Key kEditUserGenderKey = ValueKey('edit_user_gender');
const Key kEditUserBirthDateKey = ValueKey('edit_user_birth_date');
const Key kEditUserAddressKey = ValueKey('edit_user_address');
const Key kEditUserPhone1Key = ValueKey('edit_user_phone1');
const Key kEditUserPhone2Key = ValueKey('edit_user_phone2');
const Key kEditUserSchoolEmail1Key = ValueKey('edit_user_school_email1');
const Key kEditUserSchoolEmail2Key = ValueKey('edit_user_school_email2');
const Key kEditUserContactEmailKey = ValueKey('edit_user_contact_email');
const Key kEditUserEmailKey = ValueKey('edit_user_email');
const Key kEditUserPasswordKey = ValueKey('edit_user_password');
const Key kEditUserRoleKey = ValueKey('edit_user_role');
const Key kEditUserSubmitKey = ValueKey('edit_user_submit');

/// ユーザー編集画面。
///
/// ユーザー一覧から遷移し、対象ユーザーの登録情報を編集・更新する。
/// 管理者および上位権限ユーザーが利用する。
class UserEditScreen extends StatefulWidget {
  const UserEditScreen({
    super.key,
    required this.user,
    required this.repository,
    required this.updater,
    this.classRepository,
  });

  final AppUser user;
  final AuthRepository repository;
  final AppUser updater;

  /// 学生の所属学科を選ぶための学科一覧の取得元。省略すると、所属学科の選択欄は出さず、
  /// 登録済みの所属学科は変えない
  final ClassRepository? classRepository;

  @override
  State<UserEditScreen> createState() => _UserEditScreenState();
}

class _UserEditScreenState extends State<UserEditScreen> {
  final _formKey = GlobalKey<FormState>();

  final _lastName = TextEditingController();
  final _firstName = TextEditingController();
  final _displayName = TextEditingController();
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

  /// 選んでいる所属学科のID（学生のみ。登録順で、先頭が主となる学科）
  List<String> _courseIds = [];
  bool _obscure = true;
  bool _loading = true;
  bool _saving = false;
  String? _emailError;
  String? _numberError;
  String? _loadError;

  bool get _needsPersonal => _role != UserRole.admin;
  String get _numberLabel => _role == UserRole.student ? '学籍番号' : '教員番号';

  List<TextEditingController> get _controllers => [
    _lastName,
    _firstName,
    _displayName,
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

  @override
  void initState() {
    super.initState();
    _role = widget.user.role;
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await widget.repository.profile(widget.user.id);
      if (!mounted) return;

      _lastName.text = profile.lastName;
      _firstName.text = profile.firstName;
      _displayName.text = profile.user.displayName;
      _lastKana.text = profile.lastNameKana;
      _firstKana.text = profile.firstNameKana;
      _number.text = widget.user.number ?? '';
      _gender = profile.gender;
      _address.text = profile.address;
      _birthDate.text = profile.birthDate;
      _phone1.text = profile.phone1;
      _phone2.text = profile.phone2;
      _courseIds = [...profile.courseIds];
      _email.text = widget.user.email;

      for (final e in profile.emails) {
        if (e.kind == EmailKind.school1) _schoolEmail1.text = e.address;
        if (e.kind == EmailKind.school2) _schoolEmail2.text = e.address;
        if (e.kind == EmailKind.contact) _contactEmail.text = e.address;
      }

      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'プロフィールの読み込みに失敗しました: $e';
      });
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  String? _check(void Function() validate) {
    try {
      validate();
    } on InvalidUserInputException catch (e) {
      return e.message;
    }
    return null;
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

    if (widget.updater.role.isAdmin) {
      final confirmed = await requestPasswordConfirmation(
        context,
        repository: widget.repository,
        userId: widget.updater.id,
        message: '変更を保存するため、管理者パスワードを入力してください',
      );
      if (!mounted || confirmed != true) return;
    }

    setState(() => _saving = true);
    try {
      final updatedUser = await widget.repository.updateUser(
        userId: widget.user.id,
        updaterRole: widget.updater.role,
        data: UpdateUserData(
          role: _role,
          displayName: _displayName.text,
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
          // 学科を選べないときは null（登録済みの学科を変えない）
          courseIds: _role.isStudent && widget.classRepository != null
              ? List.of(_courseIds)
              : null,
        ),
      );

      if (!mounted) return;
      Navigator.of(context).pop(updatedUser);
    } on DuplicateEmailException catch (e) {
      setState(() => _emailError = e.message);
    } on DuplicateUserNumberException catch (e) {
      setState(() => _numberError = e.message);
    } on AuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text('${widget.user.displayName} を編集')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(_loadError!),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () {
                      setState(() => _loading = true);
                      _loadProfile();
                    },
                    child: const Text('再試行'),
                  ),
                ],
              ),
            )
          : Form(
              key: _formKey,
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  16,
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ロール表示 / 選択
                    if (widget.user.role.isTeacher &&
                        widget.updater.role.level > widget.user.role.level) ...[
                      DropdownButtonFormField<UserRole>(
                        key: kEditUserRoleKey,
                        value: _role,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '教員の職種',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final r in UserRole.teacherRoles)
                            if (widget.updater.role.level > r.level)
                            DropdownMenuItem(value: r, child: Text(r.label)),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _role = value);
                        },
                      ),
                    ] else ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('役割（ロール）'),
                        subtitle: Text(
                          widget.user.role.label,
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),

                    if (_role == UserRole.admin) ...[
                      TextFormField(
                        key: kEditUserDisplayNameKey,
                        controller: _displayName,
                        decoration: const InputDecoration(
                          labelText: '管理者名',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) =>
                            _check(() => validateDisplayName(v ?? '')),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        '基本情報',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: kEditUserGenderKey,
                        isExpanded: true,
                        initialValue: kGenderOptions.contains(_gender)
                            ? _gender
                            : null,
                        decoration: const InputDecoration(
                          labelText: '性別（任意）',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final g in kGenderOptions)
                            DropdownMenuItem(value: g, child: Text(g)),
                        ],
                        onChanged: (v) => setState(() => _gender = v ?? ''),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserBirthDateKey,
                        controller: _birthDate,
                        decoration: const InputDecoration(
                          labelText: '生年月日',
                          helperText: '数字8桁（例: 20050401）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        validator: (v) => (v ?? '').isEmpty
                            ? null
                            : _check(() => validateBirthDate(v!)),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserAddressKey,
                        controller: _address,
                        decoration: const InputDecoration(
                          labelText: '住所',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => (v ?? '').trim().isEmpty
                            ? null
                            : _check(() => validateAddress(v!)),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserPhone1Key,
                        controller: _phone1,
                        decoration: const InputDecoration(
                          labelText: '電話番号①（固定・任意）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.phone,
                        validator: (v) => _check(
                          () =>
                              validatePhone(v ?? '', '電話番号①', required: false),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserPhone2Key,
                        controller: _phone2,
                        decoration: const InputDecoration(
                          labelText: '電話番号②（携帯・任意）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.phone,
                        validator: (v) => _check(
                          () =>
                              validatePhone(v ?? '', '電話番号②', required: false),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    // 個人情報（管理者は上の管理者用項目）
                    if (_needsPersonal) ...[
                      Text(
                        '基本情報',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: kEditUserLastNameKey,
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
                              key: kEditUserFirstNameKey,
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
                      const SizedBox(height: 12),
                      if (MediaQuery.sizeOf(context).width < 460) ...[
                        TextFormField(
                          key: kEditUserLastKanaKey,
                          controller: _lastKana,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'せい（ふりがな）',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => _check(
                            () => validateKana(v ?? '', 'せい（ふりがな）'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: kEditUserFirstKanaKey,
                          controller: _firstKana,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'めい（ふりがな）',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => _check(
                            () => validateKana(v ?? '', 'めい（ふりがな）'),
                          ),
                        ),
                      ] else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                key: kEditUserLastKanaKey,
                                controller: _lastKana,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'せい（ふりがな）',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => _check(
                                  () => validateKana(v ?? '', 'せい（ふりがな）'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                key: kEditUserFirstKanaKey,
                                controller: _firstKana,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'めい（ふりがな）',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => _check(
                                  () => validateKana(v ?? '', 'めい（ふりがな）'),
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserNumberKey,
                        controller: _number,
                        decoration: InputDecoration(
                          labelText: _numberLabel,
                          border: const OutlineInputBorder(),
                          errorText: _numberError,
                        ),
                        validator: (v) => _required(v, _numberLabel),
                      ),
                      if (_role == UserRole.student &&
                          widget.classRepository != null) ...[
                        const SizedBox(height: 12),
                        StudentCoursePicker(
                          classRepository: widget.classRepository!,
                          selected: _courseIds,
                          enabled: !_saving,
                          onChanged: (ids) => setState(() => _courseIds = ids),
                        ),
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: kEditUserGenderKey,
                        isExpanded: true,
                        // 以前「その他」「未回答」で保存されたものは選び直してもらう
                        value: kGenderOptions.contains(_gender)
                            ? _gender
                            : null,
                        decoration: const InputDecoration(
                          labelText: '性別（必須）',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final g in kGenderOptions)
                            DropdownMenuItem(value: g, child: Text(g)),
                        ],
                        onChanged: (v) => setState(() => _gender = v ?? ''),
                        validator: (v) => _check(() => validateGender(v ?? '')),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserBirthDateKey,
                        controller: _birthDate,
                        decoration: const InputDecoration(
                          labelText: '生年月日',
                          helperText: '数字8桁（例: 20050401）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        validator: (v) =>
                            _check(() => validateBirthDate(v ?? '')),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserAddressKey,
                        controller: _address,
                        decoration: const InputDecoration(
                          labelText: '住所',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) =>
                            _check(() => validateAddress(v ?? '')),
                      ),
                      const SizedBox(height: 24),

                      // 連絡先
                      Text(
                        '連絡先',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserPhone2Key,
                        controller: _phone2,
                        decoration: const InputDecoration(
                          labelText: '電話番号②（携帯・必須）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.phone,
                        validator: (v) => _check(
                          () => validatePhone(v ?? '', '電話番号②', required: true),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserPhone1Key,
                        controller: _phone1,
                        decoration: const InputDecoration(
                          labelText: '電話番号①（固定・任意）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.phone,
                        validator: (v) => _check(
                          () =>
                              validatePhone(v ?? '', '電話番号①', required: false),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserSchoolEmail1Key,
                        controller: _schoolEmail1,
                        decoration: const InputDecoration(
                          labelText: 'メールアドレス（任意）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (v) => _check(
                          () => validateOptionalEmail(v ?? '', kSchoolEmail1Label),
                        ),
                      ),
                      if (_role == UserRole.student) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: kEditUserSchoolEmail2Key,
                          controller: _schoolEmail2,
                          decoration: const InputDecoration(
                            labelText: 'メールアドレス２（任意）',
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: TextInputType.emailAddress,
                          validator: (v) => _check(
                            () =>
                                validateOptionalEmail(v ?? '', 'メールアドレス２'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserContactEmailKey,
                        controller: _contactEmail,
                        decoration: const InputDecoration(
                          labelText: '予備メールアドレス（任意）',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (v) => _check(
                          () => validateOptionalEmail(v ?? '', kContactEmailLabel),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    // アカウント情報
                    Text(
                      'アカウント情報',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: kEditUserEmailKey,
                      controller: _email,
                      decoration: InputDecoration(
                        labelText: 'ログイン用メールアドレス（代表）',
                        border: const OutlineInputBorder(),
                        errorText: _emailError,
                      ),
                      keyboardType: TextInputType.emailAddress,
                      validator: (v) => _check(() => validateEmail(v ?? '')),
                    ),
                    if (_role.usesPassword) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: kEditUserPasswordKey,
                        controller: _password,
                        obscureText: _obscure,
                        decoration: InputDecoration(
                          labelText: '新しいパスワード',
                          helperText: '変更しない場合は空欄のまま（8文字以上）',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                        validator: (v) {
                          if ((v ?? '').isEmpty) return null;
                          return _check(() => validatePassword(v!));
                        },
                      ),
                    ],

                    const SizedBox(height: 32),
                    FilledButton(
                      key: kEditUserSubmitKey,
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('変更を保存'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
