import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'ar_core.dart';
import 'ar_spatial.dart';

/// 平面アンカー（WebXR / ホモグラフィ共通）上に配置されたスポット・エフェクトを描画する。
class ArLayerPainter extends CustomPainter {
  const ArLayerPainter({
    required this.spots,
    required this.projectedSpots,
    required this.effects,
    required this.boardCorners,
    required this.showBoardGuide,
    this.isScanning = false,
    this.isTrackingLost = false,
    this.scanFeatureNorms = const [],
    this.render3dOverlayOnly = false,
  });

  final List<ArSpot> spots;
  final List<ProjectedSpot> projectedSpots;
  final List<ArSpotEffect> effects;
  final List<Offset>? boardCorners;
  final bool showBoardGuide;
  final bool isScanning;
  final bool isTrackingLost;
  final List<Offset> scanFeatureNorms;
  final bool render3dOverlayOnly;

  @override
  void paint(Canvas canvas, Size size) {
    _drawReticle(canvas, size);

    if (isTrackingLost) {
      _drawLostGuide(canvas, size);
      return;
    }

    if (isScanning) {
      if (boardCorners != null && boardCorners!.length == 4) {
        if (!render3dOverlayOnly) {
          _drawBoardQuad(canvas, boardCorners!, scanning: true);
        }
      } else {
        _drawSimpleScanFrame(canvas, size);
      }
      _drawScanFeatures(canvas, size);
      return;
    }

    if (!render3dOverlayOnly) {
      if (showBoardGuide && boardCorners != null && boardCorners!.length == 4) {
        _drawBoardQuad(canvas, boardCorners!, scanning: false);
      }

      final ordered = [
        for (final p in projectedSpots)
          if (p.isInFront && p.isOnScreen) p,
      ]..sort((a, b) => b.depth.compareTo(a.depth));

      for (final projected in ordered) {
        final spot = spots[projected.index];
        _drawSpot(canvas, spot, projected);
      }
    }

    _drawEffects(canvas);
    _drawOffScreenIndicators(canvas, size);
  }

  void _drawReticle(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, 12, paint);
    canvas.drawLine(
      Offset(center.dx - 18, center.dy),
      Offset(center.dx - 6, center.dy),
      paint,
    );
    canvas.drawLine(
      Offset(center.dx + 6, center.dy),
      Offset(center.dx + 18, center.dy),
      paint,
    );
  }

  void _drawLostGuide(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width * 0.5, size.height * 0.46),
      width: size.width * 0.62,
      height: size.width * 0.62,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(18)),
      Paint()
        ..color = const Color(0xAAFFAB00)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
  }

  void _drawSimpleScanFrame(Canvas canvas, Size size) {
    final area = Rect.fromLTRB(
      size.width * 0.14,
      size.height * 0.18,
      size.width * 0.86,
      size.height * 0.68,
    );
    final cornerLen = math.min(area.width, area.height) * 0.13;
    final paint = Paint()
      ..color = const Color(0xCC00E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    // 左上
    canvas.drawLine(
      Offset(area.left, area.top + cornerLen),
      Offset(area.left, area.top),
      paint,
    );
    canvas.drawLine(
      Offset(area.left, area.top),
      Offset(area.left + cornerLen, area.top),
      paint,
    );
    // 右上
    canvas.drawLine(
      Offset(area.right - cornerLen, area.top),
      Offset(area.right, area.top),
      paint,
    );
    canvas.drawLine(
      Offset(area.right, area.top),
      Offset(area.right, area.top + cornerLen),
      paint,
    );
    // 左下
    canvas.drawLine(
      Offset(area.left, area.bottom - cornerLen),
      Offset(area.left, area.bottom),
      paint,
    );
    canvas.drawLine(
      Offset(area.left, area.bottom),
      Offset(area.left + cornerLen, area.bottom),
      paint,
    );
    // 右下
    canvas.drawLine(
      Offset(area.right - cornerLen, area.bottom),
      Offset(area.right, area.bottom),
      paint,
    );
    canvas.drawLine(
      Offset(area.right, area.bottom),
      Offset(area.right, area.bottom - cornerLen),
      paint,
    );
  }

  void _drawBoardQuad(
    Canvas canvas,
    List<Offset> pts, {
    required bool scanning,
  }) {
    final quad = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    canvas.drawPath(
      quad,
      Paint()
        ..color = scanning
            ? const Color(0x2800E5FF)
            : const Color(0x1E00E676),
    );
    canvas.drawPath(
      quad,
      Paint()
        ..color = scanning
            ? const Color(0xCC00E5FF)
            : const Color(0x9900E676)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  void _drawScanFeatures(Canvas canvas, Size size) {
    final dotPaint = Paint()..color = const Color(0xFF00E5FF);
    final ringPaint = Paint()
      ..color = const Color(0x99FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    for (final norm in scanFeatureNorms) {
      final pt = Offset(norm.dx * size.width, norm.dy * size.height);
      canvas.drawCircle(pt, 3.0, dotPaint);
      canvas.drawCircle(pt, 6.5, ringPaint);
    }
  }

  Float64List _spotMatrix(ProjectedSpot projected) {
    final u = projected.axisU;
    var v = projected.axisV;
    final det = u.dx * v.dy - u.dy * v.dx;
    if (det.abs() < 4.0) {
      final uLen = u.distance;
      if (uLen > 1.0) {
        final perp = Offset(-u.dy / uLen, u.dx / uLen);
        v = perp * 4.0;
      }
    }
    return Float64List.fromList([
      u.dx,
      u.dy,
      0,
      0,
      v.dx,
      v.dy,
      0,
      0,
      0,
      0,
      1,
      0,
      projected.screenPos.dx,
      projected.screenPos.dy,
      0,
      1,
    ]);
  }

  void _drawSpot(Canvas canvas, ArSpot spot, ProjectedSpot projected) {
    final matrix = _spotMatrix(projected);
    final unitCircle = Rect.fromCircle(center: Offset.zero, radius: 1.0);

    canvas.save();
    canvas.transform(matrix);
    canvas.drawCircle(
      Offset.zero,
      1.14,
      Paint()..color = const Color(0x55000000),
    );
    canvas.drawCircle(
      Offset.zero,
      1.06,
      Paint()..color = const Color(0xFF6D4C41),
    );
    canvas.drawCircle(
      Offset.zero,
      0.95,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF0A0605), Color(0xFF281A14)],
        ).createShader(unitCircle),
    );
    canvas.restore();

    final s = projected.scale;
    final upAngle = math.atan2(projected.upAxis.dx, -projected.upAxis.dy);

    if (spot.progress > 0.01) {
      final holePath = (Path()..addOval(unitCircle)).transform(matrix);
      final upperRect = Path()
        ..addRect(Rect.fromLTRB(-110 * s, -150 * s, 110 * s, 0));
      final upperMatrix = Matrix4.identity()
        ..translateByDouble(projected.screenPos.dx, projected.screenPos.dy, 0, 1)
        ..rotateZ(upAngle);
      final clip = Path.combine(
        PathOperation.union,
        holePath,
        upperRect.transform(upperMatrix.storage),
      );

      canvas.save();
      canvas.clipPath(clip);
      canvas.translate(projected.screenPos.dx, projected.screenPos.dy);
      canvas.rotate(upAngle);
      _drawSubject(canvas, spot, s);
      canvas.restore();
    }

    if (spot.state == ArSpotState.hit) {
      final t = (spot.stateElapsed / 0.28).clamp(0.0, 1.0);
      final ringColor = spot.kind == ArSpotKind.blocked
          ? Colors.redAccent
          : (spot.kind == ArSpotKind.bonus ? Colors.amberAccent : Colors.white);
      final ringCenter = projected.screenPos + projected.upAxis * 0.25;
      canvas.drawCircle(
        ringCenter,
        (24 + 44 * t) * s,
        Paint()
          ..color = ringColor.withValues(alpha: (1 - t) * 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2 * s,
      );
    }
  }

  void _drawSubject(Canvas canvas, ArSpot spot, double s) {
    final hit = spot.state == ArSpotState.hit;
    final squash = hit ? 0.68 : 1.0;
    final w = 64.0 * s * (hit ? 1.12 : 1.0);
    final h = 72.0 * s * squash;
    final rise = spot.progress.clamp(0.0, 1.0) * (70.0 * s);
    final bodyBottom = 10.0 * s;
    final bodyTop = bodyBottom - rise - 10 * s;
    final bodyRect = Rect.fromLTRB(-w * 0.5, bodyTop, w * 0.5, bodyTop + h);

    final Color bodyColor;
    final Color accentColor;
    switch (spot.kind) {
      case ArSpotKind.standard:
        bodyColor = const Color(0xFF8D5B3C);
        accentColor = const Color(0xFFD7A882);
      case ArSpotKind.bonus:
        bodyColor = const Color(0xFFFFB300);
        accentColor = const Color(0xFFFFF176);
      case ArSpotKind.blocked:
        bodyColor = const Color(0xFF37474F);
        accentColor = const Color(0xFFCFD8DC);
    }

    final bodyRRect = RRect.fromRectAndCorners(
      bodyRect,
      topLeft: Radius.circular(w * 0.5),
      topRight: Radius.circular(w * 0.5),
      bottomLeft: Radius.circular(12 * s),
      bottomRight: Radius.circular(12 * s),
    );
    canvas.drawRRect(bodyRRect, Paint()..color = bodyColor);
    canvas.drawRRect(
      bodyRRect,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * s,
    );

    final faceY = bodyTop + h * 0.44;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(0, faceY + 6 * s),
        width: w * 0.56,
        height: h * 0.34,
      ),
      Paint()..color = accentColor,
    );

    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(0, faceY + 1 * s),
        width: 14 * s,
        height: 10 * s,
      ),
      Paint()
        ..color = spot.kind == ArSpotKind.blocked
            ? const Color(0xFFD32F2F)
            : const Color(0xFFEC407A),
    );

    final eyeY = faceY - 9 * s;
    final eyeDx = 12.5 * s;
    if (hit) {
      final crossPaint = Paint()
        ..color = const Color(0xFF212121)
        ..strokeWidth = 2.4 * s
        ..strokeCap = StrokeCap.round;
      for (final side in [-1, 1]) {
        final ex = side * eyeDx;
        final r = 4 * s;
        canvas.drawLine(
          Offset(ex - r, eyeY - r),
          Offset(ex + r, eyeY + r),
          crossPaint,
        );
        canvas.drawLine(
          Offset(ex + r, eyeY - r),
          Offset(ex - r, eyeY + r),
          crossPaint,
        );
      }
    } else {
      for (final side in [-1, 1]) {
        final ex = side * eyeDx;
        canvas.drawCircle(
          Offset(ex, eyeY),
          4.4 * s,
          Paint()..color = const Color(0xFF1A1A1A),
        );
        canvas.drawCircle(
          Offset(ex - 1.3 * s, eyeY - 1.3 * s),
          1.4 * s,
          Paint()..color = Colors.white,
        );
      }
    }

    if (spot.kind == ArSpotKind.bonus) {
      _drawCrown(canvas, Offset(0, bodyTop - 2 * s), s);
    } else if (spot.kind == ArSpotKind.blocked) {
      _drawHelmet(canvas, Offset(0, bodyTop + 12 * s), w, s);
    }
  }

  void _drawCrown(Canvas canvas, Offset topCenter, double s) {
    final path = Path()
      ..moveTo(topCenter.dx - 13 * s, topCenter.dy + 6 * s)
      ..lineTo(topCenter.dx - 15 * s, topCenter.dy - 8 * s)
      ..lineTo(topCenter.dx - 5 * s, topCenter.dy - 1 * s)
      ..lineTo(topCenter.dx, topCenter.dy - 12 * s)
      ..lineTo(topCenter.dx + 5 * s, topCenter.dy - 1 * s)
      ..lineTo(topCenter.dx + 15 * s, topCenter.dy - 8 * s)
      ..lineTo(topCenter.dx + 13 * s, topCenter.dy + 6 * s)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFEA00));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFE65100)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * s,
    );
  }

  void _drawHelmet(Canvas canvas, Offset center, double w, double s) {
    final helmetRect = Rect.fromCenter(
      center: center,
      width: w * 0.94,
      height: 25 * s,
    );
    canvas.drawArc(
      helmetRect,
      math.pi,
      math.pi,
      true,
      Paint()..color = const Color(0xFFD32F2F),
    );
    final spikePaint = Paint()..color = const Color(0xFFFFEB3B);
    for (final dx in [-13.0, 0.0, 13.0]) {
      final path = Path()
        ..moveTo(center.dx + (dx - 5) * s, center.dy - 10 * s)
        ..lineTo(center.dx + dx * s, center.dy - 23 * s)
        ..lineTo(center.dx + (dx + 5) * s, center.dy - 10 * s)
        ..close();
      canvas.drawPath(path, spikePaint);
    }
  }

  void _drawEffects(Canvas canvas) {
    for (final effect in effects) {
      if (effect.spotIndex < 0 || effect.spotIndex >= projectedSpots.length) {
        continue;
      }
      final projected = projectedSpots[effect.spotIndex];
      if (!projected.isInFront) continue;

      final t = (effect.elapsed / ArSpotEffect.durationSeconds).clamp(0.0, 1.0);
      final pos = projected.screenPos + projected.upAxis * (0.48 + t * 0.36);
      final color = !effect.isPositive
          ? const Color(0xFFFF5252)
          : (effect.isBonus
                ? const Color(0xFFFFEA00)
                : const Color(0xFF69F0AE));

      final tp = TextPainter(
        text: TextSpan(
          text: effect.label,
          style: TextStyle(
            fontSize:
                (effect.isBonus ? 24 : 20) * projected.scale.clamp(0.85, 1.4),
            fontWeight: FontWeight.w900,
            color: color.withValues(alpha: effect.opacity),
            shadows: [
              Shadow(
                color: Colors.black.withValues(alpha: effect.opacity * 0.85),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      tp.paint(canvas, pos - Offset(tp.width * 0.5, tp.height * 0.5));
    }
  }

  void _drawOffScreenIndicators(Canvas canvas, Size size) {
    var hasLeft = false;
    var hasRight = false;
    for (final projected in projectedSpots) {
      if (projected.offScreenDirection == 0) continue;
      final spot = spots[projected.index];
      if (!spot.isTargetable || spot.kind == ArSpotKind.blocked) continue;
      if (projected.offScreenDirection < 0) hasLeft = true;
      if (projected.offScreenDirection > 0) hasRight = true;
    }

    if (hasLeft) {
      _drawDirectionBadge(canvas, Offset(24, size.height * 0.52), '◀');
    }
    if (hasRight) {
      _drawDirectionBadge(
        canvas,
        Offset(size.width - 24, size.height * 0.52),
        '▶',
      );
    }
  }

  void _drawDirectionBadge(Canvas canvas, Offset center, String symbol) {
    canvas.drawCircle(center, 18, Paint()..color = const Color(0xCCFF8F00));
    final tp = TextPainter(
      text: TextSpan(
        text: symbol,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width * 0.5, tp.height * 0.5));
  }

  @override
  bool shouldRepaint(covariant ArLayerPainter oldDelegate) => true;
}
