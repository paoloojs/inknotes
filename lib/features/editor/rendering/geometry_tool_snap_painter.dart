// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../state/tools/geometry_tool_controller.dart';
import 'geometry_tool_palette.dart';

/// Pure-vector helpers painting angle readout badges, magnetic snap feedback
/// highlights, and measurement pills for [GeometryToolPainter] with guaranteed
/// [TextPainter] disposal.
abstract final class GeometryToolSnapPainter {
  static void withTextPainter({
    required String text,
    required double fontSize,
    required Color color,
    bool bold = false,
    required void Function(TextPainter tp) paint,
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
    );
    try {
      tp.layout();
      paint(tp);
    } finally {
      tp.dispose();
    }
  }

  static void paintAngleBadge(
    Canvas canvas, {
    required Offset center,
    required double angleRad,
    required double angleDeg,
    required GeometryToolPalette palette,
    required double invZoom,
    required String Function(String value) formatDeg,
  }) {
    final isCardinal = RulerEngine.isAtCardinalAngle(angleRad);
    final roundedDeg = RulerEngine.normalizeAngleDeg(angleDeg.roundToDouble())
        .round();
    final text = formatDeg('$roundedDeg');

    final fontSize = (10.5 * invZoom).clamp(7.5, 16.0);
    withTextPainter(
      text: text,
      fontSize: fontSize,
      color: isCardinal ? Colors.white : palette.badgeText,
      bold: true,
      paint: (tp) {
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
      },
    );
  }

  static void paintActiveSnapFeedback(
    Canvas canvas, {
    required Size size,
    required GeometryToolState state,
    required GeometrySnapReadout readout,
    required GeometryToolPalette palette,
    required double invZoom,
    required bool unbounded,
    required String Function(String value) formatCm,
    required String Function(String value) formatDeg,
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

      canvas.drawLine(anchor, current, spanPaint);

      final distCm = readout.distanceCm;
      if (distCm != null) {
        readoutLabel = formatCm(distCm.toStringAsFixed(1));
      }
    } else {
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
        unbounded: unbounded,
      );
    }
  }

  static void _paintMeasurementPill(
    Canvas canvas, {
    required Size pageSize,
    required Offset point,
    required Offset toolCenter,
    required String label,
    required GeometryToolPalette palette,
    required double invZoom,
    required bool unbounded,
  }) {
    final fontSize = (11.5 * invZoom).clamp(7.5, 18.0);
    withTextPainter(
      text: label,
      fontSize: fontSize,
      color: Colors.white,
      bold: true,
      paint: (tp) {
        final padX = (8.0 * invZoom).clamp(4.5, 14.0);
        final padY = (4.0 * invZoom).clamp(2.5, 7.5);
        final pillW = tp.width + padX * 2.0;
        final pillH = tp.height + padY * 2.0;

        final away = point - toolCenter;
        final awayLen = away.distance;
        final dir = awayLen > 1e-3 ? away / awayLen : const Offset(0.0, -1.0);
        final offsetDist = (24.0 * invZoom).clamp(14.0, 38.0);
        final margin = (6.0 * invZoom).clamp(3.0, 10.0);

        final rawCenter = point + dir * offsetDist;
        final Offset pillCenter;
        if (unbounded) {
          pillCenter = Offset(
            rawCenter.dx.isFinite ? rawCenter.dx : point.dx,
            rawCenter.dy.isFinite ? rawCenter.dy : point.dy,
          );
        } else {
          final minX = pillW * 0.5 + margin;
          final maxX = math.max(minX, pageSize.width - pillW * 0.5 - margin);
          final minY = pillH * 0.5 + margin;
          final maxY = math.max(minY, pageSize.height - pillH * 0.5 - margin);
          pillCenter = Offset(
            rawCenter.dx.clamp(minX, maxX).toDouble(),
            rawCenter.dy.clamp(minY, maxY).toDouble(),
          );
        }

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
          Offset(
            pillCenter.dx - tp.width * 0.5,
            pillCenter.dy - tp.height * 0.5,
          ),
        );
      },
    );
  }
}
