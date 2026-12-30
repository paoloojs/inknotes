// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Flutter `Canvas` glyph measurer and vector drawing helpers (stretchy
/// delimiters, mathematical over-accents, and radical outlines) used by
/// [LatexCanvasRenderer].
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/latex_engine.dart';
import '../../domain/latex_layout/latex_layout_engine.dart';

/// Flutter [TextPainter]-backed implementation of [LatexGlyphMeasurer].
///
/// Caches the laid-out [TextPainter] in [LatexMeasuredGlyph.payload] so
/// [LatexCanvasRenderer] paints each run without re-running paragraph layout.
final class FlutterLatexGlyphMeasurer implements LatexGlyphMeasurer {
  const FlutterLatexGlyphMeasurer({required this.color});

  static const String mathFontFamily = 'InkNotesMath';
  static const List<String> mathFontFallback = <String>[
    'Georgia',
    'Times New Roman',
    'DejaVu Serif',
    'Noto Serif',
    'serif',
  ];

  final Color color;

  @override
  LatexMeasuredGlyph measureText(
    LatexTextNode node, {
    required double fontSize,
    bool isStackedLimitBase = false,
  }) {
    final style = TextStyle(
      fontFamily: mathFontFamily,
      fontFamilyFallback: mathFontFallback,
      fontSize: fontSize,
      fontStyle: node.isMathItalic ? FontStyle.italic : FontStyle.normal,
      fontWeight: FontWeight.w400,
      color: color,
      height: 1.0,
    );

    final painter = TextPainter(
      text: TextSpan(text: node.text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();

    final rawBaseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final ascent = rawBaseline.isFinite && rawBaseline > 0.0
        ? rawBaseline
        : painter.height * 0.78;
    final descent = math.max(0.0, painter.height - ascent);

    return LatexMeasuredGlyph(
      width: painter.width,
      ascent: ascent,
      descent: descent,
      payload: painter,
    );
  }
}

/// Vector drawing primitives for Flutter `Canvas` LaTeX decorations (delimiters,
/// accents, and radical hooks/overbars).
abstract final class LatexCanvasGlyphs {
  /// Paints the radical hook and overbar of [box] onto [canvas].
  static void paintSqrtOutline(
    Canvas canvas,
    LatexSqrtBox box, {
    required Offset baselineOrigin,
    required Color color,
  }) {
    final rx = baselineOrigin.dx + box.indexExtraLeft;
    final topY = baselineOrigin.dy - box.radTopOffset;
    final bottomY = baselineOrigin.dy + box.radBottomOffset;
    final midY =
        baselineOrigin.dy -
        math.max(
          box.fontSize * 0.24,
          (box.radTopOffset - box.radBottomOffset) * 0.35,
        );

    final path = Path()
      ..moveTo(rx, midY + box.fontSize * 0.04)
      ..lineTo(rx + box.hookLead, midY - box.fontSize * 0.03)
      ..lineTo(rx + box.hookLead + box.hookDrop, bottomY)
      ..lineTo(rx + box.radicalW, topY)
      ..lineTo(
        rx +
            box.radicalW +
            box.innerLeftPad +
            box.radicand.width +
            box.rightPad * 0.85,
        topY,
      );

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = box.strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.miter
      ..strokeMiterLimit = 4.0
      ..isAntiAlias = true;
    canvas.drawPath(path, strokePaint);
  }

  /// Paints a height-matched stretchy mathematical delimiter spanning [rect].
  static void paintDelimiter(
    Canvas canvas, {
    required String symbol,
    required Rect rect,
    required Color color,
    required double fontSize,
  }) {
    final strokeW = math.max(1.1, fontSize * 0.065);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final l = rect.left + strokeW * 0.5;
    final r = rect.right - strokeW * 0.5;
    final t = rect.top + strokeW * 0.5;
    final b = rect.bottom - strokeW * 0.5;
    final midY = (t + b) * 0.5;
    final midX = (l + r) * 0.5;
    final h = b - t;

    switch (symbol) {
      case '(':
        final path = Path()
          ..moveTo(r, t)
          ..cubicTo(l, t + h * 0.22, l, b - h * 0.22, r, b);
        canvas.drawPath(path, paint);
      case ')':
        final path = Path()
          ..moveTo(l, t)
          ..cubicTo(r, t + h * 0.22, r, b - h * 0.22, l, b);
        canvas.drawPath(path, paint);
      case '[':
        final path = Path()
          ..moveTo(r, t)
          ..lineTo(l + (r - l) * 0.22, t)
          ..lineTo(l + (r - l) * 0.22, b)
          ..lineTo(r, b);
        canvas.drawPath(path, paint);
      case ']':
        final path = Path()
          ..moveTo(l, t)
          ..lineTo(r - (r - l) * 0.22, t)
          ..lineTo(r - (r - l) * 0.22, b)
          ..lineTo(l, b);
        canvas.drawPath(path, paint);
      case '{':
        final path = Path()
          ..moveTo(r, t)
          ..cubicTo(midX, t, midX, midY - h * 0.08, midX, midY - h * 0.06)
          ..quadraticBezierTo(midX, midY, l, midY)
          ..quadraticBezierTo(midX, midY, midX, midY + h * 0.06)
          ..cubicTo(midX, midY + h * 0.08, midX, b, r, b);
        canvas.drawPath(path, paint);
      case '}':
        final path = Path()
          ..moveTo(l, t)
          ..cubicTo(midX, t, midX, midY - h * 0.08, midX, midY - h * 0.06)
          ..quadraticBezierTo(midX, midY, r, midY)
          ..quadraticBezierTo(midX, midY, midX, midY + h * 0.06)
          ..cubicTo(midX, midY + h * 0.08, midX, b, l, b);
        canvas.drawPath(path, paint);
      case '|':
        canvas.drawLine(Offset(midX, t), Offset(midX, b), paint);
      case '||' || '‖' || '∥':
        final offset = math.max(1.6, (r - l) * 0.22);
        canvas.drawLine(
          Offset(midX - offset, t),
          Offset(midX - offset, b),
          paint,
        );
        canvas.drawLine(
          Offset(midX + offset, t),
          Offset(midX + offset, b),
          paint,
        );
      case '⟨' || '<':
        final path = Path()
          ..moveTo(r, t)
          ..lineTo(l, midY)
          ..lineTo(r, b);
        canvas.drawPath(path, paint);
      case '⟩' || '>':
        final path = Path()
          ..moveTo(l, t)
          ..lineTo(r, midY)
          ..lineTo(l, b);
        canvas.drawPath(path, paint);
      default:
        final tp = TextPainter(
          text: TextSpan(
            text: symbol,
            style: TextStyle(
              fontFamily: FlutterLatexGlyphMeasurer.mathFontFamily,
              fontFamilyFallback: FlutterLatexGlyphMeasurer.mathFontFallback,
              fontSize: fontSize,
              color: color,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        );
        try {
          tp.layout();
          if (tp.height > 0.0) {
            final sy = (rect.height / tp.height).clamp(0.8, 3.0);
            canvas.save();
            canvas.translate(rect.center.dx, rect.center.dy);
            canvas.scale(1.0, sy);
            tp.paint(canvas, Offset(-tp.width * 0.5, -tp.height * 0.5));
            canvas.restore();
          }
        } finally {
          tp.dispose();
        }
    }
  }

  /// Paints the vector over-accent decoration of [box] onto [canvas].
  static void paintAccentDecoration(
    Canvas canvas,
    LatexAccentBox box, {
    required Offset baselineOrigin,
    required Color color,
  }) {
    final centerX = baselineOrigin.dx + box.width * 0.5;
    final accentBottomY = baselineOrigin.dy - box.body.ascent - box.accentGap;
    final accentTopY = accentBottomY - box.accentHeight;
    final accentMidY = (accentTopY + accentBottomY) * 0.5;
    final strokeW = math.max(1.0, box.fontSize * 0.058);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (box.kind) {
      case LatexAccentKind.vec:
        final arrowW = math.max(box.fontSize * 0.48, box.width * 0.88);
        final x0 = centerX - arrowW * 0.5;
        final x1 = centerX + arrowW * 0.5;
        final headLen = math.min(
          arrowW * 0.38,
          math.max(2.6, box.fontSize * 0.16),
        );
        final headHalfH = math.max(1.8, box.accentHeight * 0.44);
        canvas.drawLine(
          Offset(x0, accentMidY),
          Offset(x1, accentMidY),
          strokePaint,
        );
        final headPath = Path()
          ..moveTo(x1 - headLen, accentMidY - headHalfH)
          ..lineTo(x1, accentMidY)
          ..lineTo(x1 - headLen, accentMidY + headHalfH);
        canvas.drawPath(headPath, strokePaint);

      case LatexAccentKind.hat:
        final hatW = math.max(box.fontSize * 0.38, box.width * 0.80);
        final x0 = centerX - hatW * 0.5;
        final x1 = centerX + hatW * 0.5;
        final hatPath = Path()
          ..moveTo(x0, accentBottomY)
          ..lineTo(centerX, accentTopY)
          ..lineTo(x1, accentBottomY);
        canvas.drawPath(hatPath, strokePaint);

      case LatexAccentKind.overline:
        canvas.drawLine(
          Offset(baselineOrigin.dx, accentMidY),
          Offset(baselineOrigin.dx + box.width, accentMidY),
          strokePaint,
        );

      case LatexAccentKind.bar:
        final barW = math.max(box.fontSize * 0.34, box.width * 0.68);
        canvas.drawLine(
          Offset(centerX - barW * 0.5, accentMidY),
          Offset(centerX + barW * 0.5, accentMidY),
          strokePaint,
        );

      case LatexAccentKind.dot:
        final r = math.max(1.1, box.fontSize * 0.065);
        canvas.drawCircle(Offset(centerX, accentMidY), r, fillPaint);

      case LatexAccentKind.ddot:
        final r = math.max(1.05, box.fontSize * 0.06);
        final dx = math.max(r * 2.1, box.fontSize * 0.13);
        canvas.drawCircle(Offset(centerX - dx, accentMidY), r, fillPaint);
        canvas.drawCircle(Offset(centerX + dx, accentMidY), r, fillPaint);

      case LatexAccentKind.tilde:
        final tildeW = math.max(box.fontSize * 0.42, box.width * 0.80);
        final x0 = centerX - tildeW * 0.5;
        final x1 = centerX + tildeW * 0.5;
        final amp = math.max(1.6, box.accentHeight * 0.48);
        final tildePath = Path()
          ..moveTo(x0, accentMidY + amp * 0.25)
          ..cubicTo(
            x0 + tildeW * 0.25,
            accentMidY - amp * 1.55,
            x0 + tildeW * 0.75,
            accentMidY + amp * 1.55,
            x1,
            accentMidY - amp * 0.25,
          );
        canvas.drawPath(tildePath, strokePaint);
    }
  }
}
