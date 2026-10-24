import '../class_room/class_room_repository.dart';
import '../school_class/class_repository.dart';
import '../timetable/timetable_dialogs.dart';
import '../timetable/timetable_entry.dart';
import 'app_notification.dart';
import 'notification_repository.dart';

/// 時間割が追加・更新されたとき、そのクラスに所属するユーザーへの通知を作る。
///
/// 所属は、クラスルームのメンバー（[ClassRoomRepository.members]）で判断する。
/// 操作した本人には送らない（自分で変えたことは知っているため）。
///
/// 作るのは通知のデータ（[NotificationRepository] への保存）まで。端末のOSの通知として表示するのは、
/// 受信者がログインしたときに `NotificationCenter` が行う。
class TimetableChangeNotifier {
  TimetableChangeNotifier({
    required this.classRoomRepository,
    required this.classRepository,
    required this.notifications,
  });

  final ClassRoomRepository classRoomRepository;
  final ClassRepository classRepository;
  final NotificationRepository notifications;

  /// 通知本文に載せる連絡事項の最大文字数（長いと通知が読みにくい）
  static const int maxNoticeLength = 60;

  /// 時間割の1コマが保存されたことを通知する。通知を作った人数を返す。
  ///
  /// - [entry]: 保存した内容
  /// - [previous]: 保存前の内容。null なら新規の追加、あれば更新
  /// - [actorId]: 保存した人。この人には送らない
  ///
  /// 更新で内容が何も変わっていないとき、所属するユーザーがいないときは何も作らず 0 を返す。
  Future<int> notifySaved({
    required TimetableEntry entry,
    TimetableEntry? previous,
    String? actorId,
  }) async {
    if (previous != null && _sameContent(previous, entry)) return 0;

    final members = await classRoomRepository.members(entry.classId);
    final recipients = <String>{
      for (final member in members)
        if (member.userId != actorId) member.userId,
    };
    if (recipients.isEmpty) return 0;

    final isNew = previous == null;
    final className = await _classLabel(entry.classId);
    final kind = isNew
        ? NotificationKind.timetableAdded
        : NotificationKind.timetableUpdated;
    final title = isNew ? '時間割が追加されました' : '時間割が更新されました';
    final body = _body(className, entry);

    await notifications.addAll([
      for (final userId in recipients)
        NewNotification(
          userId: userId,
          classId: entry.classId,
          kind: kind,
          title: title,
          body: body,
        ),
    ]);
    return recipients.length;
  }

  String _body(String className, TimetableEntry entry) {
    final buffer = StringBuffer()
      ..write('$className ${timetableSlotLabel(entry.date, entry.period)}\n')
      ..write(entry.subjectName);
    if (entry.room.isNotEmpty) buffer.write('（${entry.room}）');
    if (entry.isExam) buffer.write('【科目試験】');
    final notice = entry.notice.trim();
    if (notice.isNotEmpty) {
      final shown = notice.length > maxNoticeLength
          ? '${notice.substring(0, maxNoticeLength)}…'
          : notice;
      buffer.write('\n連絡: $shown');
    }
    return buffer.toString();
  }

  /// 「情報エキスパート学科 S1A1」のようなクラスの表示名（時間割のタブと同じ書き方）。
  /// クラスや学科が見つからなければ、IDをそのまま使う
  Future<String> _classLabel(String classId) async {
    final schoolClass = await classRepository.findById(classId);
    if (schoolClass == null) return classId;
    final courses = await classRepository.courses();
    final courseName = courses
            .where((c) => c.id == schoolClass.courseId)
            .map((c) => c.name)
            .firstOrNull ??
        schoolClass.courseId;
    return '$courseName ${schoolClass.name}';
  }

  /// 通知する意味のある内容が同じか（保存し直しただけの更新は通知しない）
  bool _sameContent(TimetableEntry a, TimetableEntry b) =>
      a.subjectId == b.subjectId &&
      a.subjectName == b.subjectName &&
      a.teacher == b.teacher &&
      a.room == b.room &&
      a.notice == b.notice &&
      a.isExam == b.isExam;
}
