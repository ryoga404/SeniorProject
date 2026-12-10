import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/records/attendance_rules.dart';
import 'package:nexus/features/records/grade_report_pdf.dart';
import 'package:nexus/features/records/grade_scale.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/subject/subject.dart';

GradeRecord _grade(String subjectId, String term, int score) => GradeRecord(
      id: 0,
      classId: 'C1',
      studentId: 'S1',
      subjectId: subjectId,
      term: term,
      score: score,
      recordedBy: 'T1',
    );

AttendanceRecord _attendance(
  String classId,
  AttendanceStatus status, {
  String subjectId = 'MATH',
  int period = 1,
}) =>
    AttendanceRecord(
      id: 0,
      classId: classId,
      studentId: 'S1',
      date: DateTime(2026, 5, 1),
      subjectId: subjectId,
      period: period,
      status: status,
      recordedBy: 'T1',
    );

void main() {
  const subjects = {
    'MATH': Subject(
      id: 'MATH',
      name: '数学',
      term: Term.firstHalf,
      grade: 1,
      department: '情報',
      credits: 2,
    ),
    'ENG': Subject(
      id: 'ENG',
      name: '英語',
      term: Term.secondHalf,
      grade: 2,
      department: '情報',
    ),
    'PE': Subject(
      id: 'PE',
      name: '体育',
      term: Term.firstHalf,
      grade: kCommonGrade,
      department: kCommonDepartment,
      credits: 1,
    ),
  };

  test('成績表の行は 学年 → 学期 → 科目名 の順で、共通は最後。単位は科目から引く', () {
    final rows = buildGradeReportRows(
      grades: [
        _grade('PE', '前期', 95),
        _grade('ENG', '後期', 85),
        _grade('MATH', '後期', 50),
        _grade('MATH', '前期', 75),
      ],
      subjectNames: {for (final s in subjects.values) s.id: s.name},
      scale: const GradeScale(),
      subjects: subjects,
    );

    expect(
      [for (final r in rows) (r.grade, r.term, r.subjectName)],
      [
        (1, '前期', '数学'),
        (1, '後期', '数学'),
        (2, '後期', '英語'),
        (kCommonGrade, '前期', '体育'),
      ],
    );
    expect([for (final r in rows) r.evaluation], ['良', '不可', '優', '秀']);
    // 単位は科目に登録されていれば出し、無ければ null
    expect([for (final r in rows) r.credits], [2, 2, null, 1]);
  });

  test('成績表の評価は 5・4・3・2・1 や 5段階以外の設定にも対応する', () {
    const fiveNumbers = GradeScale(
      bands: [
        GradeBand(label: '5', minScore: 90),
        GradeBand(label: '4', minScore: 80),
        GradeBand(label: '3', minScore: 70),
        GradeBand(label: '2', minScore: 60),
        GradeBand(label: '1', minScore: 0),
      ],
    );
    final numericRows = buildGradeReportRows(
      grades: [
        _grade('PE', '前期', 95),
        _grade('ENG', '後期', 85),
        _grade('MATH', '後期', 50),
        _grade('MATH', '前期', 75),
      ],
      subjectNames: {for (final s in subjects.values) s.id: s.name},
      scale: fiveNumbers,
      subjects: subjects,
    );
    expect([for (final r in numericRows) r.evaluation], ['3', '1', '4', '5']);

    const passFail = GradeScale(
      bands: [
        GradeBand(label: '合格', minScore: 60),
        GradeBand(label: '不合格', minScore: 0),
      ],
    );
    final passFailRows = buildGradeReportRows(
      grades: [
        _grade('MATH', '前期', 60),
        _grade('MATH', '後期', 59),
      ],
      subjectNames: {for (final s in subjects.values) s.id: s.name},
      scale: passFail,
      subjects: subjects,
    );
    expect(
      [for (final r in passFailRows) r.evaluation],
      ['合格', '不合格'],
    );
  });

  test('出欠は学年ごとに、欠課合計・遅早合計・換算欠席日数を数える', () {
    final result = buildGradeReportAttendance(
      records: [
        // 1年のクラス: 欠課2・遅刻1・早退1・欠席1
        _attendance('C1', AttendanceStatus.shortage, period: 1),
        _attendance('C1', AttendanceStatus.shortage, period: 2),
        _attendance('C1', AttendanceStatus.late, period: 3),
        _attendance('C1', AttendanceStatus.earlyLeave, period: 4),
        _attendance('C1', AttendanceStatus.absent, period: 5),
        // 公欠・出席はどれにも数えない
        _attendance('C1', AttendanceStatus.excused, period: 6),
        _attendance('C1', AttendanceStatus.present, period: 7),
        // 2年のクラス: 遅刻1だけ
        _attendance('C2', AttendanceStatus.late),
      ],
      rules: const AttendanceRules(),
      classGrades: {'C1': 1, 'C2': 2},
      subjects: subjects,
    );

    expect([for (final a in result) a.grade], [1, 2]);

    final first = result[0];
    expect(first.shortage, 2);
    expect(first.lateEarly, 2);
    // 換算: (欠席1×3 + 欠課2) × 3 + 遅刻1 + 早退1 = 17、これを 3×3 で割る
    expect(first.convertedAbsences, closeTo(17 / 9, 1e-9));
    expect(formatAbsenceDays(first.convertedAbsences), '1.89');

    final second = result[1];
    expect(second.shortage, 0);
    expect(second.lateEarly, 1);
    expect(second.convertedAbsences, closeTo(1 / 9, 1e-9));
  });

  test('クラスの学年が分からない記録は科目の学年で、どちらも決められなければ共通に入れる', () {
    final result = buildGradeReportAttendance(
      records: [
        _attendance('UNKNOWN', AttendanceStatus.shortage, subjectId: 'ENG'),
        _attendance('UNKNOWN', AttendanceStatus.shortage, subjectId: 'HR'),
      ],
      rules: const AttendanceRules(),
      subjects: subjects,
    );

    expect([for (final a in result) a.grade], [2, kCommonGrade]);
    expect([for (final a in result) a.shortage], [1, 1]);
  });

  test('出欠の記録が無ければ集計は空', () {
    expect(
      buildGradeReportAttendance(records: const [], rules: const AttendanceRules()),
      isEmpty,
    );
  });
}
