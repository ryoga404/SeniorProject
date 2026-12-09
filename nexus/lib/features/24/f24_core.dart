import 'dart:math';

/// タイルを寄せる向き
enum MoveDirection { up, down, left, right }

/// 4x4 の 2048 の盤面とルール。画面には依存しない。
///
/// 盤面とスコアはメモリ上だけに持つ（端末にもAWSにも保存しない）。
class Game2048Board {
  Game2048Board({Random? random}) : _random = random ?? Random() {
    reset();
  }

  static const int size = 4;

  final Random _random;

  /// 左上から右へ、上の行から順に並べた盤面。0 は空きマス
  final List<int> cells = List<int>.filled(size * size, 0);

  int score = 0;

  int valueAt(int row, int column) => cells[row * size + column];

  /// 盤面を空にして、最初の2枚を置く
  void reset() {
    cells.fillRange(0, cells.length, 0);
    score = 0;
    _spawn();
    _spawn();
  }

  /// [direction] へ寄せる。盤面が変わったときだけ新しいタイルを1枚置いて true を返す
  bool move(MoveDirection direction) {
    var moved = false;
    for (var line = 0; line < size; line++) {
      // 寄せる先を先頭にした、この列（行）のマス番号
      final indexes = List<int>.generate(
        size,
        (i) => _indexOf(direction, line, i),
      );
      final tiles = [
        for (final index in indexes)
          if (cells[index] != 0) cells[index],
      ];

      // 同じ数が隣り合えば合体する。1回の操作で合体できるのは各タイル1度だけ
      final result = <int>[];
      for (var i = 0; i < tiles.length; i++) {
        if (i + 1 < tiles.length && tiles[i] == tiles[i + 1]) {
          final merged = tiles[i] * 2;
          result.add(merged);
          score += merged;
          i++;
        } else {
          result.add(tiles[i]);
        }
      }

      for (var i = 0; i < size; i++) {
        final value = i < result.length ? result[i] : 0;
        if (cells[indexes[i]] != value) {
          cells[indexes[i]] = value;
          moved = true;
        }
      }
    }
    if (moved) _spawn();
    return moved;
  }

  /// 空きマスがなく、隣り合う同じ数もなければ終了
  bool get isGameOver {
    for (var row = 0; row < size; row++) {
      for (var column = 0; column < size; column++) {
        final value = valueAt(row, column);
        if (value == 0) return false;
        if (column + 1 < size && value == valueAt(row, column + 1)) {
          return false;
        }
        if (row + 1 < size && value == valueAt(row + 1, column)) {
          return false;
        }
      }
    }
    return true;
  }

  int _indexOf(MoveDirection direction, int line, int i) {
    return switch (direction) {
      MoveDirection.left => line * size + i,
      MoveDirection.right => line * size + (size - 1 - i),
      MoveDirection.up => i * size + line,
      MoveDirection.down => (size - 1 - i) * size + line,
    };
  }

  /// 空きマスのどこかに 2（9割）か 4（1割）を置く
  void _spawn() {
    final empty = [
      for (var i = 0; i < cells.length; i++)
        if (cells[i] == 0) i,
    ];
    if (empty.isEmpty) return;
    cells[empty[_random.nextInt(empty.length)]] =
        _random.nextInt(10) == 0 ? 4 : 2;
  }
}
