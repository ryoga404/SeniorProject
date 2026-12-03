import '../school_class/school_class.dart';
import 'timetable_entry.dart';

/// 時間割を見る人。「自分に関連する時間割」を判定するための仮の表現。
///
/// ログイン・ユーザロールが決まるまでの橋渡しで、決まったら
/// ログイン中のユーザからこの値を作って渡す。
///
/// - 学生: 所属しているクラスのID
/// - 教員: 授業の担当教員欄に自分の名前が入っているクラス（＋担任クラスなど）
class TimetableViewer {
  /// 全クラスを対象にする（管理者・開発中の既定値）
  const TimetableViewer.everyone()
      : isEveryone = true,
        classIds = const {},
        teacherName = null;

  /// 学生。[classIds] は所属クラスのID
  const TimetableViewer.student({required this.classIds})
      : isEveryone = false,
        teacherName = null;

  /// 教員。担当教員欄に [name] を含むクラスが関連クラスになる。
  /// 担任など授業欄に名前が出ないクラスは [classIds] で追加できる。
  const TimetableViewer.teacher({required String name, this.classIds = const {}})
      : isEveryone = false,
        teacherName = name;

  final bool isEveryone;
  final Set<String> classIds;
  final String? teacherName;

  /// 学生か。学生は所属クラス以外の時間割を見られない（絞り込みを外せない）
  bool get isStudent => !isEveryone && teacherName == null;

  /// [schoolClass] がこの人に関連するか。
  /// [entriesOfClass] はそのクラスの授業（教員の担当判定に使う）。
  bool isRelatedTo(
    SchoolClass schoolClass,
    Iterable<TimetableEntry> entriesOfClass,
  ) {
    if (isEveryone) return true;
    if (classIds.contains(schoolClass.id)) return true;

    final name = teacherName == null ? '' : _normalize(teacherName!);
    if (name.isEmpty) return false;
    return entriesOfClass.any((e) => _teacherNames(e.teacher).contains(name));
  }

  /// [entry] の授業がこの人に関係するか（ホームの「今日の時間割」の絞り込みに使う）。
  /// 全員対象なら常に true。学生は所属クラスの授業、教員は担当教員欄に名前がある授業。
  bool isMyEntry(TimetableEntry entry) {
    if (isEveryone) return true;
    if (classIds.contains(entry.classId)) return true;

    final name = teacherName == null ? '' : _normalize(teacherName!);
    if (name.isEmpty) return false;
    return _teacherNames(entry.teacher).contains(name);
  }

  /// 担当教員欄は「山田太郎、佐藤花子」のように複数名の場合がある
  static Iterable<String> _teacherNames(String teacher) => teacher
      .split(RegExp(r'[、,，/／・]+'))
      .map(_normalize)
      .where((n) => n.isNotEmpty);

  /// 「山田 太郎」と「山田太郎」を同じ名前として扱う
  static String _normalize(String value) => value.replaceAll(RegExp(r'\s+'), '');
}
