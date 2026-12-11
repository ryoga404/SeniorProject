import 'package:flutter/foundation.dart';

const int kMaxTimetablePeriods = 8;
const int kDefaultTimetablePeriodCount = 5;

class TimetablePeriod {
  const TimetablePeriod({required this.startMinute, required this.endMinute});

  final int startMinute;
  final int endMinute;

  String get timeRangeLabel =>
      '${_formatMinute(startMinute)}–${_formatMinute(endMinute)}';

  Map<String, Object> toJson(int period) => {
    'period': period,
    'startMinute': startMinute,
    'endMinute': endMinute,
  };

  static String _formatMinute(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is TimetablePeriod &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute;

  @override
  int get hashCode => Object.hash(startMinute, endMinute);
}

const List<TimetablePeriod> _defaultPeriods = [
  TimetablePeriod(startMinute: 540, endMinute: 630),
  TimetablePeriod(startMinute: 640, endMinute: 730),
  TimetablePeriod(startMinute: 780, endMinute: 870),
  TimetablePeriod(startMinute: 880, endMinute: 970),
  TimetablePeriod(startMinute: 980, endMinute: 1070),
  TimetablePeriod(startMinute: 1080, endMinute: 1170),
  TimetablePeriod(startMinute: 1180, endMinute: 1270),
  TimetablePeriod(startMinute: 1280, endMinute: 1370),
];

const List<TimetablePeriod> _initialPeriods = [
  TimetablePeriod(startMinute: 540, endMinute: 630),
  TimetablePeriod(startMinute: 640, endMinute: 730),
  TimetablePeriod(startMinute: 780, endMinute: 870),
  TimetablePeriod(startMinute: 880, endMinute: 970),
  TimetablePeriod(startMinute: 980, endMinute: 1070),
];

class TimetablePeriodConfig {
  const TimetablePeriodConfig({this.periods = _initialPeriods});

  final List<TimetablePeriod> periods;

  int get periodCount => periods.length;

  static const defaults = TimetablePeriodConfig();

  String? validate() {
    if (periods.isEmpty || periods.length > kMaxTimetablePeriods) {
      return '時限数は1〜$kMaxTimetablePeriodsの範囲で設定してください';
    }
    var previousEnd = 0;
    for (final period in periods) {
      if (period.startMinute < 0 ||
          period.startMinute >= 1440 ||
          period.endMinute <= period.startMinute ||
          period.endMinute > 1440) {
        return '各時限の開始・終了時刻を正しく設定してください';
      }
      if (period.startMinute < previousEnd) {
        return '時限の時間帯が重ならないように設定してください';
      }
      previousEnd = period.endMinute;
    }
    return null;
  }

  TimetablePeriodConfig withPeriodCount(int count) {
    final bounded = count.clamp(1, kMaxTimetablePeriods);
    return TimetablePeriodConfig(
      periods: [
        for (var index = 0; index < bounded; index++)
          index < periods.length ? periods[index] : _defaultPeriods[index],
      ],
    );
  }

  TimetablePeriodConfig copyWithPeriod(int index, TimetablePeriod period) =>
      TimetablePeriodConfig(
        periods: [
          for (var i = 0; i < periods.length; i++)
            i == index ? period : periods[i],
        ],
      );

  Map<String, Object> toJson() => {
    'periods': [
      for (var i = 0; i < periods.length; i++) periods[i].toJson(i + 1),
    ],
  };

  static TimetablePeriodConfig? tryParse(Object? raw) {
    if (raw is! Map || raw['periods'] is! List) return null;
    final rawPeriods = raw['periods'] as List;
    if (rawPeriods.isEmpty || rawPeriods.length > kMaxTimetablePeriods) {
      return null;
    }
    final periods = <TimetablePeriod>[];
    for (var index = 0; index < rawPeriods.length; index++) {
      final item = rawPeriods[index];
      if (item is! Map ||
          item['period'] != index + 1 ||
          item['startMinute'] is! num ||
          item['endMinute'] is! num) {
        return null;
      }
      periods.add(
        TimetablePeriod(
          startMinute: (item['startMinute'] as num).toInt(),
          endMinute: (item['endMinute'] as num).toInt(),
        ),
      );
    }
    final config = TimetablePeriodConfig(periods: periods);
    return config.validate() == null ? config : null;
  }

  @override
  bool operator ==(Object other) =>
      other is TimetablePeriodConfig && listEquals(other.periods, periods);

  @override
  int get hashCode => Object.hashAll(periods);
}

abstract class TimetablePeriodConfigStore {
  Future<TimetablePeriodConfig> load();
  Future<void> save(TimetablePeriodConfig config);
}

class TimetablePeriodSettings extends ChangeNotifier {
  TimetablePeriodSettings({
    TimetablePeriodConfig config = TimetablePeriodConfig.defaults,
    this.store,
  }) : _config = config;

  static TimetablePeriodSettings shared = TimetablePeriodSettings();

  final TimetablePeriodConfigStore? store;
  TimetablePeriodConfig _config;

  TimetablePeriodConfig get config => _config;

  Future<void> refresh() async {
    final remote = store;
    if (remote == null) return;
    _apply(await remote.load());
  }

  Future<void> save(TimetablePeriodConfig next) async {
    final problem = next.validate();
    if (problem != null) throw ArgumentError(problem);
    final remote = store;
    if (remote != null) await remote.save(next);
    _apply(next);
  }

  void _apply(TimetablePeriodConfig next) {
    if (next == _config) return;
    _config = next;
    notifyListeners();
  }
}
