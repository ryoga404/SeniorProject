import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';

/// サイドバーの背景（白）。申請画面などと同じモノトーン
const Color kSidebarColor = Colors.white;

/// この幅以上ならサイドバーを常時表示し、未満ならドロワー（または非表示）にする
const double kSidebarWideBreakpoint = 700;

/// 常時表示するサイドバーの幅
const double kSidebarWidth = 224;

/// ホーム・時間割など、複数の画面で共通の左サイドバー。
///
/// 上側の項目は [children]（[SidebarItem] など）で渡し、下部にはアカウント名を出す。
/// 項目が多いときは上側だけがスクロールし、アカウント名は下に固定される。
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.children,
    required this.accountName,
    this.accountRole,
    this.accountInstitution,
    this.accountAvatar,
    this.onAccountTap,
    this.accountMenu = const [],
    this.inDrawer = false,
  });

  final List<Widget> children;

  /// アカウント名をタップしたときに出すメニュー。空でなければ [onAccountTap] より優先する
  final List<SidebarMenuAction> accountMenu;

  /// 下部に表示するアカウント名
  final String accountName;

  /// アカウント名の下に小さく出すロール名。省略すると出さない
  final String? accountRole;

  /// 学校・組織名。ロール名の下に小さく表示する。
  final String? accountInstitution;

  /// アカウント名の左に出すアイコン。省略すると既定の人型アイコン
  final Widget? accountAvatar;

  /// アカウント名をタップしたときの動作。省略すると何も起きない
  final VoidCallback? onAccountTap;

  /// ドロワー内で表示しているか。`true` のときはメニューを右にはみ出させず上方向に開く
  final bool inDrawer;

  Widget _accountTile(BuildContext context, {required Widget child}) {
    final colors = Theme.of(context).colorScheme;
    if (accountMenu.isEmpty) {
      return InkWell(onTap: onAccountTap, child: child);
    }
    // 広い画面ではサイドバーの右横に、ドロワー内では画面外に見切れないよう真上に出す
    return LayoutBuilder(
      builder: (context, constraints) => PopupMenuButton<SidebarMenuAction>(
        tooltip: '',
        position: PopupMenuPosition.over,
        offset: inDrawer
            ? Offset(12, -(accountMenu.length * 48.0 + 16))
            : Offset(constraints.maxWidth + 4, 0),
        padding: EdgeInsets.zero,
        elevation: 4,
        color: MonoPalette.of(context).isDark
            ? MonoPalette.of(context).elevated
            : colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.outlineVariant),
        ),
        constraints: const BoxConstraints(minWidth: 180),
        onSelected: (action) => action.onTap(),
        itemBuilder: (_) => [
          for (final action in accountMenu)
            PopupMenuItem<SidebarMenuAction>(
              key: action.key,
              value: action,
              height: 48,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(action.icon, size: 18, color: colors.onSurface),
                  const SizedBox(width: 12),
                  Text(
                    action.label,
                    style: TextStyle(fontSize: 14, color: colors.onSurface),
                  ),
                ],
              ),
            ),
        ],
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(right: BorderSide(color: p.line)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 20, bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: children,
                ),
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            _accountTile(
              context,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                child: Row(
                  children: [
                    accountAvatar ??
                        Icon(
                          Icons.account_circle,
                          size: 36,
                          color: colors.onSurfaceVariant,
                        ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            accountName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                          if (accountRole != null)
                            Text(
                              accountRole!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          if (accountInstitution != null)
                            Text(
                              accountInstitution!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    // メニューが開くことを示す
                    if (accountMenu.isNotEmpty)
                      Icon(
                        inDrawer ? Icons.expand_less : Icons.chevron_right,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// アカウント名のメニューの1項目
class SidebarMenuAction {
  const SidebarMenuAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Key? key;
}

/// サイドバーの1項目
class SidebarItem extends StatelessWidget {
  const SidebarItem({
    super.key,
    required this.label,
    this.onTap,
    this.selected = false,
    this.badge = 0,
    this.compact = false,
  });

  final String label;

  /// タップしたときの動作。省略すると表示だけで何も起きない
  final VoidCallback? onTap;

  /// 今開いている画面か（背景を少し濃くして示す）
  final bool selected;

  /// 件数バッジ。0 なら出さない
  final int badge;

  /// 「その他機能」の下に並べる、小さめ・字下げの項目にする
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 今開いている項目は、設定中のテーマカラーの背景と太めの文字で示す
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
      child: Material(
        color: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: Theme.of(context).colorScheme.secondaryContainer
              .withValues(alpha: MonoPalette.of(context).isDark ? 0.55 : 0.7),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 28 : 12,
                compact ? 10 : 11,
                12,
                compact ? 10 : 11,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? colors.onSecondaryContainer
                            : !compact
                                ? colors.onSurface
                                : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (badge > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.onSurface,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$badge',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: colors.surface,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// サイドバーのアコーディオン（開閉できる項目のまとまり）。
///
/// 見出し（[label]）を押すと [children] が開閉する。[initiallyExpanded] が true なら最初から開く。
///
/// 開閉の状態は、ふつうはこのウィジェットが持つ。[expanded] を渡すと、開閉の状態は呼び出し側が持ち、
/// 見出しを押すと [onExpandedChanged] に開くかどうかが渡る（複数のアコーディオンを
/// どれか1つだけ開くようにするときに使う）。
class SidebarAccordion extends StatefulWidget {
  const SidebarAccordion({
    super.key,
    required this.label,
    required this.children,
    this.initiallyExpanded = false,
    this.expanded,
    this.onExpandedChanged,
    this.headerKey,
  });

  final String label;
  final List<Widget> children;
  final bool initiallyExpanded;

  /// 渡すと、開閉の状態をこの値にする（呼び出し側が管理する）。省略するとこのウィジェット自身が管理する
  final bool? expanded;

  /// 見出しを押したときに、この状態にしてほしい（開くなら true）という値で呼ばれる
  final ValueChanged<bool>? onExpandedChanged;

  /// 見出しの行に付けるキー（テストで見出しを押すとき用）
  final Key? headerKey;

  @override
  State<SidebarAccordion> createState() => _SidebarAccordionState();
}

class _SidebarAccordionState extends State<SidebarAccordion> {
  late bool _expandedState = widget.initiallyExpanded;

  bool get _expanded => widget.expanded ?? _expandedState;

  void _toggle() {
    final next = !_expanded;
    if (widget.expanded == null) {
      setState(() => _expandedState = next);
    }
    widget.onExpandedChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
          child: InkWell(
            key: widget.headerKey,
            onTap: _toggle,
            borderRadius: BorderRadius.circular(8),
            hoverColor: colors.surfaceContainerHighest,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topLeft,
          child: _expanded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: widget.children,
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// 「その他機能」の下に出す、縦に並んだ4つの点（機能が入るまでの目印）
class SidebarDots extends StatelessWidget {
  const SidebarDots({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(left: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < 4; i++)
            Text('•', style: TextStyle(fontSize: 14, color: color)),
        ],
      ),
    );
  }
}
