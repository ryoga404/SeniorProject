import 'dart:math';

enum F24Dir { up, down, left, right }

typedef F24P = Point<int>;

class F24Core {
  F24Core({Random? random}) : _r = random ?? Random() {
    reset();
  }

  static const int n = 20;

  final Random _r;

  List<F24P> a = [];
  List<F24P> b = [];
  F24P? c;
  int s = 0;
  bool x = false;

  F24Dir _d = F24Dir.right;
  F24Dir _w = F24Dir.right;
  int _t = 0;

  void reset() {
    a = [const F24P(n ~/ 2, n ~/ 2), const F24P(n ~/ 2 - 1, n ~/ 2)];
    b = [];
    c = null;
    s = 0;
    x = false;
    _d = F24Dir.right;
    _w = F24Dir.right;
    _t = 0;
    _fill();
    _drop();
  }

  void turn(F24Dir d) {
    final back = switch (_d) {
      F24Dir.up => F24Dir.down,
      F24Dir.down => F24Dir.up,
      F24Dir.left => F24Dir.right,
      F24Dir.right => F24Dir.left,
    };
    if (d != back) _w = d;
  }

  void step() {
    if (x) return;
    _d = _w;
    final h = a.first;
    final g = switch (_d) {
      F24Dir.up => F24P(h.x, h.y - 1),
      F24Dir.down => F24P(h.x, h.y + 1),
      F24Dir.left => F24P(h.x - 1, h.y),
      F24Dir.right => F24P(h.x + 1, h.y),
    };
    if (!_in(g)) {
      // 壁の手前では止まって待ち、向きを変えたら進む
      _foes();
      return;
    }
    final eat = g == c;
    final body = eat ? a : a.sublist(0, a.length - 1);
    if (body.contains(g)) {
      x = true;
      return;
    }
    a.insert(0, g);
    if (eat) {
      s += 10;
      c = null;
      _drop();
      _fill();
    } else {
      a.removeLast();
    }
    if (b.contains(g)) {
      x = true;
      return;
    }

    _foes();
  }

  void _foes() {
    _t++;
    if (_t % 2 == 0) {
      b = [for (final e in b) _hop(e)];
      if (b.any(a.contains)) x = true;
    }
  }

  bool _in(F24P p) => p.x >= 0 && p.y >= 0 && p.x < n && p.y < n;

  F24P _hop(F24P e) {
    final o = [
      F24P(e.x + 1, e.y),
      F24P(e.x - 1, e.y),
      F24P(e.x, e.y + 1),
      F24P(e.x, e.y - 1),
    ].where((p) => _in(p) && p != c && !b.contains(p)).toList();
    if (o.isEmpty) return e;
    return o[_r.nextInt(o.length)];
  }

  bool _free(F24P p) => !a.contains(p) && !b.contains(p) && p != c;

  F24P? _pick({int far = 0}) {
    final l = <F24P>[
      for (var i = 0; i < n; i++)
        for (var j = 0; j < n; j++)
          if (_free(F24P(i, j)) &&
              (far == 0 ||
                  (i - a.first.x).abs() + (j - a.first.y).abs() >= far))
            F24P(i, j),
    ];
    if (l.isEmpty) return null;
    return l[_r.nextInt(l.length)];
  }

  void _drop() {
    c = _pick();
  }

  void _fill() {
    final want = min(4, 1 + s ~/ 50);
    while (b.length < want) {
      final p = _pick(far: 6);
      if (p == null) return;
      b.add(p);
    }
  }
}
