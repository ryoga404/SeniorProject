import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import 'app_sidebar.dart';

/// テスト用のキー
const Key kResizableSidebarHandleKey = ValueKey('resizable_sidebar_handle');
const Key kResizableSidebarCollapsedKey =
    ValueKey('resizable_sidebar_collapsed');

/// ここまで幅を狭めると、サイドバーを非表示にする
const double kSidebarCollapseThreshold = 72;

/// 非表示のときに左端に残す帯の幅（ここをつまんで開き直す）
const double kSidebarCollapsedStripWidth = 10;

/// 右端の境界線（ドラッグできる部分）の見た目上の幅
const double kSidebarHandleWidth = 6;

/// サイドバーの幅をドラッグで変えられるようにする入れ物。
///
/// 右端の境界線をドラッグすると幅が変わる。[kSidebarCollapseThreshold] を下回るまで
/// 左へ狭めるとサイドバーは非表示になり、左端に細い帯だけが残る
/// （帯をドラッグするか、押すと既定幅で開き直す）。右へは [maxWidth] まで広げられる。
/// 既定幅は [initialWidth]（指定しなければ [kSidebarWidth]、今までの見た目と同じ）。
///
/// 幅・開閉の状態はこのウィジェットの中だけで持つ（アプリを開き直すと既定幅に戻る）。
class ResizableSidebar extends StatefulWidget {
  const ResizableSidebar({
    super.key,
    required this.child,
    this.initialWidth = kSidebarWidth,
    this.maxWidth = 420,
  });

  /// サイドバーの中身（[AppSidebar] など）
  final Widget child;

  /// 開いたときの既定の幅
  final double initialWidth;

  /// 右方向に広げられる最大の幅。[initialWidth] より小さければ [initialWidth] を使う
  final double maxWidth;

  @override
  State<ResizableSidebar> createState() => _ResizableSidebarState();
}

class _ResizableSidebarState extends State<ResizableSidebar> {
  late double _width = widget.initialWidth;
  bool _collapsed = false;

  double get _maxWidth =>
      widget.maxWidth < widget.initialWidth ? widget.initialWidth : widget.maxWidth;

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() {
      final next = (_collapsed ? 0 : _width) + details.delta.dx;
      if (next <= kSidebarCollapseThreshold) {
        _collapsed = true;
        // 次に開いたときに極端に狭い状態から始まらないよう、幅は既定値に戻しておく
        _width = widget.initialWidth;
      } else {
        _collapsed = false;
        _width = next.clamp(kSidebarCollapseThreshold, _maxWidth);
      }
    });
  }

  /// 非表示の帯をタップしたときは、既定幅でぱっと開く
  void _expand() => setState(() {
        _collapsed = false;
        _width = widget.initialWidth;
      });

  @override
  Widget build(BuildContext context) {
    if (_collapsed) {
      return _SidebarHandle(
        key: kResizableSidebarCollapsedKey,
        width: kSidebarCollapsedStripWidth,
        collapsed: true,
        onDragUpdate: _onDragUpdate,
        onTap: _expand,
      );
    }
    return SizedBox(
      width: _width,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: kSidebarHandleWidth,
            child: _SidebarHandle(
              key: kResizableSidebarHandleKey,
              width: kSidebarHandleWidth,
              collapsed: false,
              onDragUpdate: _onDragUpdate,
            ),
          ),
        ],
      ),
    );
  }
}

/// サイドバーの右端の境界線。ドラッグで幅を変える。非表示のときは、つまんで開けることが
/// わかるよう、縦のつまみ（点3つ）を出す
class _SidebarHandle extends StatelessWidget {
  const _SidebarHandle({
    super.key,
    required this.width,
    required this.collapsed,
    required this.onDragUpdate,
    this.onTap,
  });

  final double width;
  final bool collapsed;
  final void Function(DragUpdateDetails details) onDragUpdate;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: onDragUpdate,
        onTap: onTap,
        child: Container(
          width: width,
          // 開いているときは左メニューと同じ面色にして、背景色の帯が隙間に見えないようにする。
          color: collapsed ? p.soft : p.surface,
          alignment: Alignment.center,
          child: collapsed
              ? Icon(Icons.drag_indicator, size: 14, color: p.grey)
              : null,
        ),
      ),
    );
  }
}
