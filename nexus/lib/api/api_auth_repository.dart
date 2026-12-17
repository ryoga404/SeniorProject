import 'dart:typed_data';

import '../features/auth/auth_repository.dart';
import '../features/auth/institution.dart';
import '../features/auth/otp.dart';
import '../features/auth/user.dart';
import 'api_client.dart';

/// AWS HTTP API + S3 を使う [AuthRepository] 実装。
class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._client, {this.onTokenIssued});

  final ApiClient _client;

  /// ログイン成功時に発行された JWT を永続化するためのコールバック。
  final Future<void> Function(String token)? onTokenIssued;

  Never _rethrowAuth(ApiException e) {
    switch (e.code) {
      case 'INVALID_CREDENTIALS':
      case 'UNAUTHORIZED':
      case 'TOKEN_EXPIRED':
      case 'SESSION_REPLACED':
        throw const InvalidCredentialsException();
      case 'INVALID_LOGIN_CODE':
        throw const InvalidLoginCodeException();
      case 'OTP_TOO_SOON':
        final wait = (e.details['waitSeconds'] as num?)?.toInt() ?? 30;
        throw OtpTooSoonException(wait);
      case 'DUPLICATE_EMAIL':
        throw DuplicateEmailException((e.details['email'] as String?) ?? '');
      case 'DUPLICATE_USER_NUMBER':
        throw DuplicateUserNumberException(
          (e.details['number'] as String?) ?? '',
        );
      case 'ADMIN_LIMIT_REACHED':
        throw const AdminLimitReachedException();
      case 'USER_PERMISSION_DENIED':
        final creator = e.details['creatorRole'] as String?;
        final target = e.details['targetRole'] as String?;
        if (creator != null && target != null) {
          throw UserPermissionDeniedException(
            UserRole.fromDbValue(creator),
            UserRole.fromDbValue(target),
          );
        }
        throw AuthException(e.message);
      case 'INITIAL_SETUP_ALREADY_DONE':
        throw const InitialSetupAlreadyDoneException();
      case 'INSTITUTION_NOT_FOUND':
        throw const InstitutionNotFoundException();
      case 'ACCOUNT_INACTIVE':
        throw AuthException(e.message);
      case 'INVALID_USER_INPUT':
        throw InvalidUserInputException(e.message);
      default:
        throw AuthException(e.message);
    }
  }

  Future<AppUser> _acceptAuthResponse(Map<String, dynamic> data) async {
    final token = data['token'] as String?;
    if (token != null && token.isNotEmpty) {
      _client.setToken(token);
      if (onTokenIssued != null) {
        await onTokenIssued!(token);
      }
    }
    return _parseUser(data['user'] as Map<String, dynamic>);
  }

  @override
  Future<List<Institution>> institutions() async {
    try {
      final data = await _client.getJson('/institutions');
      final list = data['institutions'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          Institution(
            code: item['code'] as String,
            name: item['name'] as String,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<Institution?> verifyInstitutionCode(String code) async {
    final normalized = normalizeInstitutionCode(code);
    if (normalized.isEmpty) return null;
    try {
      final data = await _client.postJson(
        '/institutions/verify',
        body: {'code': normalized},
      );
      final inst = data['institution'] as Map<String, dynamic>?;
      if (inst == null) return null;
      return Institution(
        code: inst['code'] as String,
        name: inst['name'] as String,
      );
    } on ApiException catch (e) {
      if (e.code == 'INSTITUTION_NOT_FOUND' || e.statusCode == 404) {
        return null;
      }
      _rethrowAuth(e);
    }
  }

  @override
  Future<bool> hasUsers() async {
    final data = await _client.getJson('/auth/status');
    return data['hasUsers'] as bool? ?? false;
  }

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
    try {
      final data = await _client.postJson(
        '/auth/initial-admin',
        body: {
          'email': email,
          'password': password,
          'displayName': displayName,
          'gender': gender,
          'address': address,
          'birthDate': birthDate,
          'phone1': phone1,
          'phone2': phone2,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
      return await _acceptAuthResponse(data);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<AppUser> createUser({
    required UserRole creatorRole,
    required NewUser user,
  }) async {
    if (user.role.isStudent) validateCourseIds(user.courseIds);
    try {
      final data = await _client.postJson(
        '/users',
        body: {
          'role': user.role.dbValue,
          'displayName': user.displayName,
          'email': user.email,
          'password': user.password,
          'lastName': user.lastName,
          'firstName': user.firstName,
          'lastNameKana': user.lastNameKana,
          'firstNameKana': user.firstNameKana,
          'number': user.number,
          'gender': user.gender,
          'address': user.address,
          'birthDate': user.birthDate,
          'schoolEmail1': user.schoolEmail1,
          'schoolEmail2': user.schoolEmail2,
          'phone1': user.phone1,
          'phone2': user.phone2,
          'contactEmail': user.contactEmail,
          // 所属学科（学生のみ。登録順で、先頭が主となる学科）
          if (user.role.isStudent) 'courseIds': user.courseIds,
          if (user.institutionCode != null &&
              user.institutionCode!.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(user.institutionCode!),
        },
      );
      return _parseUser(data['user'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<AppUser> updateUser({
    required String userId,
    required UserRole updaterRole,
    required UpdateUserData data,
  }) async {
    if (data.role.isStudent) validateCourseIds(data.courseIds ?? const []);
    try {
      final resp = await _client.putJson(
        '/users/${Uri.encodeComponent(userId)}',
        body: {
          'role': data.role.dbValue,
          'displayName': data.displayName,
          'email': data.email,
          'password': data.password,
          'lastName': data.lastName,
          'firstName': data.firstName,
          'lastNameKana': data.lastNameKana,
          'firstNameKana': data.firstNameKana,
          'number': data.number,
          'gender': data.gender,
          'address': data.address,
          'birthDate': data.birthDate,
          'schoolEmail1': data.schoolEmail1,
          'schoolEmail2': data.schoolEmail2,
          'phone1': data.phone1,
          'phone2': data.phone2,
          'contactEmail': data.contactEmail,
          // null のときは送らない（サーバーは現在の登録を変えない）。送ると「この順で置き換える」
          if (data.role.isStudent && data.courseIds != null)
            'courseIds': data.courseIds,
          if (data.institutionCode != null &&
              data.institutionCode!.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(data.institutionCode!),
        },
      );
      return _parseUser(resp['user'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<List<LoginDestination>> loginDestinations(
    String email, {
    String? institutionCode,
  }) async {
    try {
      final data = await _client.postJson(
        '/auth/login-destinations',
        body: {
          'email': email,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
      final list = data['destinations'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>())
          LoginDestination(
            kind: EmailKind.fromDbValue(item['kind'] as String),
            masked: item['masked'] as String,
            matchesInput: item['matchesInput'] as bool? ?? false,
          ),
      ];
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<AppUser> loginWithEmail(
    String email, {
    String? institutionCode,
  }) async {
    try {
      final data = await _client.postJson(
        '/auth/dev-login',
        body: {
          'email': email,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
      return await _acceptAuthResponse(data);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<IssuedCode?> issueLoginCode({
    required String email,
    required EmailKind kind,
    String? institutionCode,
  }) async {
    try {
      final data = await _client.postJson(
        '/auth/otp/issue',
        body: {
          'email': email,
          'kind': kind.dbValue,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
      final issued = data['issued'] as Map<String, dynamic>?;
      if (issued == null) return null;
      return IssuedCode(
        code: issued['code'] as String,
        to: issued['to'] as String,
      );
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<void> discardLoginCode(
    String email, {
    String? institutionCode,
  }) async {
    try {
      await _client.postJson(
        '/auth/otp/discard',
        body: {
          'email': email,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<AppUser> verifyLoginCode({
    required String email,
    required String code,
    String? institutionCode,
  }) async {
    try {
      final data = await _client.postJson(
        '/auth/otp/verify',
        body: {
          'email': email,
          'code': code,
          if (institutionCode != null && institutionCode.trim().isNotEmpty)
            'institutionCode': normalizeInstitutionCode(institutionCode),
        },
      );
      return await _acceptAuthResponse(data);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<bool> confirmPassword({
    required String userId,
    required String password,
  }) async {
    try {
      final data = await _client.postJson(
        '/auth/confirm-password',
        body: {'password': password},
      );
      return data['ok'] as bool? ?? false;
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<List<AppUser>> students() async {
    try {
      final data = await _client.getJson('/users', query: {'role': 'student'});
      final list = data['users'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseUser(item),
      ];
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<List<AppUser>> allUsers() async {
    try {
      final data = await _client.getJson('/users');
      final list = data['users'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseUser(item),
      ];
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<UserProfile> profile(String userId) async {
    try {
      final data = await _client.getJson(
        '/users/${Uri.encodeComponent(userId)}/profile',
      );
      final p = data['profile'] as Map<String, dynamic>;
      final emails = (p['emails'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(
            (e) => UserEmail(
              EmailKind.fromDbValue(e['kind'] as String),
              e['address'] as String,
            ),
          )
          .toList();
      return UserProfile(
        user: _parseUser(p['user'] as Map<String, dynamic>),
        lastName: (p['lastName'] as String?) ?? '',
        firstName: (p['firstName'] as String?) ?? '',
        lastNameKana: (p['lastNameKana'] as String?) ?? '',
        firstNameKana: (p['firstNameKana'] as String?) ?? '',
        gender: (p['gender'] as String?) ?? '',
        address: (p['address'] as String?) ?? '',
        birthDate: (p['birthDate'] as String?) ?? '',
        phone1: (p['phone1'] as String?) ?? '',
        phone2: (p['phone2'] as String?) ?? '',
        courseIds: [
          for (final id in (p['courseIds'] as List<dynamic>? ?? const []))
            id as String,
        ],
        emails: emails,
      );
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<Uint8List?> userIcon(String userId) async {
    try {
      final data = await _client.getJson(
        '/users/${Uri.encodeComponent(userId)}/icon',
      );
      final url = data['downloadUrl'] as String?;
      if (url == null) return null;
      return await _client.downloadBytesFromPresignedUrl(url);
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<void> setUserIcon(String userId, Uint8List image) async {
    validateIconBytes(image);
    try {
      final encodedId = Uri.encodeComponent(userId);
      final presign = await _client.postJson(
        '/users/$encodedId/icon/presign',
        body: {'size': image.length},
      );
      await _client.uploadBytesToPresignedUrl(
        presign['uploadUrl'] as String,
        image,
        contentType: 'image/png',
      );
      await _client.putJson(
        '/users/$encodedId/icon',
        body: {'s3Key': presign['s3Key']},
      );
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  @override
  Future<void> removeUserIcon(String userId) async {
    try {
      await _client.deleteJson('/users/${Uri.encodeComponent(userId)}/icon');
    } on ApiException catch (e) {
      _rethrowAuth(e);
    }
  }

  static AppUser _parseUser(Map<String, dynamic> map) => AppUser(
    id: map['id'] as String,
    email: map['email'] as String,
    role: UserRole.fromDbValue(map['role'] as String),
    displayName: map['displayName'] as String,
    number: map['number'] as String?,
    institutionCode: map['institutionCode'] as String?,
    institutionName: map['institutionName'] as String?,
    enrollmentStatus: map['enrollmentStatus'] as String?,
  );
}
