import 'package:flutter/services.dart';

/// 生年月日（数字8桁）を、打つそばから範囲に収める入力フォーマッター。
///
/// - 最初の4桁（年）: 1800年〜今年
/// - 次の2桁（月）: 01〜12（今年なら今月まで）
/// - 次の2桁（日）: 01〜その月の末日（今月なら今日まで）
///
/// 範囲に入らない数字は入力できない（貼り付けた値が範囲外のときは、直前の入力のまま）。
/// 数字以外を除くのは、`FilteringTextInputFormatter.digitsOnly` と組み合わせて行う。
class BirthDateInputFormatter extends TextInputFormatter {
  BirthDateInputFormatter({DateTime Function()? today})
      : _today = today ?? DateTime.now;

  final DateTime Function() _today;

  /// 入力できる最も古い年
  static const int minYear = 1800;

  /// [digits] が、範囲に収まる入力の途中（または完成）の形か
  static bool isValidPrefix(String digits, DateTime today) {
    if (digits.length > 8 || !RegExp(r'^[0-9]*$').hasMatch(digits)) {
      return false;
    }
    if (digits.isEmpty) return true;

    // 年: 4桁に満たないうちは、その続きに範囲内の年があるか
    final yearLength = digits.length < 4 ? digits.length : 4;
    var scale = 1;
    for (var i = yearLength; i < 4; i++) {
      scale *= 10;
    }
    final low = int.parse(digits.substring(0, yearLength)) * scale;
    final high = low + scale - 1;
    if (yearLength < 4) return high >= minYear && low <= today.year;
    final year = low;
    if (year < minYear || year > today.year) return false;
    if (digits.length == 4) return true;

    // 月
    final monthText = digits.substring(4, digits.length < 6 ? digits.length : 6);
    final maxMonth = year == today.year ? today.month : 12;
    final months = [
      for (var m = 1; m <= maxMonth; m++) m.toString().padLeft(2, '0'),
    ];
    if (!months.any((m) => m.startsWith(monthText))) return false;
    if (digits.length <= 6) return true;

    // 日
    final month = int.parse(monthText);
    var maxDay = DateTime(year, month + 1, 0).day;
    if (year == today.year && month == today.month && today.day < maxDay) {
      maxDay = today.day;
    }
    final dayText = digits.substring(6);
    final days = [
      for (var d = 1; d <= maxDay; d++) d.toString().padLeft(2, '0'),
    ];
    return days.any((d) => d.startsWith(dayText));
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return isValidPrefix(newValue.text, _today()) ? newValue : oldValue;
  }
}
