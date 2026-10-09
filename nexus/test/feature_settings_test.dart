import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/settings/app_feature.dart';
import 'package:nexus/features/settings/feature_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('保存が無いときはすべての機能が有効', () async {
    final settings = await FeatureSettings.load();

    expect(settings.enabledFeatures, AppFeature.values);
  });

  test('無効にした機能は保存され、次に読み込んだときも無効のまま', () async {
    final first = await FeatureSettings.load();
    first.setEnabled(AppFeature.timetable, false);

    final second = await FeatureSettings.load();
    expect(second.isEnabled(AppFeature.timetable), isFalse);
    expect(second.isEnabled(AppFeature.subject), isTrue);
  });

  test('有効に戻すと保存も戻る', () async {
    final first = await FeatureSettings.load();
    first.setEnabled(AppFeature.timetable, false);
    first.setEnabled(AppFeature.timetable, true);

    final second = await FeatureSettings.load();
    expect(second.enabledFeatures, AppFeature.values);
  });

  test('保存に無い機能（後から追加された機能）は有効で始まる', () async {
    SharedPreferences.setMockInitialValues({
      FeatureSettings.storageKey: ['timetable'],
    });

    final settings = await FeatureSettings.load();
    expect(settings.isEnabled(AppFeature.timetable), isFalse);
    expect(settings.isEnabled(AppFeature.subject), isTrue);
  });

  test('変更は購読者に通知され、同じ値への変更は通知されない', () async {
    final settings = await FeatureSettings.load();
    var notified = 0;
    settings.addListener(() => notified++);

    settings.setEnabled(AppFeature.subject, false);
    settings.setEnabled(AppFeature.subject, false);

    expect(notified, 1);
  });

  test('保存先を渡さないときはメモリ上だけで動く', () {
    final settings = FeatureSettings();
    settings.setEnabled(AppFeature.timetable, false);

    expect(
      settings.enabledFeatures,
      [AppFeature.subject, AppFeature.schoolClass, AppFeature.applications],
    );
  });
}
