import 'package:flutter/material.dart';

// モノトーン配色（白・黒・グレー階調）。申請画面と同じ値にそろえている
const Color kMonoInk = Color(0xFF111111);
const Color kMonoGrey = Color(0xFF6B6B6B);
const Color kMonoLine = Color(0xFFDADADA);
const Color kMonoSoft = Color(0xFFF0F0F0);
const Color kMonoBackground = Color(0xFFF7F7F7);

/// 入力フォーム用のテーマ。文字や操作色はモノトーンにし、選択背景には設定色を使う。
///
/// 入力チェックのエラー表示だけは、見落とさないよう標準の赤のままにしている
ThemeData monoFormTheme(ThemeData base) {
  if (base.brightness == Brightness.dark) {
    final selectionColor = base.colorScheme.secondaryContainer;
    return base.copyWith(
      scaffoldBackgroundColor: base.colorScheme.surface,
      colorScheme: base.colorScheme.copyWith(
        primaryContainer: selectionColor,
        secondaryContainer: selectionColor,
        tertiaryContainer: selectionColor,
        onPrimaryContainer: base.colorScheme.onPrimaryContainer,
        onSecondaryContainer: base.colorScheme.onSecondaryContainer,
        onTertiaryContainer: base.colorScheme.onTertiaryContainer,
      ),
    );
  }

  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color, width: width),
      );

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final selectionColor = base.colorScheme.secondaryContainer;

  return base.copyWith(
    scaffoldBackgroundColor: kMonoBackground,
    colorScheme: base.colorScheme.copyWith(
      primary: kMonoInk,
      onPrimary: Colors.white,
      secondary: kMonoGrey,
      onSecondary: Colors.white,
      tertiary: kMonoGrey,
      onTertiary: Colors.white,
      surface: Colors.white,
      onSurface: kMonoInk,
      onSurfaceVariant: kMonoGrey,
      outline: kMonoGrey,
      outlineVariant: kMonoLine,
      primaryContainer: selectionColor,
      onPrimaryContainer: kMonoInk,
      tertiaryContainer: selectionColor,
      onTertiaryContainer: kMonoInk,
      surfaceTint: Colors.transparent,
      secondaryContainer: selectionColor,
      onSecondaryContainer: kMonoInk,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: kMonoInk,
      displayColor: kMonoInk,
    ),
    iconTheme: const IconThemeData(color: kMonoInk),
    cardTheme: CardThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: kMonoLine),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: kMonoGrey,
      textColor: kMonoInk,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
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
      errorMaxLines: 3,
      helperMaxLines: 2,
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: kMonoInk),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: kMonoInk),
    dividerTheme: const DividerThemeData(color: kMonoLine, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: kMonoInk,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kMonoLine),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: kMonoInk,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: kMonoInk,
      unselectedLabelColor: kMonoGrey,
      indicatorColor: kMonoInk,
      dividerColor: kMonoLine,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Colors.white : kMonoGrey,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? kMonoInk : kMonoSoft,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(kMonoLine),
    ),
    radioTheme: RadioThemeData(
      fillColor: const WidgetStatePropertyAll(kMonoInk),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kMonoInk,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 48),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kMonoInk,
        side: const BorderSide(color: kMonoLine),
        minimumSize: const Size(0, 44),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: kMonoInk,
        minimumSize: const Size(0, 44),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      indicatorColor: selectionColor,
      elevation: 0,
      height: 64,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? kMonoInk : kMonoGrey,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? kMonoInk : kMonoGrey,
        ),
      ),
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
      backgroundColor: selectionColor,
      side: const BorderSide(color: kMonoLine),
      labelStyle: const TextStyle(color: kMonoInk),
      deleteIconColor: kMonoGrey,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? selectionColor
              : Colors.white,
        ),
        foregroundColor: const WidgetStatePropertyAll(kMonoInk),
        side: const WidgetStatePropertyAll(BorderSide(color: kMonoLine)),
      ),
    ),
  );
}
