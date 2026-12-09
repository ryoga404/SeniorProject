import 'dart:math';

/// マスを寄せる向き
enum F24Dir { up, down, left, right }

/// 4x4 の盤面と計算ルール。画面には依存しない。
///
/// 値はメモリ上だけに持つ（端末にもAWSにも保存しない）。
class F24Core {
  F24Core({Random? random}) : _random = random ?? Random() {
    reset();
  }

  static const int size = 4;

  final Random _random;

  /// 左上から右へ、上の行から順に並べた盤面。0 は空きマス
  final List<int> cells = List<int>.filled(size * size, 0);

  int score = 0;

  int valueAt(int row, int column) => cells[row * size + column];

  /// 盤面を空にして、最初の2つを置く
  void reset() {
    cells.fillRange(0, cells.length, 0);
    score = 0;
    _spawn();
    _spawn();
  }

  /// [direction] へ寄せる。盤面が変わったときだけ新しい値を1つ置いて true を返す
  bool move(F24Dir direction) {
    var moved = false;
    for (var line = 0; line < size; line++) {
      // 寄せる先を先頭にした、この列（行）のマス番号
      final indexes = List<int>.generate(
        size,
        (i) => _indexOf(direction, line, i),
      );
      final values = [
        for (final index in indexes)
          if (cells[index] != 0) cells[index],
      ];

      // 同じ数が隣り合えば合体する。1回の操作で合体できるのは各マス1度だけ
      final result = <int>[];
      for (var i = 0; i < values.length; i++) {
        if (i + 1 < values.length && values[i] == values[i + 1]) {
          final merged = values[i] * 2;
          result.add(merged);
          score += merged;
          i++;
        } else {
          result.add(values[i]);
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
  bool get isOver {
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

  int _indexOf(F24Dir direction, int line, int i) {
    return switch (direction) {
      F24Dir.left => line * size + i,
      F24Dir.right => line * size + (size - 1 - i),
      F24Dir.up => i * size + line,
      F24Dir.down => (size - 1 - i) * size + line,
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
