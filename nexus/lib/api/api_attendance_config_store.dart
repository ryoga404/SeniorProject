import '../features/records/attendance_rules.dart';
import '../features/settings/attendance_settings.dart';
import 'api_client.dart';

class ApiAttendanceConfigStore implements AttendanceConfigStore {
  ApiAttendanceConfigStore(this._client);

  final ApiClient _client;

  @override
  Future<AttendanceRules> load() async {
    final data = await _client.getJson('/settings/attendance');
    final rules = AttendanceRules.tryParse(data['settings'] ?? data);
    if (rules == null) {
      throw const FormatException('出席設定の応答形式が不正です');
    }
    return rules;
  }

  @override
  Future<void> save(AttendanceRules rules) async {
    await _client.putJson('/settings/attendance', body: rules.toJson());
  }
}
