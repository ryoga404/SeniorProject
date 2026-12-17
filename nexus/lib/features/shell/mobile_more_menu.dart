import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';

/// テスト用のキー
const Key kMobileMoreMenuKey = ValueKey('mobile_more_menu');
const Key kMobileMoreMenuScrimKey = ValueKey('mobile_more_menu_scrim');

/// 「その他」メニューに並べる1項目。アイコンと、その下に小さく名前を出す
class MoreMenuItem {
  const MoreMenuItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
    this.itemKey,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// いま開いている画面の項目か（アイコン背景に枠を付ける）
  final bool selected;
  final Key? itemKey;
}

/// 「その他機能」「設定」などの見出しと、その項目のまとまり
class MoreMenuSection {
  const MoreMenuSection({required this.title, required this.items});

  final String title;
  final List<MoreMenuItem> items;
}

/// スマホの下部メニュー「その他」から出す、下から上に開くメニュー（Teams のアプリ一覧のような形）。
///
/// 下部のナビゲーションバーの上端を下辺として、画面全体の 50% の高さで開く。
/// つまみ・メニュー内を上下にドラッグすると広げたり戻したりでき、メニューの中身は
/// その領域の中でスクロールする。背景（暗い部分）をタップすると閉じる。
/// 「その他」をもう一度押して閉じるのは、呼び出し側が [open] を切り替える。
///
/// 画面の本体（ナビゲーションバーの上の領域）に重ねて使う（`Positioned.fill` で包む）。
class MobileMoreMenu extends StatefulWidget {
  const MobileMoreMenu({
    super.key,
    required this.open,
    required this.onClose,
    required this.sections,
    this.header,
  });

  final bool open;
  final VoidCallback onClose;
  final List<MoreMenuSection> sections;

  /// メニュー上部に出すもの（アカウント名など）
  final Widget? header;

  @override
  State<MobileMoreMenu> createState() => _MobileMoreMenuState();
}

class _MobileMoreMenuState extends State<MobileMoreMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _animation = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  /// 開くたびに増やす。メニューの高さを、開くたびに既定（50%）に戻すために使う
  int _session = 0;

  @override
  void initState() {
    super.initState();
    if (widget.open) _controller.value = 1;
  }

  @override
  void didUpdateWidget(MobileMoreMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    if (widget.open) {
      _session++;
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        // 閉じている間は何も置かない（背後の画面の操作を邪魔しない）
        if (_controller.isDismissed) return const SizedBox.shrink();
        final t = _animation.value;
        return LayoutBuilder(
          builder: (context, constraints) {
            final bodyHeight = constraints.maxHeight;
            final screenHeight = MediaQuery.sizeOf(context).height;
            // 既定の高さは「画面全体の 50%」。この領域（上部バーとナビゲーションバーの間）に対する割合に直す
            final initial = bodyHeight <= 0
                ? 1.0
                : (screenHeight * 0.5 / bodyHeight).clamp(0.2, 1.0).toDouble();
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: kMobileMoreMenuScrimKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onClose,
                    child: ColoredBox(
                      color: Color.fromRGBO(0, 0, 0, 0.35 * t),
                    ),
                  ),
                  FractionalTranslation(
                    translation: Offset(0, 1 - t),
                    child: DraggableScrollableSheet(
                      key: ValueKey(_session),
                      initialChildSize: initial,
                      minChildSize: initial,
                      maxChildSize: 1.0,
                      snap: true,
                      builder: (context, scrollController) => Material(
                        key: kMobileMoreMenuKey,
                        color: MonoPalette.of(context).surface,
                        elevation: 8,
                        shadowColor: Colors.black,
                        surfaceTintColor: Colors.transparent,
                        clipBehavior: Clip.antiAlias,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                        child: CustomScrollView(
                          controller: scrollController,
                          slivers: _slivers(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  List<Widget> _slivers() {
    final slivers = <Widget>[
      const SliverToBoxAdapter(child: _Handle()),
      if (widget.header != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: widget.header,
          ),
        ),
    ];
    for (final section in widget.sections) {
      if (section.items.isEmpty) continue;
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              section.title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: MonoPalette.of(context).grey,
              ),
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              // 文字を大きくした分だけ、名前（2行まで）が入るように高くする
              mainAxisExtent:
                  112 +
                  (MediaQuery.textScalerOf(context).scale(11) - 11).clamp(
                        0.0,
                        double.infinity,
                      ) *
                      3,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _MoreTile(item: section.items[index]),
              childCount: section.items.length,
            ),
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));
    return slivers;
  }
}

/// 上部の小さなつまみ（ここをドラッグして広げる・戻すことを示す）
class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: MonoPalette.of(context).line,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({required this.item});

  final MoreMenuItem item;

  @override
  Widget build(BuildContext context) {
    final selected = item.selected;
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final selectionColor = colors.secondaryContainer;
    final iconColor = p.isDark ? colors.onSecondaryContainer : p.ink;
    return KeyedSubtree(
      key: item.itemKey,
      child: Semantics(
        button: true,
        selected: selected,
        label: item.label,
        excludeSemantics: true,
        onTap: item.onTap,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: item.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: selectionColor,
                    borderRadius: BorderRadius.circular(16),
                    border: selected
                        ? Border.all(color: iconColor, width: 1.5)
                        : null,
                  ),
                  child: Icon(item.icon, size: 26, color: iconColor),
                ),
                const SizedBox(height: 8),
                Text(
                  item.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: p.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
