import 'package:flutter/material.dart';

import 'display_settings.dart';

/// 画面のどこからでも「軽量モードか」を調べられるようにする入れ物。
///
/// アプリの一番上（MaterialApp の builder）に置く。置かれていない場所（テストなど）では
/// 通常表示として扱うので、既存の画面はそのまま動く。
/// 設定が変わると、これを参照している画面だけが作り直される。
class DisplayScope extends InheritedNotifier<DisplaySettings> {
  const DisplayScope({
    super.key,
    required DisplaySettings settings,
    required Widget child,
  }) : super(notifier: settings, child: child);

  /// 表示設定。[DisplayScope] が無ければ null
  static DisplaySettings? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DisplayScope>()?.notifier;

  /// 軽量モードか。[DisplayScope] が無ければ false（通常表示）
  static bool isLite(BuildContext context) =>
      maybeOf(context)?.liteMode ?? false;
}

/// 軽量モードかを `context.isLite` で調べる。[DisplayScope] が無ければ false（通常表示）。
extension LiteModeContext on BuildContext {
  bool get isLite => DisplayScope.isLite(this);
}

/// アニメーションの長さ。軽量モードでは 0（演出なしで切り替わる）
Duration liteDuration(BuildContext context, Duration normal) =>
    context.isLite ? Duration.zero : normal;

/// 飾りのアイコン。軽量モードでは null（アイコンなし）、通常は [Icon]。
///
/// ボタンの `icon:` や ListTile の `leading:` のように、null を渡せる場所で使う。
/// 押して操作するだけのアイコン（IconButton）は、軽量モードでも残すので使わない。
Widget? liteIcon(
  BuildContext context,
  IconData icon, {
  double? size,
  Color? color,
}) =>
    context.isLite ? null : Icon(icon, size: size, color: color);

/// アプリのテーマ。[lite] が true のときは、動きと装飾を減らした軽量版にする。
///
/// 軽量版でなくすもの（すべての画面に効く）:
/// - タップの波紋（スプラッシュ）
/// - 画面遷移のアニメーション
/// - 影・浮き上がり（カード・ダイアログ・ボタン・タブなど）
ThemeData buildAppTheme({required bool lite}) {
  final base = ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true);
  if (!lite) return base;
  return base.copyWith(
    splashFactory: NoSplash.splashFactory,
    shadowColor: Colors.transparent,
    cardTheme: const CardThemeData(elevation: 0),
    dialogTheme: const DialogThemeData(elevation: 0),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
    ),
    chipTheme: const ChipThemeData(elevation: 0, pressElevation: 0),
    bottomSheetTheme: const BottomSheetThemeData(elevation: 0),
    snackBarTheme: const SnackBarThemeData(elevation: 0),
    popupMenuTheme: const PopupMenuThemeData(elevation: 0),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(elevation: WidgetStateProperty.all(0)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _NoTransitionsBuilder(),
        TargetPlatform.iOS: _NoTransitionsBuilder(),
        TargetPlatform.fuchsia: _NoTransitionsBuilder(),
        TargetPlatform.linux: _NoTransitionsBuilder(),
        TargetPlatform.macOS: _NoTransitionsBuilder(),
        TargetPlatform.windows: _NoTransitionsBuilder(),
      },
    ),
  );
}

/// 画面遷移の演出をつけず、新しい画面をそのまま出す。
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child;
}

/// スクロールの端で出る演出（光る・伸びる・跳ね返る）をなくす。
class LiteScrollBehavior extends MaterialScrollBehavior {
  const LiteScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) =>
      child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}
