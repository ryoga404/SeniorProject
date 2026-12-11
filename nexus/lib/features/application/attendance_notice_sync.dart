import '../auth/user.dart';
import '../class_room/class_room_repository.dart';
import '../records/attendance_rules.dart';
import '../records/records.dart';
import '../records/records_repository.dart';
import '../school_class/school_class.dart';
import '../timetable/timetable_entry.dart';
import '../timetable/timetable_period_config.dart';
import '../timetable/timetable_repository.dart';
import 'application.dart';

const Set<String> kAttendanceNoticeTypes = {'absence', 'late', 'early_leave'};
const int kMaxAbsenceSyncDays = 30;

final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final RegExp _timePattern = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?$');

DateTime? _parseRealDate(String? raw) {
  if (raw == null) return null;
  final match = _datePattern.firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (year < kMinRecordYear || year > kMaxRecordYear) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

String _normalizeFullWidthDigits(String value) {
  final buffer = StringBuffer();
  for (final code in value.codeUnits) {
    if (code >= 0xFF10 && code <= 0xFF19) {
      buffer.writeCharCode(code - 0xFF10 + 0x30);
    } else {
      buffer.writeCharCode(code);
    }
  }
  return buffer.toString();
}

/// `"HH:mm"`（`"9:30"` 等も許容）を 0〜1439 の分に変換する。不正なら null。
int? parseNoticeTimeMinutes(String? value) {
  if (value == null) return null;
  final match = _timePattern.firstMatch(value.trim());
  if (match == null) return null;
  final hour = int.parse(match[1]!);
  final minute = int.parse(match[2]!);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return hour * 60 + minute;
}

/// 欠席日数文字列から厳密に正整数（1〜[kMaxAbsenceSyncDays]）を取り出す。フォーム検証用。
int? tryParseAbsenceDays(String? raw) {
  if (raw == null) return null;
  final normalized = _normalizeFullWidthDigits(raw.trim());
  final match = RegExp(r'(\d+)').firstMatch(normalized);
  if (match == null) return null;
  final days = int.tryParse(match[1]!);
  if (days == null || days < 1 || days > kMaxAbsenceSyncDays) return null;
  return days;
}

/// 欠席日数文字列から日数を取得する（不正・欠損時は 1、上限 [kMaxAbsenceSyncDays]）。
int parseAbsenceDays(String? raw) {
  if (raw == null) return 1;
  final normalized = _normalizeFullWidthDigits(raw.trim());
  final match = RegExp(r'(\d+)').firstMatch(normalized);
  if (match == null) return 1;
  final days = int.tryParse(match[1]!) ?? 1;
  if (days < 1) return 1;
  return days > kMaxAbsenceSyncDays ? kMaxAbsenceSyncDays : days;
}

/// 遅刻届の入室時刻と時限の時間帯・上限分数から出欠ステータスを判定する。
AttendanceStatus? classifyLatePeriod({
  required int arrivalMinute,
  required TimetablePeriod period,
  required int lateLimitMinutes,
}) {
  if (arrivalMinute <= period.startMinute) return null;
  if (arrivalMinute < period.endMinute &&
      arrivalMinute - period.startMinute <= lateLimitMinutes) {
    return AttendanceStatus.late;
  }
  return AttendanceStatus.shortage;
}

/// 早退届の退室時刻と時限の時間帯・上限分数から出欠ステータスを判定する。
AttendanceStatus? classifyEarlyLeavePeriod({
  required int leaveMinute,
  required TimetablePeriod period,
  required int earlyLeaveLimitMinutes,
}) {
  if (leaveMinute >= period.endMinute) return null;
  if (leaveMinute > period.startMinute &&
      period.endMinute - leaveMinute <= earlyLeaveLimitMinutes) {
    return AttendanceStatus.earlyLeave;
  }
  return AttendanceStatus.shortage;
}

String buildAttendanceNoticeNote(StudentApplication application) {
  final reason = (application.payload['reason'] ?? '').trim();
  final String prefix;
  switch (application.type) {
    case 'absence':
      prefix = '欠席届承認';
    case 'late':
      final arrival = (application.payload['lateArrival'] ?? '').trim();
      prefix = arrival.isNotEmpty ? '遅刻届承認（入室 $arrival）' : '遅刻届承認';
    case 'early_leave':
      final leave = (application.payload['earlyLeaveTime'] ?? '').trim();
      prefix = leave.isNotEmpty ? '早退届承認（退室 $leave）' : '早退届承認';
    default:
      prefix = '${application.typeLabel}承認';
  }
  final full = reason.isNotEmpty ? '$prefix: $reason' : prefix;
  return full.length <= kMaxRecordNoteLength
      ? full
      : full.substring(0, kMaxRecordNoteLength);
}

/// 最終承認された欠席届・遅刻届・早退届から、出席管理へ反映すべきレコード一覧を生成する。
List<AttendanceRecord> buildAttendanceUpdatesForNotice({
  required StudentApplication application,
  required String classId,
  required List<TimetableEntry> timetableEntries,
  required TimetablePeriodConfig periodConfig,
  required AttendanceRules attendanceRules,
  required String recordedBy,
}) {
  if (!kAttendanceNoticeTypes.contains(application.type)) return const [];

  final List<DateTime> targetDates;
  int? noticeMinute;
  final AttendanceStatus hrStatus;

  switch (application.type) {
    case 'absence':
      final start = _parseRealDate(application.payload['absenceDate']);
      if (start == null) return const [];
      final days = parseAbsenceDays(application.payload['absenceDays']);
      targetDates = [
        for (var i = 0; i < days; i++)
          DateTime(start.year, start.month, start.day + i),
      ];
      hrStatus = AttendanceStatus.absent;
    case 'late':
      final date = _parseRealDate(application.payload['lateDate']);
      noticeMinute = parseNoticeTimeMinutes(application.payload['lateArrival']);
      if (date == null || noticeMinute == null) return const [];
      targetDates = [date];
      hrStatus = AttendanceStatus.late;
    case 'early_leave':
      final date = _parseRealDate(application.payload['earlyLeaveDate']);
      noticeMinute = parseNoticeTimeMinutes(
        application.payload['earlyLeaveTime'],
      );
      if (date == null || noticeMinute == null) return const [];
      targetDates = [date];
      hrStatus = AttendanceStatus.earlyLeave;
    default:
      return const [];
  }

  final note = buildAttendanceNoticeNote(application);
  final updates = <AttendanceRecord>[];

  for (final targetDate in targetDates) {
    final targetKey = dateKey(targetDate);
    updates.add(
      AttendanceRecord(
        id: 0,
        classId: classId,
        studentId: application.applicantUserId,
        date: targetDate,
        subjectId: 'HR',
        period: 0,
        status: hrStatus,
        recordedBy: recordedBy,
        note: note,
      ),
    );

    final dayEntries =
        timetableEntries
            .where(
              (entry) =>
                  !entry.isPersonal &&
                  entry.classId == classId &&
                  dateKey(entry.date) == targetKey,
            )
            .toList()
          ..sort((a, b) => a.period.compareTo(b.period));

    for (final entry in dayEntries) {
      if (entry.period < 1 || entry.period > periodConfig.periodCount) {
        continue;
      }
      if (TimetableNotice.fromStored(entry.notice).isCancelled) continue;
      if (entry.subjectId.trim().isEmpty || entry.subjectId == 'HR') continue;

      final period = periodConfig.periods[entry.period - 1];
      final AttendanceStatus? status;
      switch (application.type) {
        case 'absence':
          status = AttendanceStatus.absent;
        case 'late':
          status = classifyLatePeriod(
            arrivalMinute: noticeMinute!,
            period: period,
            lateLimitMinutes: attendanceRules.lateLimitMinutes,
          );
        case 'early_leave':
          status = classifyEarlyLeavePeriod(
            leaveMinute: noticeMinute!,
            period: period,
            earlyLeaveLimitMinutes: attendanceRules.earlyLeaveLimitMinutes,
          );
        default:
          status = null;
      }
      if (status != null) {
        updates.add(
          AttendanceRecord(
            id: 0,
            classId: classId,
            studentId: application.applicantUserId,
            date: targetDate,
            subjectId: entry.subjectId,
            period: entry.period,
            status: status,
            recordedBy: recordedBy,
            note: note,
          ),
        );
      }
    }
  }

  return updates;
}

/// インメモリ構成で最終承認された届け出を [AcademicRecordsRepository] へ反映する。
/// 既に公欠（[AttendanceStatus.excused]）が登録されているコマは上書きしない。
Future<int> syncApprovedAttendanceNotice({
  required StudentApplication application,
  required String reviewerUserId,
  required ClassRoomRepository classRoomRepository,
  required TimetableRepository timetableRepository,
  required AcademicRecordsRepository recordsRepository,
  required TimetablePeriodConfig periodConfig,
  required AttendanceRules attendanceRules,
}) async {
  if (!kAttendanceNoticeTypes.contains(application.type)) return 0;

  final classes = await classRoomRepository.accessibleClasses(
    query: const ClassQuery(),
    userId: application.applicantUserId,
    role: UserRole.student,
  );
  if (classes.isEmpty) return 0;

  final existing = await recordsRepository.attendance(
    userId: reviewerUserId,
    role: UserRole.admin,
  );
  final excusedKeys = {
    for (final r in existing)
      if (r.status == AttendanceStatus.excused)
        (r.classId, r.studentId, dateKey(r.date), r.subjectId, r.period),
  };

  var updatedCount = 0;
  for (final schoolClass in classes) {
    final entries = await timetableRepository.findAll(classId: schoolClass.id);
    final updates = buildAttendanceUpdatesForNotice(
      application: application,
      classId: schoolClass.id,
      timetableEntries: entries,
      periodConfig: periodConfig,
      attendanceRules: attendanceRules,
      recordedBy: reviewerUserId,
    );
    for (final record in updates) {
      final key = (
        record.classId,
        record.studentId,
        dateKey(record.date),
        record.subjectId,
        record.period,
      );
      if (excusedKeys.contains(key)) continue;
      await recordsRepository.saveAttendance(
        record: record,
        actorId: reviewerUserId,
        actorRole: UserRole.admin,
      );
      updatedCount++;
    }
  }
  return updatedCount;
}
