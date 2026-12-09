import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/mono_form_theme.dart';
import '../shell/mono_list_widgets.dart';
import 'f24_core.dart';

const double _cellSize = 76;
const double _gap = 8;
const double _panelPadding = 12;

/// パネルの枠線を含めた盤面の幅
const double _boardWidth =
    _cellSize * F24Core.size +
    _gap * (F24Core.size - 1) +
    _panelPadding * 2 +
    2;

/// 画面の短い辺がこれより小さければ、スマホサイズとして扱う
const double _phoneBreakpoint = 600;

/// 数ごとのマスの色
const Map<int, Color> _cellColors = {
  2: Color(0xFFCC1A12),
  4: Color(0xFFE8710A),
  8: Color(0xFFF2B705),
  16: Color(0xFF4E9A06),
  32: Color(0xFF00A383),
  64: Color(0xFF0891B2),
  128: Color(0xFF2563EB),
  256: Color(0xFF4F46E5),
  512: Color(0xFF7C3AED),
  1024: Color(0xFFC026D3),
  2048: Color(0xFFDB2777),
};

class F24View extends StatefulWidget {
  const F24View({super.key});

  @override
  State<F24View> createState() => _F24ViewState();
}

class _F24ViewState extends State<F24View> {
  final F24Core _core = F24Core();

  static final Map<LogicalKeyboardKey, F24Dir> _moveKeys = {
    LogicalKeyboardKey.arrowUp: F24Dir.up,
    LogicalKeyboardKey.arrowDown: F24Dir.down,
    LogicalKeyboardKey.arrowLeft: F24Dir.left,
    LogicalKeyboardKey.arrowRight: F24Dir.right,
  };

  /// 矢印キーと画面のボタンは、どちらもここを通して同じ動きにする
  void _move(F24Dir direction) {
    setState(() => _core.move(direction));
  }

  void _reset() {
    setState(_core.reset);
  }

  void _close() {
    Navigator.of(context).pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final direction = _moveKeys[event.logicalKey];
    if (direction != null) {
      if (event is KeyDownEvent) _move(direction);
      // 長押しの繰り返しも受け取り、フォーカス移動に使われないようにする
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      _reset();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // 横向きのスマホやタブレットのアプリでも操作できるよう、OSも見る
    final showPad =
        MediaQuery.sizeOf(context).shortestSide < _phoneBreakpoint ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;

    // 他の画面と同じモノトーンの見た目にする
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: '戻る (Esc)',
              icon: const Icon(Icons.arrow_back),
              onPressed: _close,
            ),
            title: const Text('2048'),
          ),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                // 小さい画面では全体を縮めて収める
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: _boardWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildHeader(),
                        const SizedBox(height: 12),
                        _buildBoard(),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 24,
                          child: Text(
                            _core.isOver ? 'GAME OVER' : '',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: kMonoInk,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (showPad)
                          _buildPad()
                        else
                          const Text(
                            '矢印キー: 移動　r: やり直し　Esc: 戻る',
                            style: TextStyle(fontSize: 13, color: kMonoGrey),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// スコアと「やり直し」ボタン
  Widget _buildHeader() {
    return Row(
      children: [
        Expanded(
          child: MonoPanel(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('スコア', style: kMonoColumnStyle),
                  Text(
                    '${_core.score}',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: kMonoInk,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: _reset,
          style: kMonoCompactOutlined,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('やり直し'),
        ),
      ],
    );
  }

  Widget _buildBoard() {
    return MonoPanel(
      child: Padding(
        // 枠線の1pxぶんを足す
        padding: const EdgeInsets.all(_panelPadding + 1),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var row = 0; row < F24Core.size; row++) ...[
              if (row > 0) const SizedBox(height: _gap),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var column = 0; column < F24Core.size; column++) ...[
                    if (column > 0) const SizedBox(width: _gap),
                    _buildCell(_core.valueAt(row, column)),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCell(int value) {
    return Container(
      width: _cellSize,
      height: _cellSize,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        // 2048 より大きい数は黒
        color: value == 0 ? kMonoSoft : _cellColors[value] ?? kMonoInk,
        borderRadius: BorderRadius.circular(10),
      ),
      // 桁が多いときは縮めて収める
      child: value == 0
          ? null
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$value',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
    );
  }

  /// 上下左右のボタン。キーボードの矢印と同じ並びにする
  Widget _buildPad() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildPadButton(F24Dir.up, Icons.keyboard_arrow_up, '上'),
        const SizedBox(height: _gap),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPadButton(F24Dir.left, Icons.keyboard_arrow_left, '左'),
            const SizedBox(width: _gap),
            _buildPadButton(F24Dir.down, Icons.keyboard_arrow_down, '下'),
            const SizedBox(width: _gap),
            _buildPadButton(F24Dir.right, Icons.keyboard_arrow_right, '右'),
          ],
        ),
      ],
    );
  }

  Widget _buildPadButton(F24Dir direction, IconData icon, String label) {
    return IconButton(
      onPressed: () => _move(direction),
      icon: Icon(icon, semanticLabel: label),
      iconSize: 36,
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: kMonoInk,
        side: const BorderSide(color: kMonoLine),
        minimumSize: const Size(80, 60),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
