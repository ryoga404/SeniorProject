import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/mono_form_theme.dart';
import '../shell/mono_list_widgets.dart';
import 'f24_core.dart';

const double _u = 22;
const double _side = _u * F24Core.n;

class F24View extends StatefulWidget {
  const F24View({super.key});

  @override
  State<F24View> createState() => _F24ViewState();
}

class _F24ViewState extends State<F24View> {
  final F24Core _k = F24Core();
  Timer? _tm;

  static final Map<LogicalKeyboardKey, F24Dir> _keys = {
    LogicalKeyboardKey.arrowUp: F24Dir.up,
    LogicalKeyboardKey.arrowDown: F24Dir.down,
    LogicalKeyboardKey.arrowLeft: F24Dir.left,
    LogicalKeyboardKey.arrowRight: F24Dir.right,
  };

  @override
  void initState() {
    super.initState();
    _tm = Timer.periodic(const Duration(milliseconds: 190), (_) {
      if (_k.x) return;
      setState(_k.step);
    });
  }

  @override
  void dispose() {
    _tm?.cancel();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final d = _keys[event.logicalKey];
    if (d != null) {
      if (event is KeyDownEvent) _k.turn(d);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      setState(_k.reset);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Esc',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: _side + 2,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: MonoPanel(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    '${_k.s} pts',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: kMonoInk,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            OutlinedButton.icon(
                              onPressed: () => setState(_k.reset),
                              style: kMonoCompactOutlined,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('R'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        MonoPanel(
                          child: CustomPaint(
                            size: const Size(_side, _side),
                            painter: _Paint(_k),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 24,
                          child: Text(
                            _k.x ? 'R' : '',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: kMonoInk,
                            ),
                          ),
                        ),
                        const Text(
                          '← ↑ → ↓   R   Esc',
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
}

class _Paint extends CustomPainter {
  _Paint(this.k);

  final F24Core k;

  Rect _r(F24P p, [double m = 1]) =>
      Rect.fromLTWH(p.x * _u + m, p.y * _u + m, _u - m * 2, _u - m * 2);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF0F0F0));
    final line = Paint()
      ..color = const Color(0xFFE2E2E2)
      ..strokeWidth = 1;
    for (var i = 1; i < F24Core.n; i++) {
      canvas.drawLine(Offset(i * _u, 0), Offset(i * _u, size.height), line);
      canvas.drawLine(Offset(0, i * _u), Offset(size.width, i * _u), line);
    }

    final c = k.c;
    if (c != null) {
      canvas.drawCircle(
        _r(c).center,
        _u / 2 - 3,
        Paint()..color = const Color(0xFFF2B705),
      );
    }
    for (final e in k.b) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(_r(e, 2), const Radius.circular(4)),
        Paint()..color = const Color(0xFFCC1A12),
      );
    }
    for (var i = 0; i < k.a.length; i++) {
      final hue = (130 + i * 6) % 360;
      canvas.drawRRect(
        RRect.fromRectAndRadius(_r(k.a[i]), const Radius.circular(5)),
        Paint()
          ..color = i == 0
              ? const Color(0xFF111111)
              : HSVColor.fromAHSV(1, hue.toDouble(), 0.7, 0.8).toColor(),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Paint old) => true;
}
