import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../class_room/local_file_service.dart';
import '../school_class/class_repository.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'address_parts.dart';
import 'auth_repository.dart';
import 'birth_date_input_formatter.dart';
import 'kana_auto_fill.dart';
import 'mono_form_theme.dart';
import 'password_confirmation_screen.dart';
import 'postal_code_lookup.dart';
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

/// 住所の「番地以降」の欄（以前の住所1欄と同じキー）
const Key kNewUserAddressKey = ValueKey('new_user_address');
const Key kNewUserPostalCodeKey = ValueKey('new_user_postal_code');
const Key kNewUserPrefectureKey = ValueKey('new_user_prefecture');
const Key kNewUserCityKey = ValueKey('new_user_city');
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
/// - 管理者: 管理者（最大3人）、教員（すべての職種）と学生
/// - 教員（上位）: 教員（通常）・就職・事務・広報
/// - 教員（通常）: 学生のみ
/// - それ以外: 作れない
///
/// 作れる役割は [UserRole.creatableRoles] で決まり、作れない役割は選べない
/// （保存先でも同じ制限をかけている）。作成に成功したら入力を空にして、続けて作れる。
///
/// 学生を作れる人（管理者・教員（上位・通常））には、上部の切り替えで「単一ユーザー」（1人ずつ作る）と
/// 「CSV一括登録」（学生アカウントだけをCSVからまとめて作る）を出す。学生を作れない人は、
/// 切り替えを出さず1人ずつ作る画面だけを出す。
///
/// 住所は「郵便番号・都道府県・市区町村・番地以降」に分けて入力し、保存するときに1つの文字列に
/// 合体させる（DB の住所の項目は変えない）。郵便番号を7桁入れると、都道府県と市区町村（町域まで。
/// 例: 北九州市門司区大里原町）を自動で入れる。
class UserCreateScreen extends StatefulWidget {
  const UserCreateScreen({
    super.key,
    required this.repository,
    required this.creator,
    this.fileService = const FilePickerLocalFileService(),
    this.classRepository,
    this.postalLookup,
  });

  final AuthRepository repository;

  /// ユーザーを作る人（ログイン中のユーザー）
  final AppUser creator;

  /// CSV一括登録で、ファイルを選ぶ・ひな形を保存する窓口（テストでは偽物に差し替える）
  final LocalFileService fileService;

  /// 学生の所属学科を選ぶための学科一覧の取得元。省略すると、所属学科の選択欄は出さない
  final ClassRepository? classRepository;

  /// 郵便番号から住所を引く窓口。省略すると zipcloud を使う（テストでは偽物に差し替える）
  final PostalCodeLookup? postalLookup;

  @override
  State<UserCreateScreen> createState() => _UserCreateScreenState();
}

class _UserCreateScreenState extends State<UserCreateScreen> {
  final _formKey = GlobalKey<FormState>();
  final _prefectureKey = GlobalKey<FormFieldState<String>>();
  final _lastName = TextEditingController();
  final _firstName = TextEditingController();
  final _lastKana = TextEditingController();
  final _firstKana = TextEditingController();
  final _number = TextEditingController();
  final _postalCode = TextEditingController();
  final _city = TextEditingController();
  final _addressRest = TextEditingController();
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
  String? _prefecture;

  /// true のとき、1人ずつの入力の代わりにCSV一括登録を出す
  bool _csvMode = false;

  /// 選んだ所属学科のID（学生のみ。選んだ順で、先頭が主となる学科）
  List<String> _courseIds = [];

  /// 姓・名の入力に合わせて、ふりがなを自動で入れる（あとから編集できる）
  late final KanaAutoFill _lastKanaFill;
  late final KanaAutoFill _firstKanaFill;
  late final PostalCodeLookup _postalLookup;
  bool _obscure = true;
  bool _saving = false;
  int? _adminCount;
  String? _emailError;
  String? _numberError;

  /// 郵便番号の検索中か・検索結果のひとこと。新しい検索を始めたら、古い検索の結果は捨てる
  bool _postalSearching = false;
  String? _postalMessage;
  int _postalRequest = 0;

  List<UserRole> get _roles {
    final roles = widget.creator.role.creatableRoles;
    if (widget.creator.role.isAdmin &&
        (_adminCount ?? 0) >= kMaxAdminUsers) {
      return roles.where((role) => role != UserRole.admin).toList();
    }
    return roles;
  }

  bool get _needsPersonal => _role != UserRole.admin;

  String get _numberLabel => _role == UserRole.student ? '学籍番号' : '教員番号';

  /// 入力欄すべて（破棄・クリアをまとめて行うため）
  List<TextEditingController> get _controllers => [
    _lastName,
    _firstName,
    _lastKana,
    _firstKana,
    _number,
    _postalCode,
    _city,
    _addressRest,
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
    if (widget.creator.role.isAdmin) unawaited(_loadAdminCount());
    _lastKanaFill = KanaAutoFill(source: _lastName, target: _lastKana);
    _firstKanaFill = KanaAutoFill(source: _firstName, target: _firstKana);
    _postalLookup = widget.postalLookup ?? ZipCloudPostalCodeLookup();
  }

  Future<void> _loadAdminCount() async {
    try {
      final users = await widget.repository.allUsers();
      if (!mounted) return;
      setState(() {
        _adminCount = users.where((user) => user.role.isAdmin).length;
        if (_adminCount! >= kMaxAdminUsers && _role == UserRole.admin) {
          _role = _roles.first;
        }
      });
    } catch (_) {
      // 作成時の上限判定はサーバーでも行う。
    }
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

  /// 郵便番号が7桁そろったら、都道府県と市区町村を自動で入れる。
  /// 見つからない・通信できないときは、メッセージを出して手入力に任せる
  Future<void> _onPostalCodeChanged(String value) async {
    final digits = postalCodeDigits(value);
    final request = ++_postalRequest;
    if (digits.length != 7) {
      if (_postalSearching || _postalMessage != null) {
        setState(() {
          _postalSearching = false;
          _postalMessage = null;
        });
      }
      return;
    }
    setState(() {
      _postalSearching = true;
      _postalMessage = null;
    });
    try {
      final found = await _postalLookup.find(digits);
      if (!mounted || request != _postalRequest) return;
      if (found == null || !kPrefectures.contains(found.prefecture)) {
        setState(() {
          _postalSearching = false;
          _postalMessage = '該当する住所が見つかりません。手入力してください';
        });
        return;
      }
      _prefecture = found.prefecture;
      _prefectureKey.currentState?.didChange(found.prefecture);
      _city.text = found.cityAndTown;
      setState(() {
        _postalSearching = false;
        _postalMessage = '郵便番号から入力しました';
      });
    } catch (_) {
      if (!mounted || request != _postalRequest) return;
      setState(() {
        _postalSearching = false;
        _postalMessage = '住所を自動入力できませんでした。手入力してください';
      });
    }
  }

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

    // 住所の4つの欄を、DB の「住所」1項目に合体させる
    var address = '';
    if (_needsPersonal) {
      try {
        address = composeAddress(
          postalCode: _postalCode.text,
          prefecture: _prefecture ?? '',
          city: _city.text,
          rest: _addressRest.text,
        );
      } on InvalidUserInputException catch (e) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
    }

    if (widget.creator.role.isAdmin) {
      final confirmed = await requestPasswordConfirmation(
        context,
        repository: widget.repository,
        userId: widget.creator.id,
        message: 'ユーザーを作成するため、管理者パスワードを入力してください',
      );
      if (!mounted || !confirmed) return;
    }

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
          address: address,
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
      _postalRequest++;
      setState(() {
        _gender = '';
        _genderError = null;
        _prefecture = null;
        _postalSearching = false;
        _postalMessage = null;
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
    final theme = monoFormTheme(Theme.of(context));
    return Theme(data: theme, child: _buildScaffold(theme));
  }

  Widget _buildScaffold(ThemeData theme) {
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final standalonePushed = !shellEmbedded && Navigator.of(context).canPop();
    final appBar =
        standalonePushed ? AppBar(title: const Text('ユーザーの作成')) : null;
    if (_roles.isEmpty) {
      return Scaffold(
        appBar: appBar,
        body: SafeArea(
          top: !shellEmbedded && !standalonePushed,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!shellEmbedded && !standalonePushed)
                _buildHeader(showSwitch: false),
              const Expanded(
                child: Center(child: Text('この役割ではユーザーを作成できません')),
              ),
            ],
          ),
        ),
      );
    }
    // 一括登録（CSV）は学生だけ。学生を作れない役割には、切り替えを出さず1人ずつの画面だけを出す
    final canImport = _roles.contains(UserRole.student);
    return Scaffold(
      appBar: appBar,
      body: SafeArea(
        top: !shellEmbedded && !standalonePushed,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(
              showSwitch: canImport,
              showTitle: !shellEmbedded && !standalonePushed,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  // 切り替えても、入力途中の内容を失わないよう、両方を作ったまま重ねておく
                  child: IndexedStack(
                    sizing: StackFit.expand,
                    index: canImport && _csvMode ? 1 : 0,
                    children: [
                      _buildForm(theme),
                      if (canImport)
                        UserCsvImportView(
                          repository: widget.repository,
                          creator: widget.creator,
                          fileService: widget.fileService,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader({required bool showSwitch, bool showTitle = true}) {
    if (!showTitle && !showSwitch) return const SizedBox.shrink();
    final compact = isCompactViewport(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, showTitle ? 12 : 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle)
            Row(
              children: [
                Icon(
                  Icons.person_add_alt_1_outlined,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'ユーザーの作成',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          if (showSwitch) ...[
            if (showTitle) const SizedBox(height: 8),
            SegmentedButton<bool>(
              key: kNewUserTabsKey,
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  icon: compact
                      ? null
                      : const Icon(Icons.person_outline, size: 18),
                  label: const Text('単一ユーザー', maxLines: 1),
                ),
                ButtonSegment(
                  value: true,
                  icon: compact
                      ? null
                      : const Icon(Icons.upload_file_outlined, size: 18),
                  label: const Text('CSV一括登録', maxLines: 1),
                ),
              ],
              selected: {_csvMode},
              onSelectionChanged: (value) =>
                  setState(() => _csvMode = value.first),
            ),
          ],
        ],
      ),
    );
  }

  /// 白い枠の中に項目をまとめる区切り。項目の間は同じ幅で空ける
  Widget _section(String title, List<Widget> children) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: dark ? colors.surfaceContainerHigh : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: dark ? colors.outlineVariant : kMonoLine,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            children[i],
          ],
        ],
      ),
    );
  }

  /// 入力した8桁の生年月日を「2005年4月1日」の形で見せる（8桁そろうまでは案内の文）
  String get _birthDateHelper {
    final text = _birthDate.text;
    if (text.length == 8) {
      return '${int.parse(text.substring(0, 4))}年'
          '${int.parse(text.substring(4, 6))}月'
          '${int.parse(text.substring(6, 8))}日';
    }
    return '数字8桁（年4桁・月2桁・日2桁）';
  }

  Widget _buildForm(ThemeData theme) {
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final stackNarrow = MediaQuery.sizeOf(context).width < 460;

    return Form(
      key: _formKey,
      // 項目が多いので、すべて確実に構築されるよう ListView ではなく Column をスクロールさせる
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _section('役割', [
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
                  decoration: const InputDecoration(labelText: '作成するユーザーの役割'),
                  items: [
                    for (final role in _roles)
                      DropdownMenuItem<UserRole>(
                        value: role,
                        child: Text(
                          role == UserRole.admin
                              ? '管理者（最大${kMaxAdminUsers}人）'
                              : role.label,
                        ),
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
              Text(
                '${widget.creator.role.label}が作成できるのは、${_roles.map((r) => r.label).join('・')}です',
                style: muted,
              ),
              if (widget.creator.role.isAdmin)
                Text(
                  _adminCount != null && _adminCount! >= kMaxAdminUsers
                      ? '管理者は上限の${kMaxAdminUsers}人に達しています'
                      : _adminCount == null
                      ? '管理者は全体で最大${kMaxAdminUsers}人まで作成できます'
                      : '管理者は全体で最大${kMaxAdminUsers}人まで作成できます'
                            '（現在 $_adminCount 人）',
                  style: muted,
                ),
            ]),
            if (_needsPersonal) ...[
              _section('基本情報', [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: kNewUserLastNameKey,
                        controller: _lastName,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: '姓'),
                        validator: (v) => _required(v, '姓'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        key: kNewUserFirstNameKey,
                        controller: _firstName,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: '名'),
                        validator: (v) => _required(v, '名'),
                      ),
                    ),
                  ],
                ),
                if (stackNarrow) ...[
                  TextFormField(
                    key: kNewUserLastKanaKey,
                    controller: _lastKana,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'せい（ふりがな）',
                    ),
                    validator: (v) => _check(
                      () => validateKana(v ?? '', 'せい（ふりがな）'),
                    ),
                  ),
                  TextFormField(
                    key: kNewUserFirstKanaKey,
                    controller: _firstKana,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'めい（ふりがな）',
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
                          key: kNewUserLastKanaKey,
                          controller: _lastKana,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'せい（ふりがな）',
                          ),
                          validator: (v) => _check(
                            () => validateKana(v ?? '', 'せい（ふりがな）'),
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
                            labelText: 'めい（ふりがな）',
                          ),
                          validator: (v) => _check(
                            () => validateKana(v ?? '', 'めい（ふりがな）'),
                          ),
                        ),
                      ),
                    ],
                  ),
                TextFormField(
                  key: kNewUserNumberKey,
                  controller: _number,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(labelText: _numberLabel),
                  onChanged: (_) {
                    if (_numberError != null) {
                      setState(() => _numberError = null);
                    }
                  },
                  validator: (v) => _numberError ?? _required(v, _numberLabel),
                ),
                if (_role == UserRole.student &&
                    widget.classRepository != null)
                  StudentCoursePicker(
                    classRepository: widget.classRepository!,
                    selected: _courseIds,
                    enabled: !_saving,
                    onChanged: (ids) => setState(() => _courseIds = ids),
                  ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '性別（必須）',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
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
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
                TextFormField(
                  key: kNewUserBirthDateKey,
                  controller: _birthDate,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    BirthDateInputFormatter(),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: '生年月日',
                    hintText: '20050401',
                    helperText: _birthDateHelper,
                  ),
                  validator: (v) => _check(() => validateBirthDate(v ?? '')),
                ),
              ]),
              _section('住所', [
                if (stackNarrow) ...[
                  TextFormField(
                    key: kNewUserPostalCodeKey,
                    controller: _postalCode,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(7),
                    ],
                    onChanged: _onPostalCodeChanged,
                    decoration: InputDecoration(
                      labelText: '郵便番号',
                      hintText: '3730000',
                      prefixText: '〒 ',
                      suffixIcon: _postalSearching
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : null,
                    ),
                    validator: (v) => _check(
                      () => validatePostalCode(postalCodeDigits(v ?? '')),
                    ),
                  ),
                  KeyedSubtree(
                    key: kNewUserPrefectureKey,
                    child: DropdownButtonFormField<String>(
                      key: _prefectureKey,
                      isExpanded: true,
                      menuMaxHeight: 320,
                      decoration: const InputDecoration(
                        labelText: '都道府県',
                      ),
                      items: [
                        for (final p in kPrefectures)
                          DropdownMenuItem(value: p, child: Text(p)),
                      ],
                      onChanged: (value) => _prefecture = value,
                      validator: (v) =>
                          _check(() => validatePrefecture(v ?? '')),
                    ),
                  ),
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 168,
                        child: TextFormField(
                          key: kNewUserPostalCodeKey,
                          controller: _postalCode,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(7),
                          ],
                          onChanged: _onPostalCodeChanged,
                          decoration: InputDecoration(
                            labelText: '郵便番号',
                            hintText: '3730000',
                            prefixText: '〒 ',
                            suffixIcon: _postalSearching
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          validator: (v) => _check(
                            () => validatePostalCode(postalCodeDigits(v ?? '')),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        // テストからは外側のキーで探す（中身は値を後から差し替えるため別のキーを持つ）
                        child: KeyedSubtree(
                          key: kNewUserPrefectureKey,
                          child: DropdownButtonFormField<String>(
                            key: _prefectureKey,
                            isExpanded: true,
                            menuMaxHeight: 320,
                            decoration: const InputDecoration(
                              labelText: '都道府県',
                            ),
                            items: [
                              for (final p in kPrefectures)
                                DropdownMenuItem(value: p, child: Text(p)),
                            ],
                            // 郵便番号から入れるときは didChange で値を差し替える。その際ここが呼ばれるので、常に設定しておく
                            onChanged: (value) => _prefecture = value,
                            validator: (v) =>
                                _check(() => validatePrefecture(v ?? '')),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (_postalMessage != null)
                  Text(_postalMessage!, style: muted),
                TextFormField(
                  key: kNewUserCityKey,
                  controller: _city,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '市区町村'),
                  validator: (v) => _check(() => validateCity(v ?? '')),
                ),
                TextFormField(
                  key: kNewUserAddressKey,
                  controller: _addressRest,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '番地以降の住所',
                    helperText: '町名・番地・建物名・部屋番号',
                  ),
                  validator: (v) => _check(() {
                    validateAddressRest(v ?? '');
                    // 合体したあとの長さが上限を超えていないか
                    validateAddress(
                      '〒000-0000 ${_prefecture ?? ''}${_city.text.trim()}${(v ?? '').trim()}',
                    );
                  }),
                ),
              ]),
              _section('連絡先', [
                TextFormField(
                  key: kNewUserPhone1Key,
                  controller: _phone1,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '電話番号①（固定電話・任意）',
                  ),
                  validator: (v) => _check(
                    () => validatePhone(v ?? '', '電話番号①', required: false),
                  ),
                ),
                TextFormField(
                  key: kNewUserPhone2Key,
                  controller: _phone2,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '電話番号②（携帯電話）',
                  ),
                  validator: (v) => _check(
                    () => validatePhone(v ?? '', '電話番号②', required: true),
                  ),
                ),
                TextFormField(
                  key: kNewUserSchoolEmail1Key,
                  controller: _schoolEmail1,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'メールアドレス',
                    helperText: '任意',
                  ),
                  validator: (v) => _check(
                    () => validateOptionalEmail(v ?? '', kSchoolEmail1Label),
                  ),
                ),
                if (_role == UserRole.student)
                  TextFormField(
                    key: kNewUserSchoolEmail2Key,
                    controller: _schoolEmail2,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'メールアドレス２',
                      helperText: '任意',
                    ),
                    validator: (v) => _check(
                      () => validateOptionalEmail(v ?? '', 'メールアドレス２'),
                    ),
                  ),
                TextFormField(
                  key: kNewUserContactEmailKey,
                  controller: _contactEmail,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '予備メールアドレス（個人・任意）',
                  ),
                  validator: (v) => _check(
                    () => validateOptionalEmail(v ?? '', kContactEmailLabel),
                  ),
                ),
              ]),
            ],
            _section('アカウント', [
              TextFormField(
                key: kNewUserEmailKey,
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'メールアドレス（ログインID）',
                  helperText: '認証コードの送り先になります',
                ),
                onChanged: (_) {
                  if (_emailError != null) setState(() => _emailError = null);
                },
                validator: (value) {
                  if (_emailError != null) return _emailError;
                  return _check(() => validateEmail(value ?? ''));
                },
              ),
              if (_role.usesPassword)
                TextFormField(
                  key: kNewUserPasswordKey,
                  controller: _password,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: '初期パスワード',
                    helperText: '$kMinPasswordLength文字以上。情報変更時の本人確認に使います',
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
                  validator: (value) =>
                      _check(() => validatePassword(value ?? '')),
                )
              else
                Text(
                  '学生はパスワードなしで登録します。ログインはメールで届く認証コードで行います',
                  style: muted,
                ),
            ]),
            const SizedBox(height: 4),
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
