import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/application/attendance_notice_sync.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/records/attendance_rules.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/records/records_repository.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/settings/attendance_settings.dart';
import 'package:nexus/features/settings/feature_settings.dart';
import 'package:nexus/features/settings/settings_screen.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_period_config.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';

class _MemoryAttendanceStore implements AttendanceConfigStore {
  AttendanceRules? saved;

  @override
  Future<AttendanceRules> load() async => saved ?? const AttendanceRules();

  @override
  Future<void> save(AttendanceRules rules) async {
    saved = rules;
  }
}

void main() {
  final date = DateTime(2026, 12, 11);
  final sampleEntries = [
    TimetableEntry(
      classId: 'C1',
      date: date,
      period: 1,
      subjectId: 'S1',
      subjectName: '科目1',
    ),
    TimetableEntry(
      classId: 'C1',
      date: date,
      period: 2,
      subjectId: 'S2',
      subjectName: '科目2',
    ),
    TimetableEntry(
      classId: 'C1',
      date: date,
      period: 3,
      subjectId: 'S3',
      subjectName: '科目3',
    ),
    TimetableEntry(
      classId: 'C1',
      date: date,
      period: 4,
      subjectId: 'S4',
      subjectName: '科目4',
      notice: '【状態:休講】',
    ),
    TimetableEntry(
      classId: 'C1',
      date: date,
      period: 5,
      subjectId: 'S5',
      subjectName: '科目5',
    ),
  ];

  group('attendance_notice_sync', () {
    test('遅刻届: 授業開始からの上限分数で遅刻と欠課を判定する', () {
      StudentApplication lateApp(String arrival) => StudentApplication(
        id: 'app-late',
        applicantUserId: 'u-stu',
        type: 'late',
        payload: {
          'lateDate': '2026-12-11',
          'lateArrival': arrival,
          'reason': '電車遅延',
        },
        status: ApplicationStatus.approved,
        submittedAt: date,
        updatedAt: date,
      );

      // 1限: 09:00-10:30, 2限: 10:40-12:10, 上限 15分
      const rules = AttendanceRules(lateLimitMinutes: 15);

      Map<int, AttendanceStatus> statusesFor(String arrival) {
        final updates = buildAttendanceUpdatesForNotice(
          application: lateApp(arrival),
          classId: 'C1',
          timetableEntries: sampleEntries,
          periodConfig: TimetablePeriodConfig.defaults,
          attendanceRules: rules,
          recordedBy: 'u-teacher',
        );
        return {for (final r in updates) r.period: r.status};
      }

      // 開始15分後 (09:15) は遅刻、16分後 (09:16) は欠課
      expect(statusesFor('09:15'), {
        0: AttendanceStatus.late,
        1: AttendanceStatus.late,
      });
      expect(statusesFor('09:16'), {
        0: AttendanceStatus.late,
        1: AttendanceStatus.shortage,
      });
      // 10:50: 1限終了後 -> 欠課、2限開始10分後 -> 遅刻、3限以降未変更
      expect(statusesFor('10:50'), {
        0: AttendanceStatus.late,
        1: AttendanceStatus.shortage,
        2: AttendanceStatus.late,
      });
      // 1限開始前 (08:55): HR のみ遅刻
      expect(statusesFor('08:55'), {0: AttendanceStatus.late});
    });

    test('早退届: 授業終了からの上限分数で早退と欠課を判定し休講はスキップする', () {
      StudentApplication earlyApp(String leaveTime) => StudentApplication(
        id: 'app-early',
        applicantUserId: 'u-stu',
        type: 'early_leave',
        payload: {
          'earlyLeaveDate': '2026-12-11',
          'earlyLeaveTime': leaveTime,
          'reason': '通院',
        },
        status: ApplicationStatus.approved,
        submittedAt: date,
        updatedAt: date,
      );

      // 3限: 13:00-14:30, 4限: 休講, 5限: 16:20-17:50, 上限 30分
      const rules = AttendanceRules(earlyLeaveLimitMinutes: 30);

      Map<int, AttendanceStatus> statusesFor(String leaveTime) {
        final updates = buildAttendanceUpdatesForNotice(
          application: earlyApp(leaveTime),
          classId: 'C1',
          timetableEntries: sampleEntries,
          periodConfig: TimetablePeriodConfig.defaults,
          attendanceRules: rules,
          recordedBy: 'u-admin',
        );
        return {for (final r in updates) r.period: r.status};
      }

      // 14:00 (終了30分前): 3限=早退, 4限=休講スキップ, 5限=欠課, HR=早退
      expect(statusesFor('14:00'), {
        0: AttendanceStatus.earlyLeave,
        3: AttendanceStatus.earlyLeave,
        5: AttendanceStatus.shortage,
      });
      // 13:59 (終了31分前): 3限=欠課, 5限=欠課, HR=早退
      expect(statusesFor('13:59'), {
        0: AttendanceStatus.earlyLeave,
        3: AttendanceStatus.shortage,
        5: AttendanceStatus.shortage,
      });
      // 12:20 (昼休み): 1・2限未変更, 3・5限=欠課, HR=早退
      expect(statusesFor('12:20'), {
        0: AttendanceStatus.earlyLeave,
        3: AttendanceStatus.shortage,
        5: AttendanceStatus.shortage,
      });
    });

    test('欠席届（複数日）と多段承認・公欠保護が InMemory で動作する', () async {
      final classes = InMemoryClassRepository(
        courses: const [Course(id: 'IS', name: '情報システム科', years: 3)],
        classes: const [
          SchoolClass(
            id: 'C1',
            year: 2026,
            courseId: 'IS',
            grade: 1,
            name: '1年A組',
          ),
        ],
      );
      final subjects = InMemorySubjectRepository(
        seed: const [
          Subject(
            id: 'S1',
            name: '数学',
            term: Term.firstHalf,
            grade: 1,
            department: '情報システム科',
          ),
          Subject(
            id: 'S2',
            name: '英語',
            term: Term.firstHalf,
            grade: 1,
            department: '情報システム科',
          ),
        ],
      );
      final classRooms = InMemoryClassRoomRepository(classRepository: classes);
      await classRooms.addMember(
        classId: 'C1',
        userId: 'u-stu',
        displayName: '山田 太郎',
        role: UserRole.student,
      );
      final timetable = InMemoryTimetableRepository(
        classRepository: classes,
        subjectRepository: subjects,
        seed: [
          TimetableEntry(
            classId: 'C1',
            date: DateTime(2026, 12, 11),
            period: 1,
            subjectId: 'S1',
            subjectName: '数学',
          ),
          TimetableEntry(
            classId: 'C1',
            date: DateTime(2026, 12, 12),
            period: 2,
            subjectId: 'S2',
            subjectName: '英語',
          ),
        ],
      );
      final records = InMemoryAcademicRecordsRepository();
      // 12/11 1限は事前に公欠を登録しておく（上書き保護されるべき）
      await records.saveAttendance(
        record: AttendanceRecord(
          id: 0,
          classId: 'C1',
          studentId: 'u-stu',
          date: DateTime(2026, 12, 11),
          subjectId: 'S1',
          period: 1,
          status: AttendanceStatus.excused,
          recordedBy: 'u-teacher',
        ),
        actorId: 'u-teacher',
        actorRole: UserRole.teacher,
      );

      final apps = InMemoryApplicationRepository(
        onApproved: (approved, reviewer) => syncApprovedAttendanceNotice(
          application: approved,
          reviewerUserId: reviewer,
          classRoomRepository: classRooms,
          timetableRepository: timetable,
          recordsRepository: records,
          periodConfig: TimetablePeriodConfig.defaults,
          attendanceRules: const AttendanceRules(),
        ),
      );
      await apps.saveApprovalRoute(
        typeId: 'absence',
        stepRoles: [
          ['teacher'],
          ['admin'],
        ],
        actorUserId: 'u-admin',
      );
      final submitted = await apps.submit(
        applicantUserId: 'u-stu',
        type: 'absence',
        payload: {
          'absenceDate': '2026-12-11',
          'absenceDays': '2日間',
          'reason': '体調不良',
        },
      );

      // 1次承認ではまだ反映されない
      final firstResult = await apps.approve(
        applicationId: submitted.id,
        reviewerUserId: 'u-teacher',
      );
      expect(firstResult, isNull);
      final afterFirst = await records.attendance(
        userId: 'u-admin',
        role: UserRole.admin,
      );
      expect(afterFirst, hasLength(1));

      // 2次（最終）承認で 12/11 HR, 12/12 HR, 12/12 2限 の3件が反映され、12/11 1限の公欠は保護される
      final secondResult = await apps.approve(
        applicationId: submitted.id,
        reviewerUserId: 'u-admin',
      );
      expect(secondResult, 3);

      final afterFinal = await records.attendance(
        userId: 'u-admin',
        role: UserRole.admin,
      );
      final byKey = {
        for (final r in afterFinal) (dateKey(r.date), r.period, r.subjectId): r.status,
      };
      expect(byKey, {
        ('2026-12-11', 0, 'HR'): AttendanceStatus.absent,
        ('2026-12-11', 1, 'S1'): AttendanceStatus.excused,
        ('2026-12-12', 0, 'HR'): AttendanceStatus.absent,
        ('2026-12-12', 2, 'S2'): AttendanceStatus.absent,
      });
    });
  });

  testWidgets('管理者設定の出席設定画面で遅刻・早退の上限分数を変更して保存できる', (tester) async {
    final store = _MemoryAttendanceStore();
    final attendanceSettings = AttendanceSettings(store: store);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: FeatureSettings(),
          attendanceSettings: attendanceSettings,
          section: SettingsSection.attendance,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('30分'), findsNWidgets(2));

    // 遅刻上限を -5分 (30 -> 25)
    await tester.scrollUntilVisible(
      find.byKey(kAttendanceLateLimitDownKey),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(kAttendanceLateLimitDownKey));
    await tester.pumpAndSettle();

    // 早退上限を +5分 (30 -> 35)
    await tester.scrollUntilVisible(
      find.byKey(kAttendanceEarlyLeaveLimitUpKey),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(kAttendanceEarlyLeaveLimitUpKey));
    await tester.pumpAndSettle();

    // 保存ボタンを押下
    await tester.scrollUntilVisible(
      find.byKey(kAttendanceSettingsSaveKey),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(kAttendanceSettingsSaveKey));
    await tester.pumpAndSettle();

    expect(store.saved?.lateLimitMinutes, 25);
    expect(store.saved?.earlyLeaveLimitMinutes, 35);
    expect(attendanceSettings.rules.lateLimitMinutes, 25);
    expect(attendanceSettings.rules.earlyLeaveLimitMinutes, 35);
  });
}
