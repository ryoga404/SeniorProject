import 'package:flutter/material.dart';

// モノトーン配色（白・黒・グレー階調）。申請画面と同じ値にそろえている
const Color kMonoInk = Color(0xFF111111);
const Color kMonoGrey = Color(0xFF6B6B6B);
const Color kMonoLine = Color(0xFFDADADA);
const Color kMonoSoft = Color(0xFFF0F0F0);
const Color kMonoBackground = Color(0xFFF7F7F7);

/// 入力フォーム用のモノトーンのテーマ。入力欄・ボタン・選択部品の色をまとめて白黒にする。
///
/// 入力チェックのエラー表示だけは、見落とさないよう標準の赤のままにしている
ThemeData monoFormTheme(ThemeData base) {
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color, width: width),
      );

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );

  return base.copyWith(
    scaffoldBackgroundColor: kMonoBackground,
    colorScheme: base.colorScheme.copyWith(
      primary: kMonoInk,
      onPrimary: Colors.white,
      surfaceTint: Colors.transparent,
      secondaryContainer: kMonoSoft,
      onSecondaryContainer: kMonoInk,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: border(kMonoLine),
      enabledBorder: border(kMonoLine),
      focusedBorder: border(kMonoInk, 1.5),
      labelStyle: const TextStyle(color: kMonoGrey),
      floatingLabelStyle: const TextStyle(color: kMonoInk),
      helperStyle: const TextStyle(color: kMonoGrey),
      prefixStyle: const TextStyle(color: kMonoInk),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: kMonoInk),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: kMonoInk),
    dividerTheme: const DividerThemeData(color: kMonoLine, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kMonoInk,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kMonoInk,
        side: const BorderSide(color: kMonoLine),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: kMonoInk),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? kMonoInk : Colors.white,
      ),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: const BorderSide(color: kMonoGrey, width: 1.5),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: kMonoSoft,
      side: const BorderSide(color: kMonoLine),
      labelStyle: const TextStyle(color: kMonoInk),
      deleteIconColor: kMonoGrey,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? kMonoInk : Colors.white,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : kMonoInk,
        ),
        side: const WidgetStatePropertyAll(BorderSide(color: kMonoLine)),
      ),
    ),
  );
}
