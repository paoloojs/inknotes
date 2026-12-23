// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../state/tools/geometry_tool_controller.dart';

/// Pure-vector, zero-`setState` overlay painter for InkNotes' virtual drafting
/// tools: [GeometryToolType.ruler], [GeometryToolType.setSquare45],
/// [GeometryToolType.setSquare3060], and [GeometryToolType.protractor].
///
/// Repaints exclusively when [GeometryToolController.stateListenable] or
/// [GeometryToolController.activeSnapReadoutListenable] changes.
final class GeometryToolPainter extends CustomPainter {
  GeometryToolPainter({
    required this.controller,
    required this.isDarkBackground,
    required this.readZoom,
    required this.formatCm,
    required this.formatDeg,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           controller.stateListenable,
           controller.activeSnapReadoutListenable,
         ]),
       );

  final GeometryToolController controller;
  final bool isDarkBackground;
  final double Function() readZoom;
  final String Function(String value) formatCm;
  final String Function(String value) formatDeg;

  @override
  void paint(Canvas canvas, Size size) {
    final state = controller.state;
    if (!state.visible) return;

    final zoom = readZoom().clamp(0.35, 5.0);
    final invZoom = 1.0 / zoom;
    final palette = _GeometryPalette.forSurface(isDark: isDarkBackground);

    // 1. Tool body, cutouts, ticks, and scale numerals in tool-local space.
    canvas.save();
    canvas.translate(state.center.x, state.center.y);
    canvas.rotate(state.angleRad);

    switch (state.type) {
      case GeometryToolType.ruler:
        _paintRuler(canvas, state, palette, zoom: zoom, invZoom: invZoom);
      case GeometryToolType.setSquare45:
        _paintSetSquare(
          canvas,
          state,
          palette,
          zoom: zoom,
          invZoom: invZoom,
          is3060: false,
        );
      case GeometryToolType.setSquare3060:
        _paintSetSquare(
          canvas,
          state,
          palette,
          zoom: zoom,
          invZoom: invZoom,
          is3060: true,
        );
      case GeometryToolType.protractor:
        _paintProtractor(canvas, state, palette, zoom: zoom, invZoom: invZoom);
    }

    canvas.restore();

    // 2. Upright center angle readout badge (highlighted on 0°/45°/90° cardinals).
    final badgeCenter = _angleBadgeCenterPage(state);
    _paintAngleBadge(
      canvas,
      center: badgeCenter,
      angleRad: state.angleRad,
      angleDeg: state.angleDegrees,
      palette: palette,
      invZoom: invZoom,
    );

    // 3. Live magnetic snap edge/arc glow & floating measurement pill.
    final readout = controller.activeSnapReadout;
    if (readout != null) {
      _paintActiveSnapFeedback(
        canvas,
        size: size,
        state: state,
        readout: readout,
        palette: palette,
        invZoom: invZoom,
      );
    }
  }

  void _paintRuler(
    Canvas canvas,
    GeometryToolState state,
    _GeometryPalette palette, {
    required double zoom,
    required double invZoom,
  }) {
    final halfL = state.lengthPt * 0.5;
    final halfT = state.thicknessPt * 0.5;
    final rect = Rect.fromLTRB(-halfL, -halfT, halfL, halfT);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(2.0));
    final bodyPath = ui.Path()..addRRect(rrect);

    _paintBodyFillAndBorder(
      canvas,
      bodyPath: bodyPath,
      outlinePaths: <ui.Path>[bodyPath],
      palette: palette,
      invZoom: invZoom,
    );

    // Subtle centerline reference guide.
    canvas.drawLine(
      Offset(-halfL + 6.0, 0.0),
      Offset(halfL - 6.0, 0.0),
      Paint()
        ..color = palette.guideLine
        ..strokeWidth = (0.75 * invZoom).clamp(0.4, 1.2),
    );

    // Metric ticks (cm, 0.5 cm, and adaptive mm when zoom >= 0.85) on top & bottom edges.
    final mmPt = kPointsPerCm / 10.0;
    final totalMm = (state.lengthPt / mmPt).floor();
    final showMm = zoom >= 0.85;

    final majorPaint = _tickPaint(palette.majorTick, 1.15 * invZoom);
    final midPaint = _tickPaint(palette.midTick, 0.9 * invZoom);
    final minorPaint = _tickPaint(palette.minorTick, 0.7 * invZoom);

    for (var mm = 0; mm <= totalMm; mm++) {
      final isCm = mm % 10 == 0;
      final isHalfCm = !isCm && mm % 5 == 0;
      if (!isCm && !isHalfCm && !showMm) continue;

      final x = -halfL + mm * mmPt;
      if (x > halfL + 0.05) break;

      final double tickLen;
      final Paint paint;
      if (isCm) {
        tickLen = 11.5;
        paint = majorPaint;
      } else if (isHalfCm) {
        tickLen = 7.5;
        paint = midPaint;
      } else {
        tickLen = 4.2;
        paint = minorPaint;
      }

      canvas.drawLine(Offset(x, -halfT), Offset(x, -halfT + tickLen), paint);
      canvas.drawLine(Offset(x, halfT), Offset(x, halfT - tickLen), paint);

      if (isCm) {
        final cmIndex = mm ~/ 10;
        final labelX = mm == 0 ? x + 4.5 : (x > halfL - 5.0 ? x - 4.5 : x);
        _drawSmallLabel(
          canvas,
          text: '$cmIndex',
          center: Offset(labelX, -halfT + 16.5),
          color: palette.label,
          fontSize: 8.5,
        );
      }
    }
  }

  void _paintSetSquare(
    Canvas canvas,
    GeometryToolState state,
    _GeometryPalette palette, {
    required double zoom,
    required double invZoom,
    required bool is3060,
  }) {
    final double legX;
    final double legY;
    if (is3060) {
      final (:shortLeg, :longLeg) = RulerEngine.setSquare3060LegsPt(state);
      legX = longLeg;
      legY = shortLeg;
    } else {
      final leg = RulerEngine.setSquare45LegPt(state);
      legX = leg;
      legY = leg;
    }

    // Exact vertices matching RulerEngine.segmentsFor / bodyPolygonPage.
    final a = Offset(-legX / 3.0, legY / 3.0); // 90° corner
    final b = Offset(-legX / 3.0, -2.0 * legY / 3.0); // top corner (45° or 60°)
    final c = Offset(2.0 * legX / 3.0, legY / 3.0); // right corner (45° or 30°)

    final outerPath = ui.Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(c.dx, c.dy)
      ..close();

    // Uniform-band triangular cutout window using PathFillType.evenOdd.
    final hyp = math.sqrt(legX * legX + legY * legY);
    final band = is3060 ? 22.0 : 25.0;
    final aIn = Offset(a.dx + band, a.dy - band);
    final bIn = Offset(a.dx + band, b.dy + band * (hyp + legY) / legX);
    final cIn = Offset(c.dx - band * (hyp + legX) / legY, a.dy - band);

    final bodyPath = ui.Path()
      ..fillType = ui.PathFillType.evenOdd
      ..addPath(outerPath, Offset.zero);
    final outlinePaths = <ui.Path>[outerPath];

    if (bIn.dy < aIn.dy - 10.0 && cIn.dx > aIn.dx + 10.0) {
      final innerPath = ui.Path()
        ..moveTo(aIn.dx, aIn.dy)
        ..lineTo(bIn.dx, bIn.dy)
        ..lineTo(cIn.dx, cIn.dy)
        ..close();
      bodyPath.addPath(innerPath, Offset.zero);
      outlinePaths.add(innerPath);
    }

    _paintBodyFillAndBorder(
      canvas,
      bodyPath: bodyPath,
      outlinePaths: outlinePaths,
      palette: palette,
      invZoom: invZoom,
    );

    // Metric ticks along bottom leg (A -> C) and vertical leg (A -> B).
    final mmPt = kPointsPerCm / 10.0;
    final showMm = zoom >= 0.85;
    final majorPaint = _tickPaint(palette.majorTick, 1.1 * invZoom);
    final midPaint = _tickPaint(palette.midTick, 0.85 * invZoom);
    final minorPaint = _tickPaint(palette.minorTick, 0.65 * invZoom);

    final totalMmX = (legX / mmPt).floor();
    for (var mm = 0; mm <= totalMmX; mm++) {
      final isCm = mm % 10 == 0;
      final isHalfCm = !isCm && mm % 5 == 0;
      if (!isCm && !isHalfCm && !showMm) continue;
      final d = mm * mmPt;
      if (d > legX - 6.0) break;

      final tickLen = isCm ? 9.5 : (isHalfCm ? 6.5 : 3.6);
      final paint = isCm ? majorPaint : (isHalfCm ? midPaint : minorPaint);
      final x = a.dx + d;
      canvas.drawLine(Offset(x, a.dy), Offset(x, a.dy - tickLen), paint);

      if (isCm && mm > 0 && d < legX - 24.0) {
        _drawSmallLabel(
          canvas,
          text: '${mm ~/ 10}',
          center: Offset(x, a.dy - 14.5),
          color: palette.label,
          fontSize: 8.0,
        );
      }
    }

    final totalMmY = (legY / mmPt).floor();
    for (var mm = 0; mm <= totalMmY; mm++) {
      final isCm = mm % 10 == 0;
      final isHalfCm = !isCm && mm % 5 == 0;
      if (!isCm && !isHalfCm && !showMm) continue;
      final d = mm * mmPt;
      if (d > legY - 6.0) break;

      final tickLen = isCm ? 9.5 : (isHalfCm ? 6.5 : 3.6);
      final paint = isCm ? majorPaint : (isHalfCm ? midPaint : minorPaint);
      final y = a.dy - d;
      canvas.drawLine(Offset(a.dx, y), Offset(a.dx + tickLen, y), paint);

      if (isCm && mm > 0 && d < legY - 22.0) {
        _drawSmallLabel(
          canvas,
          text: '${mm ~/ 10}',
          center: Offset(a.dx + 14.5, y),
          color: palette.label,
          fontSize: 8.0,
        );
      }
    }

    // Crisp right-angle symbol & corner degree markings.
    const sq = 8.0;
    final rightAnglePath = ui.Path()
      ..moveTo(a.dx + sq, a.dy)
      ..lineTo(a.dx + sq, a.dy - sq)
      ..lineTo(a.dx, a.dy - sq);
    canvas.drawPath(
      rightAnglePath,
      Paint()
        ..color = palette.midTick
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.0 * invZoom).clamp(0.6, 1.5),
    );

    _drawSmallLabel(
      canvas,
      text: '90°',
      center: Offset(a.dx + 15.5, a.dy - 14.5),
      color: palette.subtleLabel,
      fontSize: 7.5,
      bold: true,
    );
    _drawSmallLabel(
      canvas,
      text: is3060 ? '60°' : '45°',
      center: Offset(b.dx + (is3060 ? 15.0 : 13.0), b.dy + 26.0),
      color: palette.subtleLabel,
      fontSize: 7.5,
      bold: true,
    );
    _drawSmallLabel(
      canvas,
      text: is3060 ? '30°' : '45°',
      center: Offset(c.dx - (is3060 ? 32.0 : 24.0), c.dy - 10.5),
      color: palette.subtleLabel,
      fontSize: 7.5,
      bold: true,
    );
  }

  void _paintProtractor(
    Canvas canvas,
    GeometryToolState state,
    _GeometryPalette palette, {
    required double zoom,
    required double invZoom,
  }) {
    final r = state.radiusPt;
    final outerRect = Rect.fromCircle(center: Offset.zero, radius: r);
    final outerPath = ui.Path()
      ..moveTo(r, 0.0)
      ..arcTo(outerRect, 0.0, -math.pi, false)
      ..close();

    // Inner semicircular cutout window leaving a solid baseline strip for the crosshair.
    final innerR = r * 0.44;
    const cutoutBaseY = -16.0;
    final innerRect = Rect.fromCircle(
      center: const Offset(0.0, cutoutBaseY),
      radius: innerR,
    );
    final innerPath = ui.Path()
      ..moveTo(innerR, cutoutBaseY)
      ..arcTo(innerRect, 0.0, -math.pi, false)
      ..close();

    final bodyPath = ui.Path()
      ..fillType = ui.PathFillType.evenOdd
      ..addPath(outerPath, Offset.zero)
      ..addPath(innerPath, Offset.zero);

    _paintBodyFillAndBorder(
      canvas,
      bodyPath: bodyPath,
      outlinePaths: <ui.Path>[outerPath, innerPath],
      palette: palette,
      invZoom: invZoom,
    );

    // Subtle inner degree ring guide.
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r - 12.5),
      0.0,
      -math.pi,
      false,
      Paint()
        ..color = palette.guideLine
        ..style = PaintingStyle.stroke
        ..strokeWidth = (0.75 * invZoom).clamp(0.45, 1.2),
    );

    // Radial ticks every 1° (when zoom >= 1.1), 5°, and 10°.
    final show1Deg = zoom >= 1.1;
    final majorPaint = _tickPaint(palette.majorTick, 1.15 * invZoom);
    final midPaint = _tickPaint(palette.midTick, 0.9 * invZoom);
    final minorPaint = _tickPaint(palette.minorTick, 0.65 * invZoom);

    for (var deg = 0; deg <= 180; deg++) {
      final is10 = deg % 10 == 0;
      final is5 = !is10 && deg % 5 == 0;
      if (!is10 && !is5 && !show1Deg) continue;

      final theta = deg * math.pi / 180.0;
      final cosT = math.cos(theta);
      final sinT = math.sin(theta);

      final tickLen = is10 ? 11.5 : (is5 ? 7.5 : 4.2);
      final paint = is10 ? majorPaint : (is5 ? midPaint : minorPaint);
      canvas.drawLine(
        Offset(cosT * (r - tickLen), -sinT * (r - tickLen)),
        Offset(cosT * r, -sinT * r),
        paint,
      );

      // Degree labels every 30° (0°, 30°, 60°, 90°, 120°, 150°, 180°).
      if (deg % 30 == 0) {
        final labelR = r - 23.0;
        final labelPos = Offset(
          cosT * labelR,
          deg == 0 || deg == 180 ? -9.5 : -sinT * labelR,
        );
        _drawSmallLabel(
          canvas,
          text: '$deg°',
          center: labelPos,
          color: palette.label,
          fontSize: 8.0,
          bold: deg == 90,
        );
      }
    }

    // Crisp center crosshair on baseline origin (0, 0).
    final crossPaint = Paint()
      ..color = palette.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = (1.15 * invZoom).clamp(0.7, 1.8)
      ..isAntiAlias = true;
    canvas.drawLine(
      const Offset(-9.0, 0.0),
      const Offset(9.0, 0.0),
      crossPaint,
    );
    canvas.drawLine(
      const Offset(0.0, -11.0),
      const Offset(0.0, 0.0),
      crossPaint,
    );
    canvas.drawCircle(Offset.zero, 3.2, crossPaint);
  }

  void _paintBodyFillAndBorder(
    Canvas canvas, {
    required ui.Path bodyPath,
    required List<ui.Path> outlinePaths,
    required _GeometryPalette palette,
    required double invZoom,
  }) {
    // Soft translucent drop shadow.
    canvas.save();
    canvas.translate(0.0, 2.0);
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = palette.shadow
        ..style = PaintingStyle.fill
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0),
    );
    canvas.restore();

    // Translucent frosted body fill.
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = palette.bodyFill
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Crisp 1px drafting border around outer & cutout edges.
    final borderPaint = Paint()
      ..color = palette.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = (1.0 * invZoom).clamp(0.7, 1.6)
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final path in outlinePaths) {
      canvas.drawPath(path, borderPaint);
    }
  }

  Offset _angleBadgeCenterPage(GeometryToolState state) {
    if (state.type == GeometryToolType.protractor) {
      final local = Vec2(0.0, -state.radiusPt * 0.34);
      final p = RulerEngine.localToPage(local, state);
      return Offset(p.x, p.y);
    }
    return Offset(state.center.x, state.center.y);
  }

  void _paintAngleBadge(
    Canvas canvas, {
    required Offset center,
    required double angleRad,
    required double angleDeg,
    required _GeometryPalette palette,
    required double invZoom,
  }) {
    final isCardinal = RulerEngine.isAtCardinalAngle(angleRad);
    final roundedDeg = RulerEngine.normalizeAngleDeg(angleDeg.roundToDouble())
        .round();
    final text = formatDeg('$roundedDeg');

    final fontSize = (10.5 * invZoom).clamp(7.5, 16.0);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: isCardinal ? Colors.white : palette.badgeText,
          fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final padX = (6.5 * invZoom).clamp(4.0, 11.0);
    final padY = (3.0 * invZoom).clamp(2.0, 6.0);
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + padX * 2.0,
      height: tp.height + padY * 2.0,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular((rect.height * 0.5).clamp(5.0, 14.0)),
    );

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isCardinal ? palette.cardinalFill : palette.badgeBg
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isCardinal ? palette.cardinalBorder : palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.1 * invZoom).clamp(0.7, 1.8)
        ..isAntiAlias = true,
    );
    tp.paint(
      canvas,
      Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
    );
  }

  void _paintActiveSnapFeedback(
    Canvas canvas, {
    required Size size,
    required GeometryToolState state,
    required GeometrySnapReadout readout,
    required _GeometryPalette palette,
    required double invZoom,
  }) {
    final lock = readout.lock;
    final anchor = Offset(lock.anchorPoint.x, lock.anchorPoint.y);
    final current = Offset(readout.currentPoint.x, readout.currentPoint.y);

    final glowPaint = Paint()
      ..color = palette.accent.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (6.0 * invZoom).clamp(3.0, 11.0)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final linePaint = Paint()
      ..color = palette.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = (2.0 * invZoom).clamp(1.1, 3.6)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final spanPaint = Paint()
      ..color = palette.cardinalFill
      ..style = PaintingStyle.stroke
      ..strokeWidth = (2.8 * invZoom).clamp(1.5, 4.8)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    String? readoutLabel;

    if (lock.kind == GeometrySnapKind.segment) {
      GeometrySegment? target;
      for (final seg in RulerEngine.segmentsFor(state)) {
        if (seg.edgeIndex == lock.edgeIndex) {
          target = seg;
          break;
        }
      }
      if (target != null) {
        final s = Offset(target.start.x, target.start.y);
        final e = Offset(target.end.x, target.end.y);
        canvas.drawLine(s, e, glowPaint);
        canvas.drawLine(s, e, linePaint);
      }

      // Highlighted active span from anchor to current point.
      canvas.drawLine(anchor, current, spanPaint);

      final distCm = readout.distanceCm;
      if (distCm != null) {
        readoutLabel = formatCm(distCm.toStringAsFixed(1));
      }
    } else {
      // Protractor arc snap highlight.
      canvas.save();
      canvas.translate(state.center.x, state.center.y);
      canvas.rotate(state.angleRad);
      final arcRect = Rect.fromCircle(
        center: Offset.zero,
        radius: state.radiusPt,
      );
      canvas.drawArc(arcRect, 0.0, -math.pi, false, glowPaint);

      final currDeg = readout.angleDeg;
      final startDeg = lock.anchorAngleDeg ?? currDeg;
      if (startDeg != null && currDeg != null) {
        final startRad = -startDeg * math.pi / 180.0;
        final sweepRad = -(currDeg - startDeg) * math.pi / 180.0;
        canvas.drawArc(arcRect, startRad, sweepRad, false, spanPaint);

        // Subtle radial angle rays from protractor center.
        final rayPaint = Paint()
          ..color = palette.accent.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.1 * invZoom).clamp(0.7, 2.0)
          ..isAntiAlias = true;
        final aTheta = startDeg * math.pi / 180.0;
        final cTheta = currDeg * math.pi / 180.0;
        canvas.drawLine(
          Offset.zero,
          Offset(
            math.cos(aTheta) * state.radiusPt,
            -math.sin(aTheta) * state.radiusPt,
          ),
          rayPaint,
        );
        canvas.drawLine(
          Offset.zero,
          Offset(
            math.cos(cTheta) * state.radiusPt,
            -math.sin(cTheta) * state.radiusPt,
          ),
          rayPaint,
        );
      }
      canvas.restore();

      final sweep = readout.sweepAngleDeg;
      final angle = readout.angleDeg;
      final displayDeg = (sweep != null && sweep >= 0.05) ? sweep : angle;
      if (displayDeg != null) {
        readoutLabel = formatDeg(displayDeg.toStringAsFixed(1));
      }
    }

    // Anchor and live pen-tip indicator dots.
    final dotR = (3.4 * invZoom).clamp(2.0, 6.0);
    final dotFill = Paint()
      ..color = palette.cardinalFill
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final dotStroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = (1.2 * invZoom).clamp(0.7, 2.2)
      ..isAntiAlias = true;

    canvas.drawCircle(anchor, dotR, dotFill);
    canvas.drawCircle(anchor, dotR, dotStroke);
    canvas.drawCircle(current, dotR, dotFill);
    canvas.drawCircle(current, dotR, dotStroke);

    if (readoutLabel != null) {
      _paintMeasurementPill(
        canvas,
        pageSize: size,
        point: current,
        toolCenter: Offset(state.center.x, state.center.y),
        label: readoutLabel,
        palette: palette,
        invZoom: invZoom,
      );
    }
  }

  void _paintMeasurementPill(
    Canvas canvas, {
    required Size pageSize,
    required Offset point,
    required Offset toolCenter,
    required String label,
    required _GeometryPalette palette,
    required double invZoom,
  }) {
    final fontSize = (11.5 * invZoom).clamp(7.5, 18.0);
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final padX = (8.0 * invZoom).clamp(4.5, 14.0);
    final padY = (4.0 * invZoom).clamp(2.5, 7.5);
    final pillW = tp.width + padX * 2.0;
    final pillH = tp.height + padY * 2.0;

    // Offset away from the tool body so the pill never obscures the active edge.
    final away = point - toolCenter;
    final awayLen = away.distance;
    final dir = awayLen > 1e-3 ? away / awayLen : const Offset(0.0, -1.0);
    final offsetDist = (24.0 * invZoom).clamp(14.0, 38.0);
    final margin = (6.0 * invZoom).clamp(3.0, 10.0);

    final rawCenter = point + dir * offsetDist;
    final minX = pillW * 0.5 + margin;
    final maxX = math.max(minX, pageSize.width - pillW * 0.5 - margin);
    final minY = pillH * 0.5 + margin;
    final maxY = math.max(minY, pageSize.height - pillH * 0.5 - margin);
    final pillCenter = Offset(
      rawCenter.dx.clamp(minX, maxX).toDouble(),
      rawCenter.dy.clamp(minY, maxY).toDouble(),
    );

    final pillRect = Rect.fromCenter(
      center: pillCenter,
      width: pillW,
      height: pillH,
    );
    final pillRRect = RRect.fromRectAndRadius(
      pillRect,
      Radius.circular((pillH * 0.5).clamp(6.0, 16.0)),
    );

    canvas.drawRRect(
      pillRRect,
      Paint()
        ..color = const Color(0xFF0F172A).withValues(alpha: 0.94)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawRRect(
      pillRRect,
      Paint()
        ..color = palette.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.3 * invZoom).clamp(0.8, 2.4)
        ..isAntiAlias = true,
    );
    tp.paint(
      canvas,
      Offset(pillCenter.dx - tp.width * 0.5, pillCenter.dy - tp.height * 0.5),
    );
  }

  Paint _tickPaint(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width.clamp(0.55, 2.0)
    ..strokeCap = StrokeCap.butt
    ..isAntiAlias = true;

  void _drawSmallLabel(
    Canvas canvas, {
    required String text,
    required Offset center,
    required Color color,
    required double fontSize,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
          color: color,
          fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
    );
  }

  @override
  bool shouldRepaint(covariant GeometryToolPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.isDarkBackground != isDarkBackground ||
      oldDelegate.readZoom != readZoom ||
      oldDelegate.formatCm != formatCm ||
      oldDelegate.formatDeg != formatDeg;
}

final class _GeometryPalette {
  const _GeometryPalette({
    required this.bodyFill,
    required this.border,
    required this.shadow,
    required this.guideLine,
    required this.majorTick,
    required this.midTick,
    required this.minorTick,
    required this.label,
    required this.subtleLabel,
    required this.badgeBg,
    required this.badgeText,
    required this.accent,
    required this.cardinalFill,
    required this.cardinalBorder,
  });

  factory _GeometryPalette.forSurface({required bool isDark}) {
    if (isDark) {
      return _GeometryPalette(
        bodyFill: const Color(0xFF1E293B).withValues(alpha: 0.80),
        border: const Color(0xFF94A3B8).withValues(alpha: 0.72),
        shadow: Colors.black.withValues(alpha: 0.42),
        guideLine: const Color(0xFF64748B).withValues(alpha: 0.35),
        majorTick: const Color(0xFFF8FAFC).withValues(alpha: 0.92),
        midTick: const Color(0xFFCBD5E1).withValues(alpha: 0.74),
        minorTick: const Color(0xFF94A3B8).withValues(alpha: 0.52),
        label: const Color(0xFFE2E8F0),
        subtleLabel: const Color(0xFF94A3B8),
        badgeBg: const Color(0xFF0F172A).withValues(alpha: 0.90),
        badgeText: const Color(0xFFF1F5F9),
        accent: const Color(0xFF60A5FA),
        cardinalFill: const Color(0xFF10B981),
        cardinalBorder: const Color(0xFF6EE7B7),
      );
    }
    return _GeometryPalette(
      bodyFill: const Color(0xFFF1F5F9).withValues(alpha: 0.84),
      border: const Color(0xFF475569).withValues(alpha: 0.72),
      shadow: Colors.black.withValues(alpha: 0.14),
      guideLine: const Color(0xFF94A3B8).withValues(alpha: 0.40),
      majorTick: const Color(0xFF0F172A).withValues(alpha: 0.90),
      midTick: const Color(0xFF334155).withValues(alpha: 0.72),
      minorTick: const Color(0xFF64748B).withValues(alpha: 0.54),
      label: const Color(0xFF1E293B),
      subtleLabel: const Color(0xFF475569),
      badgeBg: Colors.white.withValues(alpha: 0.92),
      badgeText: const Color(0xFF0F172A),
      accent: const Color(0xFF2563EB),
      cardinalFill: const Color(0xFF059669),
      cardinalBorder: const Color(0xFF34D399),
    );
  }

  final Color bodyFill;
  final Color border;
  final Color shadow;
  final Color guideLine;
  final Color majorTick;
  final Color midTick;
  final Color minorTick;
  final Color label;
  final Color subtleLabel;
  final Color badgeBg;
  final Color badgeText;
  final Color accent;
  final Color cardinalFill;
  final Color cardinalBorder;
}
