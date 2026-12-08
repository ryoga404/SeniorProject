import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';

/// 一覧画面（学科・授業科目など）で共通に使うモノトーンの部品。
/// 配色は申請画面・ユーザー作成画面（[monoFormTheme]）と同じ。

/// これ以上の幅なら、一覧を表形式（列を横に並べる）で出す
const double kMonoWideBreakpoint = 640;

/// ツールバー用の小さめボタン。[monoFormTheme] のボタンは幅いっぱいなので、ここで上書きする
final ButtonStyle kMonoCompactFilled = FilledButton.styleFrom(
  minimumSize: const Size(0, 40),
  padding: const EdgeInsets.symmetric(horizontal: 16),
);

final ButtonStyle kMonoCompactOutlined = OutlinedButton.styleFrom(
  minimumSize: const Size(0, 40),
  padding: const EdgeInsets.symmetric(horizontal: 14),
);

/// 画面全体用のモノトーンテーマ。フォーム用のテーマに、背景と同じ色の上部バー（AppBar）を足す。
/// 画面ごとに Navigator で開く画面（アプリのテーマが当たってしまう画面）の一番外側に使う
ThemeData monoScreenTheme(ThemeData base) {
  final mono = monoFormTheme(base);
  final dialogs = monoDialogTheme(base);
  return mono.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: kMonoBackground,
      foregroundColor: kMonoInk,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: mono.textTheme.titleLarge?.copyWith(
        color: kMonoInk,
        fontWeight: FontWeight.w700,
      ),
    ),
    canvasColor: dialogs.canvasColor,
    hoverColor: dialogs.hoverColor,
    highlightColor: dialogs.highlightColor,
    dialogTheme: dialogs.dialogTheme,
  );
}

/// ダイアログ用のモノトーンテーマ。フォーム用のテーマに、白い角丸のダイアログと
/// 幅いっぱいにならないボタンを足す
ThemeData monoDialogTheme(ThemeData base) {
  final mono = monoFormTheme(base);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  return mono.copyWith(
    // ドロップダウンやメニューの背景が薄紫にならないよう、白にそろえる
    canvasColor: Colors.white,
    hoverColor: kMonoSoft,
    highlightColor: kMonoSoft,
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: kMonoLine),
      ),
      titleTextStyle: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: kMonoInk,
      ),
      contentTextStyle: const TextStyle(
        fontSize: 14,
        height: 1.5,
        color: kMonoInk,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kMonoInk,
        foregroundColor: Colors.white,
        minimumSize: const Size(96, 44),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kMonoInk,
        side: const BorderSide(color: kMonoLine),
        minimumSize: const Size(96, 44),
        shape: shape,
      ),
    ),
  );
}

/// モノトーンのダイアログを出す
Future<T?> showMonoDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showDialog<T>(
    context: context,
    builder: (dialogContext) => Theme(
      data: monoDialogTheme(Theme.of(dialogContext)),
      child: Builder(builder: builder),
    ),
  );
}

/// 白地・細い枠線の角丸パネル。中の行を押したときに波紋が出るよう Material にしてある
class MonoPanel extends StatelessWidget {
  const MonoPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kMonoLine),
      ),
      child: child,
    );
  }
}

/// 表の見出し行の文字
const TextStyle kMonoColumnStyle = TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  color: kMonoGrey,
);

/// 表の見出し行。幅が狭いときは何も出さない
class MonoColumnHeader extends StatelessWidget {
  const MonoColumnHeader({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < kMonoWideBreakpoint) {
          return const SizedBox.shrink();
        }
        return Container(
          color: kMonoSoft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: children),
        );
      },
    );
  }
}

/// 一覧が空・読み込み中・失敗のときのひとこと
class MonoMessage extends StatelessWidget {
  const MonoMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: kMonoGrey, height: 1.6),
        ),
      ),
    );
  }
}

/// ダイアログ内の「項目名　値」の1行
class MonoInfoRow extends StatelessWidget {
  const MonoInfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: kMonoGrey),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}
