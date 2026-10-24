import 'package:flutter/material.dart';

import 'app_sidebar.dart';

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
      color: Colors.white,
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
