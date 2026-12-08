/// 1日あたりの時限数。仕様書に記載がないため暫定値（現状は1〜5限）。
const int kPeriodCount = 5;

/// 時間割の曜日列。表示したい曜日を変える場合はこの enum を増減する。
enum TimetableDay {
  monday('月'),
  tuesday('火'),
  wednesday('水'),
  thursday('木'),
  friday('金'),
  saturday('土'),
  sunday('日');

  const TimetableDay(this.label);

  /// 画面表示用の1文字表記（例: 月）
  final String label;
}

/// 時刻を落とした日付（その日の0時）を返す。授業の日付はこの形で扱う。
DateTime timetableDateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 連絡事項に保存する状態マーカーと、画面に表示する通常メモ。
class TimetableNotice {
  const TimetableNotice({
    this.isCancelled = false,
    this.isClassroomChanged = false,
    this.message = '',
  });

  static const _cancelledMarker = '【状態:休講】';
  static const _classroomChangedMarker = '【状態:教室変更】';

  final bool isCancelled;
  final bool isClassroomChanged;
  final String message;

  factory TimetableNotice.fromStored(String value) {
    var isCancelled = false;
    var isClassroomChanged = false;
    final messageLines = <String>[];

    for (final line in value.split('\n')) {
      final trimmed = line.trim();
      if (trimmed == _cancelledMarker) {
        isCancelled = true;
      } else if (trimmed == _classroomChangedMarker) {
        isClassroomChanged = true;
      } else if (trimmed == '休講' || trimmed.startsWith('休講')) {
        isCancelled = true;
        final message = trimmed.substring('休講'.length).replaceFirst(
              RegExp(r'^[：:　\s]+'),
              '',
            );
        if (message.isNotEmpty) messageLines.add(message);
      } else if (trimmed == '教室変更' || trimmed.startsWith('教室変更')) {
        isClassroomChanged = true;
        final message = trimmed.substring('教室変更'.length).replaceFirst(
              RegExp(r'^[：:　\s]+'),
              '',
            );
        if (message.isNotEmpty) messageLines.add(message);
      } else {
        messageLines.add(line);
      }
    }

    final message = messageLines.join('\n').trim();
    return TimetableNotice(
      isCancelled: isCancelled,
      isClassroomChanged: isClassroomChanged,
      message: message,
    );
  }

  String get storedValue => [
        if (isCancelled) _cancelledMarker,
        if (isClassroomChanged) _classroomChangedMarker,
        if (message.trim().isNotEmpty) message.trim(),
      ].join('\n');
}

/// [today] を含む週（月曜始まり）の、[day] にあたる日付を返す。
DateTime timetableDateOf(DateTime today, TimetableDay day) {
  final monday =
      DateTime(today.year, today.month, today.day - (today.weekday - 1));
  return DateTime(monday.year, monday.month, monday.day + day.index);
}

/// 週の見出し用の年月ラベル。月をまたぐ週は両方の月を出す（例: 2026年10月・11月）。
String timetableWeekLabel(DateTime monday, DateTime sunday) {
  if (monday.year == sunday.year && monday.month == sunday.month) {
    return '${monday.year}年${monday.month}月';
  }
  if (monday.year == sunday.year) {
    return '${monday.year}年${monday.month}月・${sunday.month}月';
  }
  return '${monday.year}年${monday.month}月・${sunday.year}年${sunday.month}月';
}

/// 時間割の1コマ（クラス × 日付 × 時限）に登録された授業情報。
///
/// 週ごと・日ごとに内容が違ってよいので、曜日ではなく日付で1コマを決める。
/// クラスID・日付・時限の組が1コマを一意に決める。
class TimetableEntry {
  const TimetableEntry({
    required this.classId,
    required this.date,
    required this.period,
    required this.subjectId,
    required this.subjectName,
    this.teacher = '',
    this.room = '',
    this.notice = '',
    this.isExam = false,
    this.isPersonal = false,
  });

  /// どのクラスの時間割か（クラス機能で登録済みのクラスのID）
  final String classId;

  /// 授業の日付（時刻は使わない。[timetableDateOnly] の形で渡す）
  final DateTime date;

  /// 時限（1始まり）
  final int period;

  /// 科目。科目機能で登録済みの科目のID（Subject.id）。登録されていない科目は選べない
  final String subjectId;

  /// 科目名（登録時の科目名を表示用に控えておく）
  final String subjectName;

  /// 担当教員（複数名の場合は「、」区切り）
  final String teacher;

  /// 教室
  final String room;

  /// 連絡事項
  final String notice;

  /// 科目試験か。true のコマは時間割で青系の色で表示する
  final bool isExam;

  /// 学生が自分用に登録したコマか（本人にだけ表示される）
  final bool isPersonal;

  /// 日付から求めた曜日
  TimetableDay get day => TimetableDay.values[date.weekday - 1];

  /// クラス・日付・時限はコマの識別子なので変更できない。それ以外の項目のみコピー可能。
  TimetableEntry copyWith({
    String? subjectId,
    String? subjectName,
    String? teacher,
    String? room,
    String? notice,
    bool? isExam,
    bool? isPersonal,
  }) {
    return TimetableEntry(
      classId: classId,
      date: date,
      period: period,
      subjectId: subjectId ?? this.subjectId,
      subjectName: subjectName ?? this.subjectName,
      teacher: teacher ?? this.teacher,
      room: room ?? this.room,
      notice: notice ?? this.notice,
      isExam: isExam ?? this.isExam,
      isPersonal: isPersonal ?? this.isPersonal,
    );
  }

  /// 同じ内容で別の日付のコマにしたもの（前の週のコピーなどに使う）
  TimetableEntry withDate(DateTime newDate) {
    return TimetableEntry(
      classId: classId,
      date: timetableDateOnly(newDate),
      period: period,
      subjectId: subjectId,
      subjectName: subjectName,
      teacher: teacher,
      room: room,
      notice: notice,
      isExam: isExam,
      isPersonal: isPersonal,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TimetableEntry &&
            other.classId == classId &&
            other.date == date &&
            other.period == period &&
            other.subjectId == subjectId &&
            other.subjectName == subjectName &&
            other.teacher == teacher &&
            other.room == room &&
            other.notice == notice &&
            other.isExam == isExam &&
            other.isPersonal == isPersonal;
  }

  @override
  int get hashCode => Object.hash(
        classId,
        date,
        period,
        subjectId,
        subjectName,
        teacher,
        room,
        notice,
        isExam,
        isPersonal,
      );

  @override
  String toString() =>
      'TimetableEntry($classId ${date.month}/${date.day}（${day.label}）$period限, subjectId: $subjectId, subjectName: $subjectName, teacher: $teacher, room: $room, notice: $notice, isExam: $isExam)';
}

/// 行事の題名の最大文字数（表の小さなマスに入るので短くしておく）
const int kMaxTimetableEventTitleLength = 30;

/// 行事のメモの最大文字数
const int kMaxTimetableEventNoteLength = 500;

/// 時間割の「行事」（クラス × 日付に1件）。
///
/// 遠足・健康診断・文化祭のように、何限かは決まっていないが「その日にある」ことを載せる。
/// 授業（[TimetableEntry]）とは別に持ち、時間割の表では曜日の見出しと1限の間の行に出す。
/// 1日に複数の行事があるときは、題名にまとめて書く（例: 「遠足・午後は短縮」）。
class TimetableEvent {
  const TimetableEvent({
    required this.classId,
    required this.date,
    required this.title,
    this.note = '',
  });

  /// どのクラスの時間割か（クラス機能で登録済みのクラスのID）
  final String classId;

  /// 行事の日付（時刻は使わない。[timetableDateOnly] の形で渡す）
  final DateTime date;

  /// 題名（表のマスに出る。必須）
  final String title;

  /// 詳しい説明（持ち物・集合時間など）。無くてもよい
  final String note;

  /// 日付から求めた曜日
  TimetableDay get day => TimetableDay.values[date.weekday - 1];

  /// クラス・日付は識別子なので変更できない。題名とメモだけコピー可能
  TimetableEvent copyWith({String? title, String? note}) => TimetableEvent(
        classId: classId,
        date: date,
        title: title ?? this.title,
        note: note ?? this.note,
      );

  /// 同じ内容で別の日付にしたもの
  TimetableEvent withDate(DateTime newDate) => TimetableEvent(
        classId: classId,
        date: timetableDateOnly(newDate),
        title: title,
        note: note,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableEvent &&
          other.classId == classId &&
          other.date == date &&
          other.title == title &&
          other.note == note;

  @override
  int get hashCode => Object.hash(classId, date, title, note);

  @override
  String toString() =>
      'TimetableEvent($classId ${date.month}/${date.day}（${day.label}）, title: $title, note: $note)';
}
