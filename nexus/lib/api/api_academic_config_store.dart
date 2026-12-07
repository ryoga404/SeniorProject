import '../features/settings/academic_config.dart';
import 'api_client.dart';

/// 学期・学年の設定を、AWS の `app_config` に保存する [AcademicConfigStore]。
///
/// - `GET /settings/academic`: 全ユーザーが読める。保存が無ければ 404 か、空の本文
/// - `PUT /settings/academic`: 管理者だけ。本文は [AcademicConfig.toJson] の形
///
/// 本文・応答の形（どちらも同じ。`settings` で包んでいても読める）:
/// `{"terms":[{"id":"term1","label":"前期"}], "grades":{"count":4,"labels":["1年","2年","3年","4年"]}}`
class ApiAcademicConfigStore implements AcademicConfigStore {
  ApiAcademicConfigStore(this._client);

  final ApiClient _client;

  @override
  Future<AcademicConfig?> load() async {
    try {
      final data = await _client.getJson('/settings/academic');
      return AcademicConfig.tryParse(data['settings'] ?? data);
    } on ApiException catch (e) {
      // まだ保存されていない（APIが未対応を含む）ときは、既定値のままにする
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> save(AcademicConfig config) async {
    await _client.putJson('/settings/academic', body: config.toJson());
  }
}
