import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';

/// 一覧画面（学科・授業科目など）で共通に使うモノトーンの部品。
/// 配色は申請画面・ユーザー作成画面（[monoFormTheme]）と同じ。

/// これ以上の幅なら、一覧を表形式（列を横に並べる）で出す
const double kMonoWideBreakpoint = 640;

/// スマホ幅（コンパクト画面）の境界。これ未満ではダイアログの余白を詰めたり、
/// フォーム系モーダルをフルスクリーン化する
const double kMonoCompactBreakpoint = 600;

/// 現在の画面幅がスマホ等のコンパクト幅か
bool isCompactViewport(BuildContext context) =>
    MediaQuery.sizeOf(context).width < kMonoCompactBreakpoint;

/// ツールバー用の小さめボタン。[monoFormTheme] のボタンは幅いっぱいなので、ここで上書きする
final ButtonStyle kMonoCompactFilled = FilledButton.styleFrom(
  minimumSize: const Size(0, 44),
  padding: const EdgeInsets.symmetric(horizontal: 16),
);

final ButtonStyle kMonoCompactOutlined = OutlinedButton.styleFrom(
  minimumSize: const Size(0, 44),
  padding: const EdgeInsets.symmetric(horizontal: 14),
);

/// 画面全体用のモノトーンテーマ。フォーム用のテーマに、背景と同じ色の上部バー（AppBar）を足す。
/// 画面ごとに Navigator で開く画面（アプリのテーマが当たってしまう画面）の一番外側に使う
ThemeData monoScreenTheme(ThemeData base) {
  final mono = monoFormTheme(base);
  final dialogs = monoDialogTheme(base);
  final dark = base.brightness == Brightness.dark;
  final surface = base.colorScheme.surface;
  final onSurface = base.colorScheme.onSurface;
  return mono.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? surface : kMonoBackground,
      foregroundColor: dark ? onSurface : kMonoInk,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: mono.textTheme.titleLarge?.copyWith(
        color: dark ? onSurface : kMonoInk,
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
  final dark = base.brightness == Brightness.dark;
  final surface = dark ? base.colorScheme.surfaceContainerHigh : Colors.white;
  final foreground = dark ? base.colorScheme.onSurface : kMonoInk;
  final outline = dark ? base.colorScheme.outlineVariant : kMonoLine;
  final hover = dark ? base.colorScheme.surfaceContainerHighest : kMonoSoft;
  return mono.copyWith(
    canvasColor: surface,
    hoverColor: hover,
    highlightColor: hover,
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: outline),
      ),
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: foreground,
      ),
      contentTextStyle: TextStyle(
        fontSize: 14,
        height: 1.5,
        color: foreground,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dark ? base.colorScheme.primary : kMonoInk,
        foregroundColor: dark ? base.colorScheme.onPrimary : Colors.white,
        minimumSize: const Size(96, 44),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: foreground,
        side: BorderSide(color: outline),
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

/// スマホ幅（`< 600px`）ではフルスクリーンモーダル、広い画面では従来の角丸ダイアログで開く
/// モノトーンの汎用フレーム。キーボード展開時でもフォームや検索一覧が溢れない。
class ResponsiveMonoDialog extends StatelessWidget {
  const ResponsiveMonoDialog({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.desktopWidth = 440,
    this.desktopMaxHeight,
    this.scrollable = false,
    this.closeTooltip = '閉じる',
    this.onClose,
  });

  final Widget title;
  final Widget body;
  final List<Widget> actions;
  final double desktopWidth;
  final double? desktopMaxHeight;
  final bool scrollable;
  final String closeTooltip;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final compact = isCompactViewport(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? Theme.of(context).colorScheme.surface : Colors.white;
    final background = dark ? Theme.of(context).colorScheme.surface : kMonoBackground;
    final foreground = dark ? Theme.of(context).colorScheme.onSurface : kMonoInk;
    final outline = dark ? Theme.of(context).colorScheme.outlineVariant : kMonoLine;
    if (compact) {
      return Dialog.fullscreen(
        backgroundColor: background,
        child: Scaffold(
          backgroundColor: background,
          appBar: AppBar(
            backgroundColor: surface,
            foregroundColor: foreground,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.close),
              tooltip: closeTooltip,
              onPressed: onClose ?? () => Navigator.of(context).pop(),
            ),
            title: title,
            bottom: PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(height: 1, color: outline),
            ),
          ),
          body: scrollable
              ? SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(16),
                  child: body,
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: body,
                ),
          bottomNavigationBar: actions.isEmpty
              ? null
              : Material(
                  color: surface,
                  child: SafeArea(
                    top: false,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: outline)),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ),
                  ),
                ),
        ),
      );
    }

    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxH = desktopMaxHeight ?? screenHeight * 0.75;
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopWidth,
        maxHeight: maxH,
      ),
      child: SizedBox(
        width: desktopWidth,
        child: scrollable ? SingleChildScrollView(child: body) : body,
      ),
    );
    return AlertDialog(
      title: title,
      content: content,
      actions: actions,
    );
  }
}

/// 白地・細い枠線の角丸パネル。中の行を押したときに波紋が出るよう Material にしてある
class MonoPanel extends StatelessWidget {
  const MonoPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? Theme.of(context).colorScheme.surfaceContainerHigh : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: dark ? Theme.of(context).colorScheme.outlineVariant : kMonoLine,
        ),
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
