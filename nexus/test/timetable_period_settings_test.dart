import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/settings/timetable_settings_view.dart';
import 'package:nexus/features/timetable/timetable_period_config.dart';

class _MemoryTimetablePeriodStore implements TimetablePeriodConfigStore {
  TimetablePeriodConfig? saved;

  @override
  Future<TimetablePeriodConfig> load() async =>
      saved ?? TimetablePeriodConfig.defaults;

  @override
  Future<void> save(TimetablePeriodConfig config) async {
    saved = config;
  }
}

void main() {
  test('period config validates ranges and round-trips the API shape', () {
    final config = TimetablePeriodConfig.defaults.withPeriodCount(8);

    expect(config.validate(), isNull);
    expect(TimetablePeriodConfig.tryParse(config.toJson()), config);
    expect(
      TimetablePeriodConfig(
        periods: [
          const TimetablePeriod(startMinute: 540, endMinute: 630),
          const TimetablePeriod(startMinute: 620, endMinute: 700),
        ],
      ).validate(),
      contains('重ならない'),
    );
    expect(TimetablePeriodConfig.defaults.withPeriodCount(9).periodCount, 8);
  });

  testWidgets('admin timetable settings can add and save a period', (
    tester,
  ) async {
    final store = _MemoryTimetablePeriodStore();
    final settings = TimetablePeriodSettings(store: store);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TimetableSettingsView(settings: settings)),
      ),
    );

    expect(find.text('5'), findsOneWidget);
    await tester.tap(find.byKey(kTimetablePeriodAddKey));
    await tester.pumpAndSettle();
    expect(find.text('6'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(kTimetablePeriodSaveKey),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(kTimetablePeriodSaveKey));
    await tester.pumpAndSettle();

    expect(store.saved?.periodCount, 6);
    expect(settings.config.periodCount, 6);
  });
}
