import 'dart:math';
import 'dart:typed_data';

import '../../util/HashingPassword.dart';
import 'icon_image.dart' show kMaxIconSourceBytes;
import 'institution.dart';
import 'otp.dart';
import 'user.dart';

/// パスワードの最小文字数
const int kMinPasswordLength = 8;

/// 名前・番号などの最大文字数
const int kMaxNameLength = 50;
const int kMaxNumberLength = 20;
const int kMaxAddressLength = 200;
const int kMaxEmailLength = 254;

/// 性別の選択肢（必須。「未回答」「その他」は廃止）
const List<String> kGenderOptions = ['男性', '女性'];

/// 認証・ユーザー作成で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// ログインできなかった（登録のないメールアドレス、登録内容が壊れているなど）
class InvalidCredentialsException extends AuthException {
  const InvalidCredentialsException() : super('ログインできません');
}

/// 認証コードが違う・期限切れ・使用済み・間違えすぎ（どれかは教えない）
class InvalidLoginCodeException extends AuthException {
  const InvalidLoginCodeException() : super('認証コードが違うか、有効期限が切れています');
}

/// 認証コードを続けて発行しようとした
class OtpTooSoonException extends AuthException {
  OtpTooSoonException(int seconds) : super('認証コードは$seconds秒後に再送できます');
}

/// 認証コードのメールを送れなかった。[reason] を渡すと、原因と対処をログイン画面にも出せる
class OtpSendException extends AuthException {
  const OtpSendException([String? reason])
    : super(
        reason == null
            ? '認証コードを送信できませんでした。時間をおいてもう一度お試しください'
            : '認証コードを送信できませんでした。$reason',
      );
}

/// 入力内容が正しくない（空・形式違い・短すぎるなど）
class InvalidUserInputException extends AuthException {
  const InvalidUserInputException(super.message);
}

/// 同じメールアドレスのユーザーが既にいる
class DuplicateEmailException extends AuthException {
  const DuplicateEmailException(String email)
    : super('メールアドレス「$email」は既に登録されています');
}

/// 同じ学籍番号・教員番号のユーザーが既にいる
class DuplicateUserNumberException extends AuthException {
  const DuplicateUserNumberException(String number)
    : super('番号「$number」は既に登録されています');
}

/// 登録できる管理者の上限（3人）に達した
class AdminLimitReachedException extends AuthException {
  const AdminLimitReachedException() : super('管理者は最大3人まで登録できます');
}

/// 自分と同じか上の役割のユーザーは作れない
class UserPermissionDeniedException extends AuthException {
  UserPermissionDeniedException(UserRole creator, UserRole target)
    : super('${creator.label}は${target.label}を作成できません');
}

/// 初期管理者は、ユーザーが1人もいないときだけ作れる
class InitialSetupAlreadyDoneException extends AuthException {
  const InitialSetupAlreadyDoneException() : super('初期設定はすでに完了しています');
}

/// 指定した教育機関コードが未登録または無効
class InstitutionNotFoundException extends AuthException {
  const InstitutionNotFoundException() : super('教育機関コードを確認してください');
}

/// 新しく作るユーザーの入力内容
class NewUser {
  const NewUser({
    required this.role,
    this.displayName = '',
    this.email = '',
    this.password = '',
    this.lastName = '',
    this.firstName = '',
    this.lastNameKana = '',
    this.firstNameKana = '',
    this.number = '',
    this.gender = '',
    this.address = '',
    this.birthDate = '',
    this.schoolEmail1 = '',
    this.schoolEmail2 = '',
    this.phone1 = '',
    this.phone2 = '',
    this.contactEmail = '',
    this.courseIds = const [],
    this.institutionCode,
  });

  final UserRole role;

  /// 管理者の表示名。ほかの役割は姓・名から作る。
  final String displayName;

  /// ログイン用のメールアドレス。全役割で必須で、認証コードの送り先の1つになる。
  /// 学生・教員は、下の [schoolEmail1] / [schoolEmail2] / [contactEmail] も任意で登録できる
  final String email;

  /// パスワード。ログインには使わず、アカウント情報の変更など重要な操作の前の本人確認に使う。
  ///
  /// 管理者・教員は必須。学生は持たないので入力しない（入力されていても保存しない。
  /// [UserRole.usesPassword] 参照）
  final String password;

  /// 姓・名（学生・教員は必須。管理者は使わない）
  final String lastName;
  final String firstName;

  /// ふりがな（学生・教員は必須。ひらがな／カタカナ。保存時はひらがなにそろえる）
  final String lastNameKana;
  final String firstNameKana;

  /// 学籍番号（学生）／教員番号（教員）。管理者は使わない
  final String number;

  /// 性別（学生・教員は必須）。選べる値は [kGenderOptions]
  final String gender;

  /// 住所（必須）。現在住民票に登録されている所在地
  final String address;

  /// 生年月日（必須）。年4桁・月2桁・日2桁の計8桁（例: 20050401）
  final String birthDate;

  /// メールアドレス（任意。以前の「学校配布メールアドレス①」。Microsoft想定）と、
  /// メールアドレス２（任意。学生のみ）
  final String schoolEmail1;
  final String schoolEmail2;

  /// 連絡用電話番号。①は固定電話想定（任意）、②は携帯電話想定（必須）
  final String phone1;
  final String phone2;

  /// 予備メールアドレス（任意。以前の「連絡用メールアドレス」。個人メールアドレス想定）
  final String contactEmail;

  /// 所属学科のID（学生のみ・任意・複数可）。登録順で保存され、先頭が主となる学科。学生以外では使わない
  final List<String> courseIds;

  /// 所属する教育機関コード（省略時は作成者・選択中の機関を引き継ぐ）
  final String? institutionCode;

  /// 登録するメールアドレス（入力があったものだけ。大文字小文字だけが違う重複は除く）。
  ///
  /// 先頭は [email]（ログイン用）。学生・教員は、続けて学校配布①②・連絡用のうち入力したもの。
  /// 先頭のものが、ユーザーの代表のアドレス（users.email）になる。
  List<UserEmail> get emails {
    final candidates = [
      UserEmail(EmailKind.login, email),
      if (role != UserRole.admin) ...[
        UserEmail(EmailKind.school1, schoolEmail1),
        if (role == UserRole.student)
          UserEmail(EmailKind.school2, schoolEmail2),
        UserEmail(EmailKind.contact, contactEmail),
      ],
    ];
    final seen = <String>{};
    return [
      for (final e in candidates)
        if (e.address.trim().isNotEmpty &&
            seen.add(e.address.trim().toLowerCase()))
          UserEmail(e.kind, e.address.trim()),
    ];
  }
}

final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// メールアドレスの入力チェック。問題があれば [InvalidUserInputException]
void validateEmail(String email) {
  final value = email.trim();
  if (value.isEmpty) {
    throw const InvalidUserInputException('メールアドレスを入力してください');
  }
  if (value.length > kMaxEmailLength) {
    throw const InvalidUserInputException(
      'メールアドレスは$kMaxEmailLength文字以内で入力してください',
    );
  }
  if (!_emailPattern.hasMatch(value)) {
    throw const InvalidUserInputException('メールアドレスの形式が正しくありません');
  }
}

/// 学籍番号・教員番号は半角の英数字・ハイフン・アンダースコアだけ
void validateUserNumber(String value, String label) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value.trim())) {
    throw InvalidUserInputException('$labelは半角英数字（- _ 可）で入力してください');
  }
}

/// 所属学科のIDに、空や重複がないか
void validateCourseIds(List<String> ids) {
  if (ids.any((id) => id.trim().isEmpty) || ids.toSet().length != ids.length) {
    throw const InvalidUserInputException('所属学科が空か、重複しています');
  }
}

/// アイコン画像のサイズチェック
void validateIconBytes(Uint8List image) {
  if (image.isEmpty) {
    throw const InvalidUserInputException('画像が空です');
  }
  if (image.length > kMaxIconSourceBytes) {
    throw const InvalidUserInputException('画像が大きすぎます');
  }
}

/// パスワードの入力チェック。問題があれば [InvalidUserInputException]
void validatePassword(String password) {
  if (password.length < kMinPasswordLength) {
    throw const InvalidUserInputException(
      'パスワードは$kMinPasswordLength文字以上で入力してください',
    );
  }
}

/// ユーザー作成の入力チェック。問題があれば [InvalidUserInputException]
void validateNewUser(NewUser user) {
  // 学生はパスワードを持たない（メールアドレスだけ）。管理者・教員は必須
  if (user.role.usesPassword) validatePassword(user.password);
  validateEmail(user.email);
  if (user.role == UserRole.admin) {
    if (user.displayName.trim().isNotEmpty) {
      validateDisplayName(user.displayName);
    }
    _validateOptionalAdminProfile(
      gender: user.gender,
      address: user.address,
      birthDate: user.birthDate,
      phone1: user.phone1,
      phone2: user.phone2,
    );
    return;
  }

  _requireText(user.lastName, '姓', kMaxNameLength);
  _requireText(user.firstName, '名', kMaxNameLength);
  _requireText(
    user.number,
    user.role == UserRole.student ? '学籍番号' : '教員番号',
    kMaxNumberLength,
  );
  validateUserNumber(
    user.number,
    user.role == UserRole.student ? '学籍番号' : '教員番号',
  );
  if (user.role == UserRole.student) validateCourseIds(user.courseIds);
  validateKana(user.lastNameKana, 'せい（ふりがな）');
  validateKana(user.firstNameKana, 'めい（ふりがな）');
  validateGender(user.gender);
  validateBirthDate(user.birthDate);
  validateAddress(user.address);
  validatePhone(user.phone1, '電話番号①', required: false);
  validatePhone(user.phone2, '電話番号②', required: true);
  validateOptionalEmail(user.schoolEmail1, kSchoolEmail1Label);
  if (user.role == UserRole.student) {
    validateOptionalEmail(user.schoolEmail2, 'メールアドレス２');
  }
  validateOptionalEmail(user.contactEmail, kContactEmailLabel);
  if (user.emails.isEmpty) {
    throw const InvalidUserInputException(kAtLeastOneEmailMessage);
  }
}

/// 入力チェックのメッセージに使う、メールアドレスの項目名。
/// 画面の呼び名を変えただけで、DB の種別（school1・contact）は変えていない
const String kSchoolEmail1Label = 'メールアドレス';
const String kContactEmailLabel = '予備メールアドレス';

/// ユーザー更新の入力内容
class UpdateUserData {
  const UpdateUserData({
    required this.role,
    this.displayName = '',
    this.email = '',
    this.password = '',
    this.lastName = '',
    this.firstName = '',
    this.lastNameKana = '',
    this.firstNameKana = '',
    this.number = '',
    this.gender = '',
    this.address = '',
    this.birthDate = '',
    this.schoolEmail1 = '',
    this.schoolEmail2 = '',
    this.phone1 = '',
    this.phone2 = '',
    this.contactEmail = '',
    this.courseIds,
    this.institutionCode,
  });

  final UserRole role;

  /// 管理者の表示名。ほかの役割は姓・名から作る。
  final String displayName;

  /// ログイン用のメールアドレス。
  final String email;

  /// 新しいパスワード。空文字なら既存のパスワードを維持する。
  final String password;

  final String lastName;
  final String firstName;
  final String lastNameKana;
  final String firstNameKana;
  final String number;
  final String gender;
  final String address;
  final String birthDate;
  final String schoolEmail1;
  final String schoolEmail2;
  final String phone1;
  final String phone2;
  final String contactEmail;

  /// 所属学科のID（学生のみ、登録順）。**null なら現在の登録を変えない**
  /// （学科を選べない画面が、登録済みの学科を消してしまわないようにする）。空リストならすべて外す
  final List<String>? courseIds;

  /// 所属する教育機関コード（null なら変更しない）
  final String? institutionCode;

  /// 登録するメールアドレス
  List<UserEmail> get emails {
    final candidates = [
      UserEmail(EmailKind.login, email),
      if (role != UserRole.admin) ...[
        UserEmail(EmailKind.school1, schoolEmail1),
        if (role == UserRole.student)
          UserEmail(EmailKind.school2, schoolEmail2),
        UserEmail(EmailKind.contact, contactEmail),
      ],
    ];
    final seen = <String>{};
    return [
      for (final e in candidates)
        if (e.address.trim().isNotEmpty &&
            seen.add(e.address.trim().toLowerCase()))
          UserEmail(e.kind, e.address.trim()),
    ];
  }
}

/// ユーザー更新の入力チェック。問題があれば [InvalidUserInputException]
void validateUpdateUser(UpdateUserData user) {
  // パスワードが入力されている場合のみ検証
  if (user.role.usesPassword && user.password.isNotEmpty) {
    validatePassword(user.password);
  }
  validateEmail(user.email);
  if (user.role == UserRole.admin) {
    validateDisplayName(user.displayName);
    _validateOptionalAdminProfile(
      gender: user.gender,
      address: user.address,
      birthDate: user.birthDate,
      phone1: user.phone1,
      phone2: user.phone2,
    );
    return;
  }

  _requireText(user.lastName, '姓', kMaxNameLength);
  _requireText(user.firstName, '名', kMaxNameLength);
  _requireText(
    user.number,
    user.role == UserRole.student ? '学籍番号' : '教員番号',
    kMaxNumberLength,
  );
  validateUserNumber(
    user.number,
    user.role == UserRole.student ? '学籍番号' : '教員番号',
  );
  if (user.role == UserRole.student) {
    validateCourseIds(user.courseIds ?? const []);
  }
  validateKana(user.lastNameKana, 'せい（ふりがな）');
  validateKana(user.firstNameKana, 'めい（ふりがな）');
  validateGender(user.gender);
  validateBirthDate(user.birthDate);
  validateAddress(user.address);
  validatePhone(user.phone1, '電話番号①', required: false);
  validatePhone(user.phone2, '電話番号②', required: true);
  validateOptionalEmail(user.schoolEmail1, kSchoolEmail1Label);
  if (user.role == UserRole.student) {
    validateOptionalEmail(user.schoolEmail2, 'メールアドレス２');
  }
  validateOptionalEmail(user.contactEmail, kContactEmailLabel);
  if (user.emails.isEmpty) {
    throw const InvalidUserInputException(kAtLeastOneEmailMessage);
  }
}

/// メールアドレスを1つも入力していないときのメッセージ
const String kAtLeastOneEmailMessage = 'メールアドレスを1つ以上入力してください';

/// 表示名の入力チェック（必須、最大 [kMaxNameLength] 文字）
void validateDisplayName(String value) {
  _requireText(value, '名前', kMaxNameLength);
}

void _validateOptionalAdminProfile({
  required String gender,
  required String address,
  required String birthDate,
  required String phone1,
  required String phone2,
}) {
  if (gender.isNotEmpty) validateGender(gender);
  if (birthDate.isNotEmpty) validateBirthDate(birthDate);
  if (address.trim().isNotEmpty) validateAddress(address);
  validatePhone(phone1, '電話番号①', required: false);
  validatePhone(phone2, '電話番号②', required: false);
}

final RegExp _kanaPattern = RegExp(r'^[\u3041-\u3096\u30A1-\u30FA\u30FC]+$');

/// ふりがなの入力チェック（必須。ひらがな／カタカナのみ）。問題があれば [InvalidUserInputException]
void validateKana(String value, String label) {
  final text = value.trim();
  if (text.isEmpty) {
    throw InvalidUserInputException('$labelを入力してください');
  }
  if (text.length > kMaxNameLength) {
    throw InvalidUserInputException('$labelは$kMaxNameLength文字以内で入力してください');
  }
  if (!_kanaPattern.hasMatch(text)) {
    throw InvalidUserInputException('$labelはひらがな（またはカタカナ）で入力してください');
  }
}

/// ふりがなをひらがなにそろえる（カタカナ → ひらがな）。保存前に使う
String normalizeKana(String value) {
  final buffer = StringBuffer();
  for (final code in value.trim().runes) {
    // ァ(30A1)〜ヶ(30F6) は 0x60 引くと ぁ(3041)〜ゖ(3096) になる
    if (code >= 0x30A1 && code <= 0x30F6) {
      buffer.writeCharCode(code - 0x60);
    } else {
      buffer.writeCharCode(code);
    }
  }
  return buffer.toString();
}

/// 性別の入力チェック（必須。[kGenderOptions] のどれか）
void validateGender(String value) {
  if (value.isEmpty) {
    throw const InvalidUserInputException('性別を選択してください');
  }
  if (kGenderOptions.contains(value)) return;
  throw const InvalidUserInputException('性別の値が正しくありません');
}

/// 生年月日の入力チェック（必須。年4桁月2桁日2桁の計8桁で、1800年以降の実在する過去の日付）
///
/// [today] はテスト用。省略すると今日。
void validateBirthDate(String value, {DateTime? today}) {
  final text = value.trim();
  if (text.isEmpty) {
    throw const InvalidUserInputException('生年月日を入力してください');
  }
  if (!RegExp(r'^[0-9]{8}$').hasMatch(text)) {
    throw const InvalidUserInputException('生年月日は半角数字8桁（例: 20050401）で入力してください');
  }
  final year = int.parse(text.substring(0, 4));
  final month = int.parse(text.substring(4, 6));
  final day = int.parse(text.substring(6, 8));
  final date = DateTime(year, month, day);
  // 2月30日のような存在しない日付は、DateTime が翌月に繰り上げるので見分けられる
  if (year < 1800 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    throw const InvalidUserInputException('生年月日が正しい日付ではありません');
  }
  if (date.isAfter(today ?? DateTime.now())) {
    throw const InvalidUserInputException('生年月日に未来の日付は指定できません');
  }
}

/// 住所の入力チェック（必須）
void validateAddress(String value) {
  _requireText(value, '住所', kMaxAddressLength);
}

/// 電話番号の入力チェック。数字とハイフンのみで、ハイフンを除いて10〜11桁。
/// [required] が false のときは空でもよい
void validatePhone(String value, String label, {required bool required}) {
  final text = value.trim();
  if (text.isEmpty) {
    if (required) {
      throw InvalidUserInputException('$labelを入力してください');
    }
    return;
  }
  if (!RegExp(r'^[0-9-]+$').hasMatch(text) ||
      !RegExp(r'^[0-9]{10,11}$').hasMatch(normalizePhone(text))) {
    throw InvalidUserInputException('$labelは半角数字10〜11桁で入力してください');
  }
}

/// 電話番号からハイフン・空白を取り除く（保存用）
String normalizePhone(String value) =>
    value.trim().replaceAll('-', '').replaceAll(' ', '');

/// 任意のメールアドレスの入力チェック。空ならOK、入力があれば形式を確認する
void validateOptionalEmail(String value, String label) {
  final text = value.trim();
  if (text.isEmpty) return;
  if (text.length > kMaxEmailLength || !_emailPattern.hasMatch(text)) {
    throw InvalidUserInputException('$labelの形式が正しくありません');
  }
}

void _requireText(String value, String label, int max) {
  if (value.trim().isEmpty) {
    throw InvalidUserInputException('$labelを入力してください');
  }
  if (value.trim().length > max) {
    throw InvalidUserInputException('$labelは$max文字以内で入力してください');
  }
}

/// 保存用のパスワードのハッシュ。パスワードを持たない役割（学生）は空文字を保存する。
///
/// 空文字は [HashingPassword.verify] で必ず不一致になるので、本人確認に使われることはない。
String passwordHashFor(NewUser user) =>
    user.role.usesPassword ? HashingPassword.hashForStorage(user.password) : '';

/// 固有識別子を新しく作る
String newUserId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  // 1 << 32 と書くと、Web（JavaScript）ではビット演算が 32bit のため 0 になり、
  // nextInt が RangeError になる。数値リテラル（2^32）で指定する
  final random = Random.secure().nextInt(4294967296).toRadixString(36);
  return 'U$time$random';
}

/// ユーザーの保存先と認証。
///
/// 通常は `ApiAuthRepository`（AWS バックエンド）を使い、
/// テストではメモリ上の [InMemoryAuthRepository] を使う。
///
/// ログインは「メールアドレス + 認証コード」。パスワードはログインには使わず、
/// アカウント情報の変更など重要な操作の前の本人確認（[confirmPassword]）にだけ使う。
abstract class AuthRepository {
  /// 利用可能な教育機関一覧を返す（ログイン前でも参照可）
  Future<List<Institution>> institutions();

  /// 教育機関コードを検証し、有効であれば [Institution] を返す。存在しない・無効なら null
  Future<Institution?> verifyInstitutionCode(String code);

  /// ユーザーが1人でもいるか。いなければ初期管理者の作成から始める
  Future<bool> hasUsers();

  /// 初期管理者を作る。ユーザーがいるときは [InitialSetupAlreadyDoneException]
  Future<AppUser> createInitialAdmin({
    required String email,
    required String password,
    String displayName = '',
    String gender = '',
    String address = '',
    String birthDate = '',
    String phone1 = '',
    String phone2 = '',
    String? institutionCode,
  });

  /// ユーザーを作る。作る人の役割 [creatorRole] が作れない役割（[UserRole.creatableRoles] に無いもの）は
  /// [UserPermissionDeniedException]。入力が正しくなければ [InvalidUserInputException]、
  /// メールや番号が重複していれば [DuplicateEmailException] / [DuplicateUserNumberException]
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  });

  /// ユーザー情報を更新する。入力が正しくなければ [InvalidUserInputException]、
  /// 自分以外のメールや番号が重複していれば [DuplicateEmailException] / [DuplicateUserNumberException]
  Future<AppUser> updateUser({
    required String userId,
    required UserRole updaterRole,
    required UpdateUserData data,
  });

  /// 認証コードの送信先の候補（伏せ字）。[email] は、そのユーザーが登録しているどのアドレスでもよい。
  ///
  /// 登録のないアドレスや別機関のアカウントは [InvalidCredentialsException]（「ログインできません」）。
  Future<List<LoginDestination>> loginDestinations(
    String email, {
    String? institutionCode,
  });

  /// 開発用のOTP省略ログイン。通常のログインでは呼び出さない。
  Future<AppUser> loginWithEmail(String email, {String? institutionCode});

  /// 認証コードを発行して返す。送るのは呼び出し側（[OtpSender]）。
  ///
  /// - [email]: ログイン画面で入力されたアドレス
  /// - [kind]: コードを送るアドレスの種類（そのユーザーが登録しているもの）
  ///
  /// 登録のないアドレスや別機関のときは null（呼び出し側 [AuthSession] が「ログインできません」にする）。
  /// 未使用のコードが残っていて間隔が短いときは [OtpTooSoonException]。
  /// 古い未使用のコードは、新しく発行すると使えなくなる。
  Future<IssuedCode?> issueLoginCode({
    required String email,
    required EmailKind kind,
    String? institutionCode,
  });

  /// 認証コードの送信に失敗したときに、発行したコードを使えなくする。
  ///
  /// 送れなかったコードが「未使用」で残ると、再送の間隔の制限（[kOtpResendInterval]）に
  /// 引っかかり、すぐにやり直せなくなるため。
  Future<void> discardLoginCode(String email, {String? institutionCode});

  /// 認証コードを確認してログインする。違えば [InvalidLoginCodeException]。
  /// コードは1回しか使えず、期限（[kOtpLifetime]）と間違い回数（[kOtpMaxAttempts]）の制限がある
  Future<AppUser> verifyLoginCode({
    required String email,
    required String code,
    String? institutionCode,
  });

  /// パスワードが合っているか。アカウント情報の変更など、重要な操作の前の本人確認に使う
  Future<bool> confirmPassword({
    required String userId,
    required String password,
  });

  /// 登録済みの学生を、学籍番号順で返す
  Future<List<AppUser>> students();

  /// 登録済みの全ユーザーを返す（管理者・教員・学生）。
  /// 主に管理者によるユーザー管理・一覧表示で使用する。
  Future<List<AppUser>> allUsers();

  /// 本人の個人情報（ユーザー画面に出す）。ユーザーがいなければ [InvalidCredentialsException]
  Future<UserProfile> profile(String userId);

  /// ユーザーのアイコン画像（PNG）。設定していなければ null
  Future<Uint8List?> userIcon(String userId);

  /// ユーザーのアイコン画像を設定する（すでにあれば上書き）。画像は呼び出し側で縮小しておく。
  /// 空の画像は [InvalidUserInputException]、ユーザーがいなければ [InvalidCredentialsException]
  Future<void> setUserIcon(String userId, Uint8List image);

  /// ユーザーのアイコン画像を消す（設定していなくても何も起きない）
  Future<void> removeUserIcon(String userId);
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）
class InMemoryAuthRepository implements AuthRepository {
  /// テスト用の既定教育機関マスタ
  static const List<Institution> defaultInstitutions = [
    Institution(code: 'EDCKCS01', name: 'KCS北九州情報専門学校'),
    Institution(code: 'EDCKCS02', name: 'KCS福岡情報専門学校'),
  ];

  /// [now] はテスト用（認証コードの期限・再送間隔の確認に使う）
  InMemoryAuthRepository({
    DateTime Function()? now,
    List<Institution>? institutions,
  }) : _now = now ?? DateTime.now,
       _institutions = List.unmodifiable(institutions ?? defaultInstitutions);

  final DateTime Function() _now;
  final List<Institution> _institutions;
  final Map<String, _StoredUser> _users = {};

  Institution _resolveInstitution(String? rawCode) {
    final normalized = rawCode == null ? '' : normalizeInstitutionCode(rawCode);
    if (normalized.isEmpty) {
      if (_institutions.isEmpty) {
        throw const InstitutionNotFoundException();
      }
      return _institutions.first;
    }
    for (final inst in _institutions) {
      if (inst.code == normalized) return inst;
    }
    throw const InstitutionNotFoundException();
  }

  _StoredUser? _byEmail(String email, {String? institutionCode}) {
    final target = email.trim().toLowerCase();
    final instFilter = institutionCode == null
        ? null
        : normalizeInstitutionCode(institutionCode);
    for (final stored in _users.values) {
      if (instFilter != null &&
          instFilter.isNotEmpty &&
          stored.user.institutionCode != instFilter) {
        continue;
      }
      if (stored.emails.any((e) => e.address.toLowerCase() == target)) {
        return stored;
      }
    }
    return null;
  }

  @override
  Future<List<Institution>> institutions() async => _institutions;

  @override
  Future<Institution?> verifyInstitutionCode(String code) async {
    final normalized = normalizeInstitutionCode(code);
    if (normalized.isEmpty) return null;
    for (final inst in _institutions) {
      if (inst.code == normalized) return inst;
    }
    return null;
  }

  @override
  Future<bool> hasUsers() async => _users.isNotEmpty;

  @override
  Future<AppUser> createInitialAdmin({
    required String email,
    required String password,
    String displayName = '',
    String gender = '',
    String address = '',
    String birthDate = '',
    String phone1 = '',
    String phone2 = '',
    String? institutionCode,
  }) async {
    if (_users.isNotEmpty) throw const InitialSetupAlreadyDoneException();
    return _add(
      NewUser(
        role: UserRole.admin,
        displayName: displayName,
        email: email,
        password: password,
        gender: gender,
        address: address,
        birthDate: birthDate,
        phone1: phone1,
        phone2: phone2,
        institutionCode: institutionCode,
      ),
    );
  }

  @override
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  }) async {
    if (!creatorRole.canCreate(user.role)) {
      throw UserPermissionDeniedException(creatorRole, user.role);
    }
    return _add(user);
  }

  @override
  Future<AppUser> updateUser({
    required String userId,
    required UserRole updaterRole,
    required UpdateUserData data,
  }) async {
    final existing = _users[userId];
    if (existing == null) throw const InvalidCredentialsException();

    if (data.role != existing.user.role) {
      if (!updaterRole.canChangeRole(existing.user.role, data.role)) {
        throw UserPermissionDeniedException(updaterRole, data.role);
      }
    } else if (!updaterRole.isAdmin && !updaterRole.canCreate(data.role)) {
      throw UserPermissionDeniedException(updaterRole, data.role);
    }

    validateUpdateUser(data);
    final emails = data.emails;
    final number = data.number.trim();

    for (final e in emails) {
      final userWithEmail = _byEmail(e.address);
      if (userWithEmail != null && userWithEmail.user.id != userId) {
        throw DuplicateEmailException(e.address);
      }
    }

    if (data.role != UserRole.admin &&
        _users.values.any(
          (u) =>
              u.user.id != userId &&
              u.user.role.isStudent == data.role.isStudent &&
              !u.user.role.isAdmin &&
              u.user.number == number,
        )) {
      throw DuplicateUserNumberException(number);
    }

    final newPasswordHash = data.password.isNotEmpty
        ? HashingPassword.hashForStorage(data.password)
        : existing.passwordHash;
    final inst = data.institutionCode != null &&
            data.institutionCode!.trim().isNotEmpty
        ? _resolveInstitution(data.institutionCode)
        : _resolveInstitution(existing.user.institutionCode);

    final updatedUser = AppUser(
      id: userId,
      email: emails.first.address,
      role: data.role,
      displayName: data.role == UserRole.admin
          ? data.displayName.trim()
          : '${data.lastName.trim()} ${data.firstName.trim()}',
      number: data.role == UserRole.admin ? null : number,
      institutionCode: inst.code,
      institutionName: inst.name,
    );

    _users[userId] = _StoredUser(
      updatedUser,
      newPasswordHash,
      emails,
      UserProfile(
        user: updatedUser,
        lastName: data.lastName.trim(),
        firstName: data.firstName.trim(),
        lastNameKana: normalizeKana(data.lastNameKana),
        firstNameKana: normalizeKana(data.firstNameKana),
        gender: data.gender,
        address: data.address.trim(),
        birthDate: data.birthDate.trim(),
        phone1: normalizePhone(data.phone1),
        phone2: normalizePhone(data.phone2),
        // null（学科を指定しない更新）なら、これまでの登録を残す
        courseIds: data.role.isStudent
            ? (data.courseIds ?? existing.profile.courseIds)
            : const [],
        emails: emails,
      ),
    );

    return updatedUser;
  }

  AppUser _add(NewUser input) {
    validateNewUser(input);
    if (input.role == UserRole.admin &&
        _users.values.where((u) => u.user.role.isAdmin).length >=
            kMaxAdminUsers) {
      throw const AdminLimitReachedException();
    }
    final emails = input.emails;
    final number = input.number.trim();
    for (final e in emails) {
      if (_byEmail(e.address) != null) throw DuplicateEmailException(e.address);
    }
    if (input.role != UserRole.admin &&
        _users.values.any(
          (u) =>
              u.user.role.isStudent == input.role.isStudent &&
              !u.user.role.isAdmin &&
              u.user.number == number,
        )) {
      throw DuplicateUserNumberException(number);
    }
    final inst = _resolveInstitution(input.institutionCode);
    final user = AppUser(
      id: newUserId(),
      email: emails.first.address,
      role: input.role,
      displayName: input.role == UserRole.admin
          ? input.displayName.trim().isEmpty
                ? emails.first.address
                : input.displayName.trim()
          : '${input.lastName.trim()} ${input.firstName.trim()}',
      number: input.role == UserRole.admin ? null : number,
      institutionCode: inst.code,
      institutionName: inst.name,
    );
    _users[user.id] = _StoredUser(
      user,
      passwordHashFor(input),
      emails,
      UserProfile(
        user: user,
        lastName: input.lastName.trim(),
        firstName: input.firstName.trim(),
        lastNameKana: normalizeKana(input.lastNameKana),
        firstNameKana: normalizeKana(input.firstNameKana),
        gender: input.gender,
        address: input.address.trim(),
        birthDate: input.birthDate.trim(),
        phone1: normalizePhone(input.phone1),
        phone2: normalizePhone(input.phone2),
        courseIds: input.role.isStudent
            ? List.unmodifiable(input.courseIds)
            : const [],
        emails: emails,
      ),
    );
    return user;
  }

  @override
  Future<List<LoginDestination>> loginDestinations(
    String email, {
    String? institutionCode,
  }) async {
    final typed = email.trim();
    final stored = _byEmail(typed, institutionCode: institutionCode);
    if (stored == null) throw const InvalidCredentialsException();
    return [
      for (final e in stored.emails)
        LoginDestination(
          kind: e.kind,
          masked: maskEmail(e.address),
          matchesInput: e.address.toLowerCase() == typed.toLowerCase(),
        ),
    ];
  }

  @override
  Future<AppUser> loginWithEmail(
    String email, {
    String? institutionCode,
  }) async {
    final stored = _byEmail(email, institutionCode: institutionCode);
    if (stored == null) throw const InvalidCredentialsException();
    return stored.user;
  }

  @override
  Future<IssuedCode?> issueLoginCode({
    required String email,
    required EmailKind kind,
    String? institutionCode,
  }) async {
    final stored = _byEmail(email, institutionCode: institutionCode);
    if (stored == null) return null;

    final target = stored.emails.where((e) => e.kind == kind);
    if (target.isEmpty) {
      throw const InvalidUserInputException('選んだ送信先は登録されていません');
    }

    final now = _now();
    final last = stored.otp;
    if (last != null && !last.used) {
      final wait = last.issuedAt.add(kOtpResendInterval).difference(now);
      if (wait > Duration.zero) throw OtpTooSoonException(wait.inSeconds + 1);
    }

    final code = generateOtpCode();
    stored.otp = _StoredOtp(
      HashingPassword.hashForStorage(code),
      now,
      now.add(kOtpLifetime),
    );
    return IssuedCode(code: code, to: target.first.address);
  }

  @override
  Future<void> discardLoginCode(
    String email, {
    String? institutionCode,
  }) async {
    final otp = _byEmail(email, institutionCode: institutionCode)?.otp;
    if (otp != null) otp.used = true;
  }

  @override
  Future<AppUser> verifyLoginCode({
    required String email,
    required String code,
    String? institutionCode,
  }) async {
    final stored = _byEmail(email, institutionCode: institutionCode);
    final otp = stored?.otp;
    if (stored == null || otp == null || otp.used) {
      throw const InvalidLoginCodeException();
    }
    if (_now().isAfter(otp.expiresAt)) {
      otp.used = true;
      throw const InvalidLoginCodeException();
    }
    if (HashingPassword.verify(code.trim(), otp.hash)) {
      otp.used = true;
      return stored.user;
    }
    otp.attempts++;
    if (otp.attempts >= kOtpMaxAttempts) otp.used = true;
    throw const InvalidLoginCodeException();
  }

  @override
  Future<bool> confirmPassword({
    required String userId,
    required String password,
  }) async {
    final stored = _users[userId];
    if (stored == null) return false;
    return HashingPassword.verify(password, stored.passwordHash);
  }

  @override
  Future<List<AppUser>> students() async {
    return _users.values
        .map((u) => u.user)
        .where((u) => u.role == UserRole.student)
        .toList()
      ..sort((a, b) => (a.number ?? '').compareTo(b.number ?? ''));
  }

  @override
  Future<List<AppUser>> allUsers() async {
    return _users.values.map((u) => u.user).toList()..sort((a, b) {
      final roleCmp = b.role.level.compareTo(a.role.level);
      if (roleCmp != 0) return roleCmp;
      return (a.number ?? a.displayName).compareTo(b.number ?? b.displayName);
    });
  }

  final Map<String, Uint8List> _icons = {};

  @override
  Future<UserProfile> profile(String userId) async {
    final stored = _users[userId];
    if (stored == null) throw const InvalidCredentialsException();
    return stored.profile;
  }

  @override
  Future<Uint8List?> userIcon(String userId) async {
    final icon = _icons[userId];
    return icon == null ? null : Uint8List.fromList(icon);
  }

  @override
  Future<void> setUserIcon(String userId, Uint8List image) async {
    validateIconBytes(image);
    if (!_users.containsKey(userId)) throw const InvalidCredentialsException();
    _icons[userId] = Uint8List.fromList(image);
  }

  @override
  Future<void> removeUserIcon(String userId) async {
    _icons.remove(userId);
  }
}

class _StoredUser {
  _StoredUser(this.user, this.passwordHash, this.emails, this.profile);

  /// ユーザー画面に出す個人情報
  final UserProfile profile;

  final AppUser user;
  final String passwordHash;
  final List<UserEmail> emails;

  /// 最後に発行した認証コード（古いものは新しく発行すると使えなくなるので、1つだけ持つ）
  _StoredOtp? otp;
}

class _StoredOtp {
  _StoredOtp(this.hash, this.issuedAt, this.expiresAt);

  final String hash;
  final DateTime issuedAt;
  final DateTime expiresAt;
  bool used = false;
  int attempts = 0;
}
