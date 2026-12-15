import 'package:flutter/material.dart';

import 'app_sidebar.dart';

/// 狭い画面で外側の単一シェル（[AppBar] / [Drawer] / ボトムナビ）に
/// トップレベル画面が埋め込まれていることを子孫ウィジェットへ伝える。
///
/// [MobileShellHost.isEmbedded] が `true` の間は、トップレベル画面側の
/// 重複する [AppBar] やカスタム上部タイトルバーを省略し、二重・三重ヘッダーを防ぐ。
/// 一方で `Navigator.push` で開いた詳細・フォーム画面は外側のルートに積まれるため
/// 自動的に `false` になり、通常の戻るボタン付き [AppBar] が表示される。
class MobileShellHost extends InheritedWidget {
  const MobileShellHost({
    super.key,
    required this.embedded,
    required super.child,
  });

  final bool embedded;

  static bool isEmbedded(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MobileShellHost>()?.embedded ??
      false;

  @override
  bool updateShouldNotify(MobileShellHost oldWidget) =>
      embedded != oldWidget.embedded;
}

/// 画面の左に共通のサイドバーを常時表示する外枠。
///
/// [child]（各機能の画面）は、右側の専用の Navigator の中で開く。そのため、機能の画面の中から
/// 開く詳細画面・作成画面なども右側に出て、サイドバーは出たままになる。
///
/// 幅が [kSidebarWideBreakpoint] 未満の狭い画面では、サイドバーを出さず [child] をそのまま返す
/// （画面上部の戻るボタンで戻る）。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.sidebar, required this.child});

  /// 左に出すサイドバー
  final Widget sidebar;

  /// 右側に出す最初の画面
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < kSidebarWideBreakpoint) {
      return child;
    }
    // サイドバーの InkWell が必要とする Material を用意する
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: kSidebarWidth, child: sidebar),
          Expanded(
            child: Navigator(
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => child),
            ),
          ),
        ],
      ),
    );
  }
}
