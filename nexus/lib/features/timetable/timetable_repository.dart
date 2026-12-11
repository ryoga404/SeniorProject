import '../school_class/class_repository.dart';
import '../subject/subject_repository.dart';
import 'timetable_entry.dart';
import 'timetable_period_config.dart';

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class TimetableRepositoryException implements Exception {
  const TimetableRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 時限が現在の時間割設定の範囲外
class InvalidTimetablePeriodException extends TimetableRepositoryException {
  InvalidTimetablePeriodException(int period, {int periodCount = kPeriodCount})
    : super('時限は1〜$periodCountの範囲で指定してください（指定値: $period）');
}

/// コマの入力が正しくない（長すぎる・日付が範囲外など）
class InvalidTimetableEntryException extends TimetableRepositoryException {
  const InvalidTimetableEntryException(super.message);
}

/// 教室・担当教員・連絡事項の最大文字数
const int kMaxTimetableRoomLength = 50;
const int kMaxTimetableTeacherLength = 400;
const int kMaxTimetableNoticeLength = 500;

/// コマの入力チェック。InMemory と API の両方のリポジトリが保存前に呼ぶ
void validateTimetableEntry(
  TimetableEntry entry, {
  int periodCount = kPeriodCount,
}) {
  if (entry.period < 1 || entry.period > periodCount) {
    throw InvalidTimetablePeriodException(
      entry.period,
      periodCount: periodCount,
    );
  }
  if (entry.date.year < 2000 || entry.date.year > 2100) {
    throw const InvalidTimetableEntryException('日付は2000〜2100年で指定してください');
  }
  if (entry.room.length > kMaxTimetableRoomLength) {
    throw const InvalidTimetableEntryException(
      '教室は$kMaxTimetableRoomLength文字以内で入力してください',
    );
  }
  if (entry.teacher.length > kMaxTimetableTeacherLength) {
    throw const InvalidTimetableEntryException(
      '担当教員は$kMaxTimetableTeacherLength文字以内で入力してください',
    );
  }
  if (entry.notice.length > kMaxTimetableNoticeLength) {
    throw const InvalidTimetableEntryException(
      '連絡事項は$kMaxTimetableNoticeLength文字以内で入力してください',
    );
  }
}

/// 対象のコマに授業が登録されていない
class TimetableEntryNotFoundException extends TimetableRepositoryException {
  TimetableEntryNotFoundException(DateTime date, int period)
    : super('${date.month}月${date.day}日の$period限には授業が登録されていません');
}

/// クラスが登録されていない。時間割は、クラス機能で登録済みのクラスにしか作れない
class TimetableClassNotFoundException extends TimetableRepositoryException {
  TimetableClassNotFoundException(String id)
    : super('クラスID「$id」は登録されていないため、時間割を登録できません');
}

/// 科目が登録されていない。時間割に入れられるのは、科目機能で登録済みの科目だけ
class TimetableSubjectNotFoundException extends TimetableRepositoryException {
  TimetableSubjectNotFoundException(String id)
    : super('科目ID「$id」は登録されていないため、時間割に登録できません');
}

/// 教員が設定したコマは、学生には編集できない
class TimetableCellLockedException extends TimetableRepositoryException {
  const TimetableCellLockedException() : super('教員が設定したコマは編集できません');
}

/// 行事の入力が正しくない（題名が空・長すぎる、メモが長すぎる）
class InvalidTimetableEventException extends TimetableRepositoryException {
  const InvalidTimetableEventException(super.message);
}

/// 対象の日に行事が登録されていない
class TimetableEventNotFoundException extends TimetableRepositoryException {
  TimetableEventNotFoundException(DateTime date)
    : super('${date.month}月${date.day}日には行事が登録されていません');
}

/// 行事の入力チェック。題名・メモの前後の空白を取り除いた行事を返す。
/// 題名が空・長すぎる、メモが長すぎるときは [InvalidTimetableEventException]。
/// 各リポジトリが保存前に呼ぶ。
TimetableEvent validatedTimetableEvent(TimetableEvent event) {
  final title = event.title.trim();
  final note = event.note.trim();
  if (title.isEmpty) {
    throw const InvalidTimetableEventException('行事の題名を入力してください');
  }
  if (title.length > kMaxTimetableEventTitleLength) {
    throw const InvalidTimetableEventException(
      '行事の題名は$kMaxTimetableEventTitleLength文字以内で入力してください',
    );
  }
  if (note.length > kMaxTimetableEventNoteLength) {
    throw const InvalidTimetableEventException(
      '行事のメモは$kMaxTimetableEventNoteLength文字以内で入力してください',
    );
  }
  return TimetableEvent(
    classId: event.classId,
    date: timetableDateOnly(event.date),
    title: title,
    note: note,
  );
}

/// 時間割の保存先。時間割はクラスごと、日付ごとに持つ。
///
/// クラスはクラス機能（[ClassRepository]）で登録したものだけが対象で、
/// 時間割側ではクラスを作ったり消したりしない。
///
/// 日付は時刻を無視して「その日」で扱う（保存・検索のときに0時へそろえる）。
///
/// DB（XAMPP / PostgreSQL）が決まったら、このインターフェースを実装した
/// クラスに差し替えるだけで画面側は変更不要。
abstract class TimetableRepository {
  /// 登録済みのコマを、クラス → 日付 → 時限の順で返す。
  /// [classId] を指定するとそのクラスのみ
  /// [from] と [to] を指定すると、その日付範囲（両端を含む）のみ
  Future<List<TimetableEntry>> findAll({
    String? classId,
    DateTime? from,
    DateTime? to,
  });

  /// 指定のコマを1件取得。登録がなければ null
  Future<TimetableEntry?> find(String classId, DateTime date, int period);

  /// 登録または上書き（同じクラス・日付・時限があれば置き換える）。
  /// 時限が現在の時間割設定の範囲外なら [InvalidTimetablePeriodException]、
  /// クラスが登録されていなければ [TimetableClassNotFoundException]、
  /// 科目が登録されていなければ [TimetableSubjectNotFoundException]
  Future<void> save(TimetableEntry entry);

  /// 削除。登録がなければ [TimetableEntryNotFoundException]
  Future<void> delete(String classId, DateTime date, int period);

  /// 登録済みの行事を、クラス → 日付の順で返す。
  /// [classId] を指定するとそのクラスのみ、[from] と [to] を指定するとその日付範囲（両端を含む）のみ
  Future<List<TimetableEvent>> findEvents({
    String? classId,
    DateTime? from,
    DateTime? to,
  });

  /// 行事を登録または上書き（同じクラス・日付があれば置き換える）。
  /// 題名が空・長すぎる、メモが長すぎるときは [InvalidTimetableEventException]、
  /// クラスが登録されていなければ [TimetableClassNotFoundException]
  Future<void> saveEvent(TimetableEvent event);

  /// 行事を削除。登録がなければ [TimetableEventNotFoundException]
  Future<void> deleteEvent(String classId, DateTime date);
}

/// メモリ上に保持するだけの実装（アプリ終了でデータは消える）。
///
/// 保存時に、クラスが [classRepository] に、科目が [subjectRepository] に
/// 登録済みかを確認する。
class InMemoryTimetableRepository implements TimetableRepository {
  InMemoryTimetableRepository({
    required ClassRepository classRepository,
    required SubjectRepository subjectRepository,
    Iterable<TimetableEntry> seed = const [],
    String? Function()? studentId,
    TimetablePeriodSettings? periodSettings,
  }) : _classRepository = classRepository,
       _subjectRepository = subjectRepository,
       _periodSettings = periodSettings ?? TimetablePeriodSettings.shared,
       _studentId = studentId {
    // 初期データは確認せずそのまま入れる（テストや動作確認用）
    for (final e in seed) {
      final date = timetableDateOnly(e.date);
      _items[(e.classId, date, e.period)] = e.withDate(date);
    }
  }

  final ClassRepository _classRepository;
  final SubjectRepository _subjectRepository;
  final TimetablePeriodSettings _periodSettings;
  final Map<(String, DateTime, int), TimetableEntry> _items = {};

  /// 操作中の学生のID。学生以外なら null
  final String? Function()? _studentId;

  /// 学生ごとの自分用のコマ
  final Map<String, Map<(String, DateTime, int), TimetableEntry>> _personal =
      {};

  /// 今の利用者に見えるコマ。同じマスは教員の登録を優先する
  Map<(String, DateTime, int), TimetableEntry> get _visible {
    final id = _studentId?.call();
    if (id == null) return _items;
    return {...?_personal[id], ..._items};
  }

  final Map<(String, DateTime), TimetableEvent> _events = {};

  @override
  Future<List<TimetableEntry>> findAll({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    final entries =
        _visible.values
            .where(
              (e) =>
                  (classId == null || e.classId == classId) &&
                  (from == null || !e.date.isBefore(timetableDateOnly(from))) &&
                  (to == null || !e.date.isAfter(timetableDateOnly(to))),
            )
            .toList()
          ..sort((a, b) {
            final byClass = a.classId.compareTo(b.classId);
            if (byClass != 0) return byClass;
            final byDate = a.date.compareTo(b.date);
            if (byDate != 0) return byDate;
            return a.period.compareTo(b.period);
          });
    return entries;
  }

  @override
  Future<TimetableEntry?> find(
    String classId,
    DateTime date,
    int period,
  ) async => _visible[(classId, timetableDateOnly(date), period)];

  @override
  Future<void> save(TimetableEntry entry) async {
    validateTimetableEntry(
      entry,
      periodCount: _periodSettings.config.periodCount,
    );
    if (await _classRepository.findById(entry.classId) == null) {
      throw TimetableClassNotFoundException(entry.classId);
    }
    if (await _subjectRepository.findById(entry.subjectId) == null) {
      throw TimetableSubjectNotFoundException(entry.subjectId);
    }
    final date = timetableDateOnly(entry.date);
    final key = (entry.classId, date, entry.period);
    final id = _studentId?.call();
    if (id == null) {
      _items[key] = entry.withDate(date).copyWith(isPersonal: false);
      return;
    }
    if (_items.containsKey(key)) throw const TimetableCellLockedException();
    (_personal[id] ??= {})[key] = entry
        .withDate(date)
        .copyWith(isPersonal: true);
  }

  @override
  Future<void> delete(String classId, DateTime date, int period) async {
    final key = (classId, timetableDateOnly(date), period);
    final id = _studentId?.call();
    final removed = id == null
        ? _items.remove(key)
        : _personal[id]?.remove(key);
    if (removed == null) {
      if (id != null && _items.containsKey(key)) {
        throw const TimetableCellLockedException();
      }
      throw TimetableEntryNotFoundException(date, period);
    }
  }

  @override
  Future<List<TimetableEvent>> findEvents({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    return _events.values
        .where(
          (e) =>
              (classId == null || e.classId == classId) &&
              (from == null || !e.date.isBefore(timetableDateOnly(from))) &&
              (to == null || !e.date.isAfter(timetableDateOnly(to))),
        )
        .toList()
      ..sort((a, b) {
        final byClass = a.classId.compareTo(b.classId);
        return byClass != 0 ? byClass : a.date.compareTo(b.date);
      });
  }

  @override
  Future<void> saveEvent(TimetableEvent event) async {
    final valid = validatedTimetableEvent(event);
    if (await _classRepository.findById(valid.classId) == null) {
      throw TimetableClassNotFoundException(valid.classId);
    }
    _events[(valid.classId, valid.date)] = valid;
  }

  @override
  Future<void> deleteEvent(String classId, DateTime date) async {
    if (_events.remove((classId, timetableDateOnly(date))) == null) {
      throw TimetableEventNotFoundException(date);
    }
  }
}
