import 'package:flutter/material.dart';

// モノトーン配色（白・黒・グレー階調）。申請画面と同じ値にそろえている
const Color kMonoInk = Color(0xFF111111);
const Color kMonoGrey = Color(0xFF6B6B6B);
const Color kMonoLine = Color(0xFFDADADA);
const Color kMonoSoft = Color(0xFFF0F0F0);
const Color kMonoBackground = Color(0xFFF7F7F7);

// ダークモード用のニュートラルなチャコール階調（紫みを除いた落ち着いたモノトーン）
const Color kDarkMonoInk = Color(0xFFF2F4F7);
const Color kDarkMonoGrey = Color(0xFF9CA3AF);
const Color kDarkMonoLine = Color(0xFF2E323A);
const Color kDarkMonoSoft = Color(0xFF24272D);
const Color kDarkMonoElevated = Color(0xFF2C3038);
const Color kDarkMonoSurface = Color(0xFF1A1C20);
const Color kDarkMonoBackground = Color(0xFF111214);

/// ライト／ダークの両方で一貫したモノトーン配色を返すパレット。
///
/// 画面側で `Colors.white` や `kMonoInk` を直接書く代わりに
/// `final p = MonoPalette.of(context);` を使うことで、ライトモードの見た目を
/// 変えずにダークモードへ自然に追従させる。
class MonoPalette {
  const MonoPalette._({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.soft,
    required this.elevated,
    required this.line,
    required this.grey,
    required this.ink,
    required this.onInk,
  });

  final bool isDark;

  /// 画面全体の背景（ライト: `#F7F7F7` / ダーク: `#111214`）
  final Color bg;

  /// カード・パネル・サイドバー・ダイアログの面（ライト: 白 / ダーク: `#1A1C20`）
  final Color surface;

  /// 見出し帯・チップ・アイコン背景などの薄い面（ライト: `#F0F0F0` / ダーク: `#24272D`）
  final Color soft;

  /// ホバー・ドロップダウン・強調面（ライト: `#E8E8E8` / ダーク: `#2C3038`）
  final Color elevated;

  /// 枠線・区切り線（ライト: `#DADADA` / ダーク: `#2E323A`）
  final Color line;

  /// 補足文字・補助アイコン（ライト: `#6B6B6B` / ダーク: `#9CA3AF`）
  final Color grey;

  /// 本文・見出し・主要アイコン・塗りつぶしボタン地（ライト: `#111111` / ダーク: `#F2F4F7`）
  final Color ink;

  /// [ink] の上に載せる文字・アイコン（ライト: 白 / ダーク: `#111214`）
  final Color onInk;

  static const MonoPalette light = MonoPalette._(
    isDark: false,
    bg: kMonoBackground,
    surface: Colors.white,
    soft: kMonoSoft,
    elevated: Color(0xFFE8E8E8),
    line: kMonoLine,
    grey: kMonoGrey,
    ink: kMonoInk,
    onInk: Colors.white,
  );

  static const MonoPalette dark = MonoPalette._(
    isDark: true,
    bg: kDarkMonoBackground,
    surface: kDarkMonoSurface,
    soft: kDarkMonoSoft,
    elevated: kDarkMonoElevated,
    line: kDarkMonoLine,
    grey: kDarkMonoGrey,
    ink: kDarkMonoInk,
    onInk: kDarkMonoBackground,
  );

  static MonoPalette of(BuildContext context) =>
      fromBrightness(Theme.of(context).brightness);

  static MonoPalette fromBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// 入力フォーム用のテーマ。文字や操作色はモノトーンにし、選択背景には設定色を使う。
///
/// 入力チェックのエラー表示だけは、見落とさないよう標準の赤のままにしている
ThemeData monoFormTheme(ThemeData base) {
  final p = MonoPalette.fromBrightness(base.brightness);

  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color, width: width),
      );

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final selectionColor = base.colorScheme.secondaryContainer;
  final onSelectionColor = p.isDark
      ? base.colorScheme.onSecondaryContainer
      : kMonoInk;

  return base.copyWith(
    scaffoldBackgroundColor: p.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: p.ink,
      onPrimary: p.onInk,
      secondary: p.grey,
      onSecondary: p.onInk,
      tertiary: p.grey,
      onTertiary: p.onInk,
      surface: p.surface,
      surfaceContainerLowest: p.isDark ? const Color(0xFF0C0D0F) : Colors.white,
      surfaceContainerLow: p.isDark ? const Color(0xFF15171B) : p.bg,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.isDark ? p.surface : p.soft,
      surfaceContainerHighest: p.soft,
      onSurface: p.ink,
      onSurfaceVariant: p.grey,
      outline: p.grey,
      outlineVariant: p.line,
      primaryContainer: selectionColor,
      onPrimaryContainer: onSelectionColor,
      tertiaryContainer: selectionColor,
      onTertiaryContainer: onSelectionColor,
      surfaceTint: Colors.transparent,
      secondaryContainer: selectionColor,
      onSecondaryContainer: onSelectionColor,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: p.ink,
      displayColor: p.ink,
    ),
    iconTheme: IconThemeData(color: p.ink),
    cardTheme: CardThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.line),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.grey,
      textColor: p.ink,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.isDark ? p.soft : p.surface,
      border: border(p.line),
      enabledBorder: border(p.line),
      focusedBorder: border(p.ink, 1.5),
      labelStyle: TextStyle(color: p.grey),
      floatingLabelStyle: TextStyle(color: p.ink),
      helperStyle: TextStyle(color: p.grey),
      hintStyle: TextStyle(color: p.grey),
      prefixStyle: TextStyle(color: p.ink),
      errorMaxLines: 3,
      helperMaxLines: 2,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.ink,
      selectionColor: selectionColor,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.ink),
    dividerTheme: DividerThemeData(color: p.line, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.isDark ? p.elevated : kMonoInk,
      contentTextStyle: TextStyle(color: p.isDark ? p.ink : Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: p.isDark ? BorderSide(color: p.line) : BorderSide.none,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.isDark ? p.elevated : p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.line),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.ink,
      foregroundColor: p.onInk,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.ink,
      unselectedLabelColor: p.grey,
      indicatorColor: p.ink,
      dividerColor: p.line,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.onInk : p.grey,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.ink : p.soft,
      ),
      trackOutlineColor: WidgetStatePropertyAll(p.line),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStatePropertyAll(p.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.ink,
        foregroundColor: p.onInk,
        minimumSize: const Size(0, 48),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
        minimumSize: const Size(0, 44),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(0, 44),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: selectionColor,
      elevation: 0,
      height: 64,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? onSelectionColor
              : p.grey,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? p.ink : p.grey,
        ),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.ink : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(p.onInk),
      side: BorderSide(color: p.grey, width: 1.5),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: p.isDark ? p.soft : selectionColor,
      selectedColor: selectionColor,
      side: BorderSide(color: p.line),
      labelStyle: (base.chipTheme.labelStyle ?? base.textTheme.labelLarge)
          ?.copyWith(color: p.ink),
      secondaryLabelStyle:
          (base.chipTheme.secondaryLabelStyle ?? base.textTheme.labelLarge)
              ?.copyWith(color: onSelectionColor),
      checkmarkColor: onSelectionColor,
      deleteIconColor: p.grey,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? selectionColor
              : p.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? onSelectionColor
              : p.ink,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: p.line)),
      ),
    ),
  );
}
