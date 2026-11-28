import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/records/attendance_rules.dart';

void main() {
  const rules = AttendanceRules(); // 3遅早で1欠課、3欠課で1欠席

  test('換算欠席日数は小数になる（遅刻1回は 1/9 日）', () {
    const tally = AttendanceTally(rules: rules, late: 1);
    expect(tally.convertedAbsences, closeTo(1 / 9, 1e-9));
    expect(formatAbsenceDays(tally.convertedAbsences), '0.11');
  });

  test('欠席・欠課・遅刻・早退を合算して換算する。公欠は数えない', () {
    const tally = AttendanceTally(
      rules: rules,
      absent: 1,
      shortage: 1,
      late: 1,
      earlyLeave: 1,
      excused: 5,
    );
    // 1 + 1/3 + 2/9 = 1.5555…
    expect(tally.convertedAbsences, closeTo(1 + 1 / 3 + 2 / 9, 1e-9));
    expect(formatAbsenceDays(tally.convertedAbsences), '1.56');
  });

  test('整数のときは小数点を付けない', () {
    const tally = AttendanceTally(rules: rules, absent: 2);
    expect(formatAbsenceDays(tally.convertedAbsences), '2');
    expect(formatAbsenceDays(1.5), '1.5');
    expect(formatAbsenceDays(0), '0');
  });

  test('上限との比較は小数の誤差なしで行う', () {
    const justUnder = AttendanceTally(rules: rules, absent: 2, shortage: 2, late: 2);
    expect(justUnder.convertedAbsencesAtLeast(3), isFalse); // 2.888…
    const exact = AttendanceTally(rules: rules, absent: 2, shortage: 2, late: 3);
    expect(exact.convertedAbsencesAtLeast(3), isTrue); // 3.0
  });
}
