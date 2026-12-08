import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/records/attendance_screen.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/records/records_repository.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';

const _teacher = AppUser(
  id: 'teacher-1',
  email: 'teacher@example.test',
  role: UserRole.teacher,
  displayName: '担当教員',
  number: 'T001',
);
const _student = AppUser(
  id: 'student-1',
  email: 'student@example.test',
  role: UserRole.student,
  displayName: '久能 俊輔',
  number: 'S001',
);
const _course = Course(id: 'IS', name: '情報システム科', years: 3);
const _subject = Subject(
  id: 'MATH',
  name: '数学',
  term: Term.firstHalf,
  grade: 1,
  department: '情報システム科',
  teacherNumbers: ['T001'],
);

Future<InMemoryAcademicRecordsRepository> _pumpAttendanceScreen(
  WidgetTester tester, {
  required bool addTeacherToClass,
  List<Subject> subjectSeed = const [_subject],
}) async {
  final schoolClass = SchoolClass(
    id: 'IS1A',
    year: 2026,
    courseId: 'IS',
    grade: 1,
    name: '1年A組',
    createdBy: addTeacherToClass ? 'class-owner' : _teacher.id,
  );
  final classes = InMemoryClassRepository(
    courses: [_course],
    classes: [schoolClass],
  );
  final subjects = InMemorySubjectRepository(seed: subjectSeed);
  final classRooms = InMemoryClassRoomRepository(classRepository: classes);
  await classRooms.addMember(
    classId: schoolClass.id,
    userId: _student.id,
    displayName: _student.displayName,
    role: UserRole.student,
  );
  if (addTeacherToClass) {
    await classRooms.addMember(
      classId: schoolClass.id,
      userId: _teacher.id,
      displayName: _teacher.displayName,
      role: _teacher.role,
    );
  }
  final date = DateTime.now();
  final timetable = InMemoryTimetableRepository(
    classRepository: classes,
    subjectRepository: subjects,
    seed: [
      for (var index = 0; index < subjectSeed.length; index++)
        TimetableEntry(
          classId: schoolClass.id,
          date: date,
          period: index + 1,
          subjectId: subjectSeed[index].id,
          subjectName: subjectSeed[index].name,
          teacher: _teacher.displayName,
        ),
    ],
  );
  final records = InMemoryAcademicRecordsRepository();
  await tester.pumpWidget(
    MaterialApp(
      home: AttendanceManagementScreen(
        records: records,
        classRooms: classRooms,
        subjects: subjects,
        timetable: timetable,
        classRepository: classes,
        user: _teacher,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return records;
}

void main() {
  setUp(() {
    AcademicSettings.shared = AcademicSettings();
  });

  tearDown(() {
    AcademicSettings.shared = AcademicSettings();
  });

  testWidgets('時間割科目を表示し、クラス作成教員はHR・担当科目の一括出席を使える', (tester) async {
    final records = await _pumpAttendanceScreen(
      tester,
      addTeacherToClass: false,
    );

    expect(find.text('久能俊輔'), findsOneWidget);
    expect(find.text('1限\n数学'), findsOneWidget);
    final bulkButtons = tester
        .widgetList<TextButton>(find.widgetWithText(TextButton, '一括出席'))
        .toList();
    expect(bulkButtons, hasLength(2));
    expect(bulkButtons.first.onPressed, isNotNull);
    expect(bulkButtons.last.onPressed, isNotNull);

    await tester.tap(find.widgetWithText(TextButton, '一括出席').last);
    await tester.pumpAndSettle();

    final attendance = await records.attendance(
      userId: _teacher.id,
      role: _teacher.role,
    );
    expect(attendance, hasLength(1));
    expect(attendance.single.subjectId, _subject.id);
    expect(attendance.single.period, 1);
    expect(attendance.single.status, AttendanceStatus.present);
  });

  testWidgets('クラス所属教員はHRの一括出席を使える', (tester) async {
    final records = await _pumpAttendanceScreen(
      tester,
      addTeacherToClass: true,
    );

    final bulkButtons = tester
        .widgetList<TextButton>(find.widgetWithText(TextButton, '一括出席'))
        .toList();
    expect(bulkButtons.first.onPressed, isNotNull);

    await tester.tap(find.widgetWithText(TextButton, '一括出席').first);
    await tester.pumpAndSettle();

    final attendance = await records.attendance(
      userId: _teacher.id,
      role: _teacher.role,
    );
    expect(attendance, hasLength(1));
    expect(attendance.single.subjectId, 'HR');
    expect(attendance.single.period, 0);
  });

  testWidgets('成績入力は選択中の学期の科目だけを表示し、3学期制にも対応する', (tester) async {
    AcademicSettings.shared = AcademicSettings(
      config: const AcademicConfig(
        terms: [
          AcademicTerm(id: 'term1', label: '1学期'),
          AcademicTerm(id: 'term2', label: '2学期'),
          AcademicTerm(id: 'term3', label: '3学期'),
        ],
      ),
    );
    final subjects = [
      _subject,
      Subject(
        id: 'ENG',
        name: '英語',
        term: Term.fromKey('term2'),
        grade: 1,
        department: '情報システム科',
        teacherNumbers: [_teacher.number!],
      ),
      Subject(
        id: 'CHEM',
        name: '化学',
        term: Term.fromKey('term3'),
        grade: 1,
        department: '情報システム科',
        teacherNumbers: [_teacher.number!],
      ),
    ];
    await _pumpAttendanceScreen(
      tester,
      addTeacherToClass: false,
      subjectSeed: subjects,
    );
    await tester.tap(find.text('成績入力'));
    await tester.pumpAndSettle();

    DropdownButton<String> gradeSubjectDropdown() =>
        tester.widget(find.byKey(const ValueKey('grade_subject_dropdown')));
    final termDropdownFinder = find.byKey(
      const ValueKey('grade_term_dropdown'),
    );
    expect(gradeSubjectDropdown().items!.map((item) => item.value), ['MATH']);

    await tester.tap(termDropdownFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3学期').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButton<String>>(termDropdownFinder).value,
      'term3',
    );
    expect(gradeSubjectDropdown().items!.map((item) => item.value), ['CHEM']);

    await tester.tap(termDropdownFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2学期').last);
    await tester.pumpAndSettle();
    expect(gradeSubjectDropdown().items!.map((item) => item.value), ['ENG']);
  });
}
