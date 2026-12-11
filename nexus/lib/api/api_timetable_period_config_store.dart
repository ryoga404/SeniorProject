import '../features/timetable/timetable_period_config.dart';
import 'api_client.dart';

class ApiTimetablePeriodConfigStore implements TimetablePeriodConfigStore {
  ApiTimetablePeriodConfigStore(this._client);

  final ApiClient _client;

  @override
  Future<TimetablePeriodConfig> load() async {
    final data = await _client.getJson('/settings/timetable');
    final config = TimetablePeriodConfig.tryParse(data['settings'] ?? data);
    if (config == null) {
      throw const FormatException('時間割設定の応答形式が不正です');
    }
    return config;
  }

  @override
  Future<void> save(TimetablePeriodConfig config) async {
    await _client.putJson('/settings/timetable', body: config.toJson());
  }
}
