import '../school_class/class_repository.dart';
import '../subject/subject_repository.dart';
import 'timetable_entry.dart';

/// リポジトリ操作で起きる想定内のエラー（画面にそのまま表示できるメッセージを持つ）
class TimetableRepositoryException implements Exception {
  const TimetableRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 時限が範囲（1〜[kPeriodCount]）の外
class InvalidTimetablePeriodException extends TimetableRepositoryException {
  InvalidTimetablePeriodException(int period)
      : super('時限は1〜$kPeriodCountの範囲で指定してください（指定値: $period）');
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
  /// 時限が範囲外なら [InvalidTimetablePeriodException]、
  /// クラスが登録されていなければ [TimetableClassNotFoundException]、
  /// 科目が登録されていなければ [TimetableSubjectNotFoundException]
  Future<void> save(TimetableEntry entry);

  /// 削除。登録がなければ [TimetableEntryNotFoundException]
  Future<void> delete(String classId, DateTime date, int period);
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
  })  : _classRepository = classRepository,
        _subjectRepository = subjectRepository {
    // 初期データは確認せずそのまま入れる（テストや動作確認用）
    for (final e in seed) {
      final date = timetableDateOnly(e.date);
      _items[(e.classId, date, e.period)] = e.withDate(date);
    }
  }

  final ClassRepository _classRepository;
  final SubjectRepository _subjectRepository;
  final Map<(String, DateTime, int), TimetableEntry> _items = {};

  @override
  Future<List<TimetableEntry>> findAll({
    String? classId,
    DateTime? from,
    DateTime? to,
  }) async {
    final entries = _items.values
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
  ) async =>
      _items[(classId, timetableDateOnly(date), period)];

  @override
  Future<void> save(TimetableEntry entry) async {
    if (entry.period < 1 || entry.period > kPeriodCount) {
      throw InvalidTimetablePeriodException(entry.period);
    }
    if (await _classRepository.findById(entry.classId) == null) {
      throw TimetableClassNotFoundException(entry.classId);
    }
    if (await _subjectRepository.findById(entry.subjectId) == null) {
      throw TimetableSubjectNotFoundException(entry.subjectId);
    }
    final date = timetableDateOnly(entry.date);
    _items[(entry.classId, date, entry.period)] = entry.withDate(date);
  }

  @override
  Future<void> delete(String classId, DateTime date, int period) async {
    if (_items.remove((classId, timetableDateOnly(date), period)) == null) {
      throw TimetableEntryNotFoundException(date, period);
    }
  }
}
