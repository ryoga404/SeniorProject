import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'f24_core.dart';

/// ログイン画面でこの文字を入力すると、ゲーム画面に移る
const String kGame2048SecretWord = 'player';

const Color _background = Color(0xFF300A24);
const Color _boardColor = Color(0xFF858585);
const double _tileSize = 84;

/// この距離（論理ピクセル）を超えて指を動かすと、スワイプとして扱う
const double _swipeThreshold = 24;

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

/// 隠しゲーム 2048。矢印キーかスワイプで動かし、Esc か「戻る」で前の画面に戻る。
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

  /// 今のスワイプで指が動いた量
  Offset _drag = Offset.zero;

  /// 今のスワイプで、もうタイルを動かしたか（指を離すまで1回だけ動かす）
  bool _swiped = false;

  void _onPanStart(DragStartDetails details) {
    _drag = Offset.zero;
    _swiped = false;
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_swiped) return;
    _drag += details.delta;
    final horizontal = _drag.dx.abs();
    final vertical = _drag.dy.abs();
    if (horizontal < _swipeThreshold && vertical < _swipeThreshold) return;

    // 縦横のうち、大きく動いたほうの向きにする
    final MoveDirection direction;
    if (horizontal > vertical) {
      direction = _drag.dx > 0 ? MoveDirection.right : MoveDirection.left;
    } else {
      direction = _drag.dy > 0 ? MoveDirection.down : MoveDirection.up;
    }
    _swiped = true;
    setState(() => _board.move(direction));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final direction = _moveKeys[event.logicalKey];
    if (direction != null) {
      if (event is KeyDownEvent) {
        setState(() => _board.move(direction));
      }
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

    return Scaffold(
      backgroundColor: _background,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        // 盤面の外でスワイプしても動くように、画面全体で受け取る
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: _onPanStart,
          onPanUpdate: _onPanUpdate,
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
                        const Text('スワイプ / ←,↑,→,↓'),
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
