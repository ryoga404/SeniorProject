import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'f24_core.dart';

/// ログイン画面でこの文字を入力すると、ゲーム画面に移る
const String kGame2048SecretWord = 'player';

const Color _background = Color(0xFF300A24);
const Color _boardColor = Color(0xFF858585);
const double _tileSize = 84;

/// 画面の短い辺がこれより小さければ、スマホサイズとして扱う
const double _phoneBreakpoint = 600;

/// 数ごとのタイルの色
const Map<int, Color> _tileColors = {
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

/// 2048 より大きいタイルの色
const Color _overflowColor = Color(0xFF111111);

/// 隠しゲーム 2048。矢印キーか上下左右ボタンで動かし、Esc か「戻る」で前の画面に戻る。
class Game2048Screen extends StatefulWidget {
  const Game2048Screen({super.key});

  @override
  State<Game2048Screen> createState() => _Game2048ScreenState();
}

class _Game2048ScreenState extends State<Game2048Screen> {
  final Game2048Board _board = Game2048Board();

  static final Map<LogicalKeyboardKey, MoveDirection> _moveKeys = {
    LogicalKeyboardKey.arrowUp: MoveDirection.up,
    LogicalKeyboardKey.arrowDown: MoveDirection.down,
    LogicalKeyboardKey.arrowLeft: MoveDirection.left,
    LogicalKeyboardKey.arrowRight: MoveDirection.right,
  };

  /// 矢印キーと画面のボタンは、どちらもここを通して同じ動きにする
  void _move(MoveDirection direction) {
    setState(() => _board.move(direction));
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
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      setState(_board.reset);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    const textStyle = TextStyle(
      color: Colors.white,
      fontSize: 20,
      fontFamily: 'monospace',
    );
    const boardWidth = _tileSize * Game2048Board.size;
    // 横向きのスマホやタブレットのアプリでも操作できるよう、OSも見る
    final showPad =
        MediaQuery.sizeOf(context).shortestSide < _phoneBreakpoint ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;

    return Scaffold(
      backgroundColor: _background,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              // 小さい画面では全体を縮めて収める
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: DefaultTextStyle(
                  style: textStyle,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: boardWidth,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('2048'),
                            Text('${_board.score} pts'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      _buildBoard(),
                      const SizedBox(height: 16),
                      Text(
                        _board.isGameOver ? 'GAME OVER' : ' ',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (showPad) _buildPad() else const Text('←,↑,→,↓'),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => setState(_board.reset),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('やり直し (r)'),
                          ),
                          const SizedBox(width: 16),
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('戻る (Esc)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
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
        _buildPadButton(MoveDirection.up, Icons.keyboard_arrow_up, '上'),
        const SizedBox(height: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPadButton(MoveDirection.left, Icons.keyboard_arrow_left, '左'),
            const SizedBox(width: 8),
            _buildPadButton(MoveDirection.down, Icons.keyboard_arrow_down, '下'),
            const SizedBox(width: 8),
            _buildPadButton(
              MoveDirection.right,
              Icons.keyboard_arrow_right,
              '右',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPadButton(MoveDirection direction, IconData icon, String label) {
    return IconButton.filled(
      onPressed: () => _move(direction),
      icon: Icon(icon, semanticLabel: label),
      iconSize: 40,
      style: IconButton.styleFrom(
        backgroundColor: _boardColor,
        foregroundColor: Colors.white,
        minimumSize: const Size(80, 64),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _buildBoard() {
    return ColoredBox(
      color: _boardColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < Game2048Board.size; row++)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var column = 0; column < Game2048Board.size; column++)
                  _buildTile(_board.valueAt(row, column)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildTile(int value) {
    return Container(
      width: _tileSize,
      height: _tileSize,
      alignment: Alignment.center,
      color: value == 0 ? null : _tileColors[value] ?? _overflowColor,
      child: Text(
        value == 0 ? '·' : '$value',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }
}
