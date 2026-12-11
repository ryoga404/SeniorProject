import '../features/timetable/timetable_entry.dart';
import '../features/timetable/timetable_period_config.dart';
import '../features/timetable/timetable_repository.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [TimetableRepository] 実装。
class ApiTimetableRepository implements TimetableRepository {
  ApiTimetableRepository(
    this._client, {
    TimetablePeriodSettings? periodSettings,
  }) : _periodSettings = periodSettings ?? TimetablePeriodSettings.shared;

  final ApiClient _client;
  final TimetablePeriodSettings _periodSettings;

  Never _rethrowTimetable(ApiException e) {
    switch (e.code) {
      case 'INVALID_TIMETABLE_PERIOD':
        throw InvalidTimetablePeriodException(
          (e.details['period'] as num?)?.toInt() ?? 0,
          periodCount:
              (e.details['periodCount'] as num?)?.toInt() ??
              _periodSettings.config.periodCount,
        );
      case 'TIMETABLE_CLASS_NOT_FOUND':
        throw TimetableClassNotFoundException(
          (e.details['classId'] as String?) ?? '',
        );
      case 'TIMETABLE_SUBJECT_NOT_FOUND':
        throw TimetableSubjectNotFoundException(
          (e.details['subjectId'] as String?) ?? '',
        );
      case 'TIMETABLE_ENTRY_NOT_FOUND':
        final dateStr = e.details['date'] as String?;
        final period = (e.details['period'] as num?)?.toInt() ?? 1;
        throw TimetableEntryNotFoundException(
          dateStr != null ? parseApiDate(dateStr) : DateTime.now(),
          period,
        );
      case 'TIMETABLE_EVENT_NOT_FOUND':
        final dateStr = e.details['date'] as String?;
        throw TimetableEventNotFoundException(
          dateStr != null ? parseApiDate(dateStr) : DateTime.now(),
        );
      case 'TIMETABLE_CELL_LOCKED':
        throw const TimetableCellLockedException();
      case 'INVALID_TIMETABLE_EVENT':
        throw InvalidTimetableEventException(e.message);
      default:
        throw TimetableRepositoryException(e.message);
    }
  }

  @override
  Future<List<TimetableEntry>> findAll({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      final params = <String, String>{
        'classId': ?classId,
        if (from != null) 'from': formatApiDate(from),
        if (to != null) 'to': formatApiDate(to),
      };
      final data = await _client.getJson('/timetable/entries', query: params);
      final list = data['entries'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseEntry(item),
      ];
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<TimetableEntry?> find(
    String classId,
    DateTime date,
    int period,
  ) async {
    try {
      final data = await _client.getJson(
        '/timetable/entries',
        query: {
          'classId': classId,
          'date': formatApiDate(date),
          'period': '$period',
        },
      );
      final list = data['entries'] as List<dynamic>? ?? const [];
      if (list.isEmpty) return null;
      return _parseEntry(list.first as Map<String, dynamic>);
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<void> save(TimetableEntry entry) async {
    validateTimetableEntry(
      entry,
      periodCount: _periodSettings.config.periodCount,
    );
    try {
      await _client.putJson(
        '/timetable/entries',
        body: {
          'classId': entry.classId,
          'date': formatApiDate(entry.date),
          'period': entry.period,
          'subjectId': entry.subjectId,
          'subjectName': entry.subjectName,
          'teacher': entry.teacher,
          'room': entry.room,
          'notice': entry.notice,
          'isExam': entry.isExam,
        },
      );
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<void> delete(String classId, DateTime date, int period) async {
    try {
      await _client.deleteJson(
        '/timetable/entries',
        query: {
          'classId': classId,
          'date': formatApiDate(date),
          'period': '$period',
        },
      );
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<List<TimetableEvent>> findEvents({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      final params = <String, String>{
        'classId': ?classId,
        if (from != null) 'from': formatApiDate(from),
        if (to != null) 'to': formatApiDate(to),
      };
      final data = await _client.getJson('/timetable/events', query: params);
      final list = data['events'] as List<dynamic>? ?? const [];
      return [
        for (final item in list.cast<Map<String, dynamic>>()) _parseEvent(item),
      ];
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<void> saveEvent(TimetableEvent event) async {
    final valid = validatedTimetableEvent(event);
    try {
      await _client.putJson(
        '/timetable/events',
        body: {
          'classId': valid.classId,
          'date': formatApiDate(valid.date),
          'title': valid.title,
          'note': valid.note,
        },
      );
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  @override
  Future<void> deleteEvent(String classId, DateTime date) async {
    try {
      await _client.deleteJson(
        '/timetable/events',
        query: {'classId': classId, 'date': formatApiDate(date)},
      );
    } on ApiException catch (e) {
      _rethrowTimetable(e);
    }
  }

  static TimetableEntry _parseEntry(Map<String, dynamic> map) => TimetableEntry(
    classId: map['classId'] as String,
    date: parseApiDate(map['date'] as String),
    period: (map['period'] as num).toInt(),
    subjectId: map['subjectId'] as String,
    subjectName: map['subjectName'] as String,
    teacher: (map['teacher'] as String?) ?? '',
    room: (map['room'] as String?) ?? '',
    notice: (map['notice'] as String?) ?? '',
    isExam: map['isExam'] as bool? ?? false,
    isPersonal: map['isPersonal'] as bool? ?? false,
  );

  static TimetableEvent _parseEvent(Map<String, dynamic> map) => TimetableEvent(
    classId: map['classId'] as String,
    date: parseApiDate(map['date'] as String),
    title: map['title'] as String,
    note: (map['note'] as String?) ?? '',
  );
}
