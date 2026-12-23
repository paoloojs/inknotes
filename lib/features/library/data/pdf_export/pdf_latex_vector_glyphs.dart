// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:pdf/pdf.dart';

/// Pure-vector PDF stroke glyph definitions for non-WinAnsi mathematical
/// operators & symbols (`∑`, `∏`, `∫`, `∬`, `∮`, `∞`, `≤`, `≥`, `≠`, `≈`,
/// `→`, `←`, `↔`, `⇒`, `⇔`, `√`, `Δ`, `∇`, `π`, `θ`, `∅`, `⊥`, `∠`, `∈`,
/// `∉`, `∪`, `∩`, `⊂`, `⊆`, `∀`, `∃`, and blackboard-bold `ℝ`, `ℕ`, `ℤ`,
/// `ℚ`, `ℂ`, `ℍ`, `ℙ`).
abstract final class PdfLatexVectorGlyphs {
  static const Set<String> _supported = <String>{
    '∑',
    '∏',
    '∫',
    '∬',
    '∮',
    '∞',
    '≤',
    '≥',
    '≠',
    '≈',
    '→',
    '←',
    '↔',
    '⇒',
    '⇔',
    '√',
    'Δ',
    '∇',
    'π',
    'θ',
    '∅',
    '⊥',
    '∠',
    '∈',
    '∉',
    '∪',
    '∩',
    '⊂',
    '⊆',
    '∀',
    '∃',
    'ℝ',
    'ℕ',
    'ℤ',
    'ℚ',
    'ℂ',
    'ℍ',
    'ℙ',
  };

  static bool isSupported(String symbol) => _supported.contains(symbol);

  /// Returns `(widthFactor, ascentFactor, descentFactor)` relative to `fontSize`.
  static (double widthFactor, double ascentFactor, double descentFactor)
  metricsFor(String symbol) {
    return switch (symbol) {
      '∑' || '∏' => (0.78, 0.90, 0.28),
      '∫' => (0.48, 0.96, 0.34),
      '∬' => (0.82, 0.96, 0.34),
      '∮' => (0.60, 0.96, 0.34),
      'ℝ' || 'ℕ' || 'ℤ' || 'ℚ' || 'ℂ' || 'ℍ' || 'ℙ' => (0.72, 0.78, 0.12),
      '∞' => (0.90, 0.56, 0.14),
      '→' || '←' || '↔' || '⇒' || '⇔' => (0.88, 0.62, 0.16),
      '≤' || '≥' || '≠' || '≈' => (0.64, 0.68, 0.18),
      '√' => (0.66, 0.80, 0.18),
      'Δ' || '∇' || '∀' || '∃' => (0.72, 0.76, 0.12),
      'π' || 'θ' => (0.58, 0.62, 0.14),
      _ => (0.64, 0.68, 0.16),
    };
  }

  /// Paints vector paths for [symbol] onto [canvas].
  static void paint(
    PdfGraphics canvas, {
    required String symbol,
    required double fontSize,
    required double width,
    required double ascent,
    required double descent,
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final l = originX + width * 0.08;
    final r = originX + width * 0.92;
    final t = baselineTopDownY - ascent * 0.88;
    final b = baselineTopDownY + descent * 0.55;
    final mx = (l + r) * 0.5;
    final my = (t + b) * 0.5;
    final w = r - l;
    final h = b - t;
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(math.max(0.8, fontSize * 0.068));
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    switch (symbol) {
      case '∑':
        canvas.moveTo(r, py(t + h * 0.12));
        canvas.lineTo(r, py(t));
        canvas.lineTo(l, py(t));
        canvas.lineTo(l + w * 0.54, py(my));
        canvas.lineTo(l, py(b));
        canvas.lineTo(r, py(b));
        canvas.lineTo(r, py(b - h * 0.12));
        canvas.strokePath();
      case '∏':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.moveTo(l + w * 0.22, py(t));
        canvas.lineTo(l + w * 0.22, py(b));
        canvas.moveTo(r - w * 0.22, py(t));
        canvas.lineTo(r - w * 0.22, py(b));
        canvas.strokePath();
      case '∫':
        _paintIntegral(canvas, l, r, t, b, py);
      case '∬':
        final halfW = w * 0.44;
        _paintIntegral(canvas, l, l + halfW, t, b, py);
        _paintIntegral(canvas, r - halfW, r, t, b, py);
      case '∮':
        _paintIntegral(canvas, l, r, t, b, py);
        final loopR = math.min(w * 0.30, fontSize * 0.16);
        canvas.drawEllipse(mx, py(my), loopR, loopR);
        canvas.strokePath();
      case '∞':
        final cy = baselineTopDownY - fontSize * 0.26;
        final rx = w * 0.25;
        final ry = fontSize * 0.20;
        canvas.drawEllipse(mx - rx, py(cy), rx, ry);
        canvas.drawEllipse(mx + rx, py(cy), rx, ry);
        canvas.strokePath();
      case '≤':
        final yTop = baselineTopDownY - fontSize * 0.56;
        final yMid = baselineTopDownY - fontSize * 0.34;
        final yBot = baselineTopDownY - fontSize * 0.12;
        final yBar = baselineTopDownY + fontSize * 0.04;
        canvas.moveTo(r, py(yTop));
        canvas.lineTo(l, py(yMid));
        canvas.lineTo(r, py(yBot));
        canvas.moveTo(l, py(yBar));
        canvas.lineTo(r, py(yBar));
        canvas.strokePath();
      case '≥':
        final yTop = baselineTopDownY - fontSize * 0.56;
        final yMid = baselineTopDownY - fontSize * 0.34;
        final yBot = baselineTopDownY - fontSize * 0.12;
        final yBar = baselineTopDownY + fontSize * 0.04;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(r, py(yMid));
        canvas.lineTo(l, py(yBot));
        canvas.moveTo(l, py(yBar));
        canvas.lineTo(r, py(yBar));
        canvas.strokePath();
      case '≠':
        final y1 = baselineTopDownY - fontSize * 0.40;
        final y2 = baselineTopDownY - fontSize * 0.18;
        canvas.moveTo(l, py(y1));
        canvas.lineTo(r, py(y1));
        canvas.moveTo(l, py(y2));
        canvas.lineTo(r, py(y2));
        canvas.moveTo(l + w * 0.20, py(baselineTopDownY + fontSize * 0.02));
        canvas.lineTo(r - w * 0.20, py(baselineTopDownY - fontSize * 0.58));
        canvas.strokePath();
      case '≈':
        for (final offset in <double>[0.40, 0.18]) {
          final cy = baselineTopDownY - fontSize * offset;
          final amp = fontSize * 0.08;
          canvas.moveTo(l, py(cy));
          canvas.curveTo(
            l + w * 0.25,
            py(cy - amp * 2.0),
            l + w * 0.35,
            py(cy - amp * 2.0),
            mx,
            py(cy),
          );
          canvas.curveTo(
            r - w * 0.35,
            py(cy + amp * 2.0),
            r - w * 0.25,
            py(cy + amp * 2.0),
            r,
            py(cy),
          );
        }
        canvas.strokePath();
      case '→':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.18;
        canvas.moveTo(l, py(cy));
        canvas.lineTo(r, py(cy));
        canvas.moveTo(r - head, py(cy - head * 0.8));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.8));
        canvas.strokePath();
      case '←':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.18;
        canvas.moveTo(r, py(cy));
        canvas.lineTo(l, py(cy));
        canvas.moveTo(l + head, py(cy - head * 0.8));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.8));
        canvas.strokePath();
      case '↔':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.16;
        canvas.moveTo(l, py(cy));
        canvas.lineTo(r, py(cy));
        canvas.moveTo(l + head, py(cy - head * 0.8));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.8));
        canvas.moveTo(r - head, py(cy - head * 0.8));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.8));
        canvas.strokePath();
      case '⇒':
        final cy = baselineTopDownY - fontSize * 0.28;
        final sep = fontSize * 0.08;
        final head = fontSize * 0.20;
        canvas.moveTo(l, py(cy - sep));
        canvas.lineTo(r - head * 0.45, py(cy - sep));
        canvas.moveTo(l, py(cy + sep));
        canvas.lineTo(r - head * 0.45, py(cy + sep));
        canvas.moveTo(r - head, py(cy - head * 0.95));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.95));
        canvas.strokePath();
      case '⇔':
        final cy = baselineTopDownY - fontSize * 0.28;
        final sep = fontSize * 0.08;
        final head = fontSize * 0.18;
        canvas.moveTo(l + head * 0.45, py(cy - sep));
        canvas.lineTo(r - head * 0.45, py(cy - sep));
        canvas.moveTo(l + head * 0.45, py(cy + sep));
        canvas.lineTo(r - head * 0.45, py(cy + sep));
        canvas.moveTo(l + head, py(cy - head * 0.9));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.9));
        canvas.moveTo(r - head, py(cy - head * 0.9));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.9));
        canvas.strokePath();
      case '√':
        canvas.moveTo(l, py(my));
        canvas.lineTo(l + w * 0.22, py(my));
        canvas.lineTo(l + w * 0.46, py(b));
        canvas.lineTo(r, py(t));
        canvas.strokePath();
      case 'Δ':
        canvas.moveTo(mx, py(t));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.closePath();
        canvas.strokePath();
      case '∇':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.lineTo(mx, py(baselineTopDownY));
        canvas.closePath();
        canvas.strokePath();
      case 'π':
        final yTop = baselineTopDownY - fontSize * 0.48;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(r, py(yTop));
        canvas.moveTo(l + w * 0.26, py(yTop));
        canvas.lineTo(l + w * 0.22, py(baselineTopDownY));
        canvas.moveTo(r - w * 0.26, py(yTop));
        canvas.lineTo(r - w * 0.24, py(baselineTopDownY));
        canvas.strokePath();
      case 'θ':
        final cy = baselineTopDownY - fontSize * 0.30;
        final rx = w * 0.40;
        final ry = fontSize * 0.32;
        canvas.drawEllipse(mx, py(cy), rx, ry);
        canvas.moveTo(mx - rx, py(cy));
        canvas.lineTo(mx + rx, py(cy));
        canvas.strokePath();
      case '∅':
        final cy = baselineTopDownY - fontSize * 0.30;
        final rad = math.min(w * 0.38, fontSize * 0.28);
        canvas.drawEllipse(mx, py(cy), rad, rad);
        canvas.moveTo(mx - rad * 1.1, py(cy + rad * 1.1));
        canvas.lineTo(mx + rad * 1.1, py(cy - rad * 1.1));
        canvas.strokePath();
      case '⊥':
        canvas.moveTo(l, py(baselineTopDownY));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.moveTo(mx, py(baselineTopDownY));
        canvas.lineTo(mx, py(t));
        canvas.strokePath();
      case '∠':
        canvas.moveTo(r, py(t));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.strokePath();
      case '∈' || '∉':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        final cy = (yTop + yBot) * 0.5;
        canvas.moveTo(r, py(yTop));
        canvas.curveTo(l, py(yTop), l, py(yBot), r, py(yBot));
        canvas.moveTo(l + w * 0.10, py(cy));
        canvas.lineTo(r, py(cy));
        if (symbol == '∉') {
          canvas.moveTo(l + w * 0.20, py(yBot + fontSize * 0.08));
          canvas.lineTo(r - w * 0.15, py(yTop - fontSize * 0.08));
        }
        canvas.strokePath();
      case '∪':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(l, py(yBot - fontSize * 0.14));
        canvas.curveTo(
          l,
          py(yBot + fontSize * 0.06),
          r,
          py(yBot + fontSize * 0.06),
          r,
          py(yBot - fontSize * 0.14),
        );
        canvas.lineTo(r, py(yTop));
        canvas.strokePath();
      case '∩':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        canvas.moveTo(l, py(yBot));
        canvas.lineTo(l, py(yTop + fontSize * 0.14));
        canvas.curveTo(
          l,
          py(yTop - fontSize * 0.06),
          r,
          py(yTop - fontSize * 0.06),
          r,
          py(yTop + fontSize * 0.14),
        );
        canvas.lineTo(r, py(yBot));
        canvas.strokePath();
      case '⊂' || '⊆':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.12;
        canvas.moveTo(r, py(yTop));
        canvas.curveTo(l, py(yTop), l, py(yBot), r, py(yBot));
        if (symbol == '⊆') {
          final yBar = baselineTopDownY + fontSize * 0.04;
          canvas.moveTo(l, py(yBar));
          canvas.lineTo(r, py(yBar));
        }
        canvas.strokePath();
      case '∀':
        canvas.moveTo(l, py(t));
        canvas.lineTo(mx, py(baselineTopDownY));
        canvas.lineTo(r, py(t));
        canvas.moveTo(l + w * 0.22, py(my));
        canvas.lineTo(r - w * 0.22, py(my));
        canvas.strokePath();
      case '∃':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.moveTo(l + w * 0.10, py(my));
        canvas.lineTo(r, py(my));
        canvas.strokePath();
      case 'ℝ':
        final stem2 = l + w * 0.19;
        final baseY = baselineTopDownY;
        final bowlBot = t + (baseY - t) * 0.52;
        canvas.moveTo(l, py(t));
        canvas.lineTo(l, py(baseY));
        canvas.moveTo(stem2, py(t));
        canvas.lineTo(stem2, py(baseY));
        canvas.moveTo(l, py(t));
        canvas.lineTo(l + w * 0.62, py(t));
        canvas.curveTo(
          r + w * 0.04,
          py(t),
          r + w * 0.04,
          py(bowlBot),
          l + w * 0.62,
          py(bowlBot),
        );
        canvas.lineTo(stem2, py(bowlBot));
        canvas.moveTo(l + w * 0.48, py(bowlBot));
        canvas.lineTo(r, py(baseY));
        canvas.strokePath();
      case 'ℕ':
        final baseY = baselineTopDownY;
        canvas.moveTo(l, py(baseY));
        canvas.lineTo(l, py(t));
        canvas.lineTo(r - w * 0.16, py(baseY));
        canvas.moveTo(l + w * 0.16, py(t));
        canvas.lineTo(r, py(baseY));
        canvas.lineTo(r, py(t));
        canvas.strokePath();
      case 'ℤ':
        final baseY = baselineTopDownY;
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.lineTo(l + w * 0.18, py(baseY));
        canvas.moveTo(r - w * 0.18, py(t));
        canvas.lineTo(l, py(baseY));
        canvas.lineTo(r, py(baseY));
        canvas.strokePath();
      case 'ℚ':
        final baseY = baselineTopDownY;
        final cy = (t + baseY) * 0.5;
        final rx = w * 0.46;
        final ry = (baseY - t) * 0.49;
        canvas.drawEllipse(mx, py(cy), rx, ry);
        canvas.moveTo(l + w * 0.24, py(t + (baseY - t) * 0.16));
        canvas.lineTo(l + w * 0.24, py(baseY - (baseY - t) * 0.16));
        canvas.moveTo(mx + w * 0.08, py(cy + ry * 0.35));
        canvas.lineTo(r, py(baseY + (baseY - t) * 0.10));
        canvas.strokePath();
      case 'ℂ':
        final baseY = baselineTopDownY;
        final spanH = baseY - t;
        canvas.moveTo(r, py(t + spanH * 0.14));
        canvas.curveTo(
          l - w * 0.08,
          py(t - spanH * 0.08),
          l - w * 0.08,
          py(baseY + spanH * 0.08),
          r,
          py(baseY - spanH * 0.14),
        );
        canvas.moveTo(l + w * 0.26, py(t + spanH * 0.10));
        canvas.lineTo(l + w * 0.26, py(baseY - spanH * 0.10));
        canvas.strokePath();
      case 'ℍ':
        final baseY = baselineTopDownY;
        final barY = (t + baseY) * 0.5;
        final stem2 = l + w * 0.19;
        canvas.moveTo(l, py(t));
        canvas.lineTo(l, py(baseY));
        canvas.moveTo(stem2, py(t));
        canvas.lineTo(stem2, py(baseY));
        canvas.moveTo(r, py(t));
        canvas.lineTo(r, py(baseY));
        canvas.moveTo(stem2, py(barY));
        canvas.lineTo(r, py(barY));
        canvas.strokePath();
      case 'ℙ':
        final stem2 = l + w * 0.19;
        final baseY = baselineTopDownY;
        final bowlBot = t + (baseY - t) * 0.54;
        canvas.moveTo(l, py(t));
        canvas.lineTo(l, py(baseY));
        canvas.moveTo(stem2, py(t));
        canvas.lineTo(stem2, py(baseY));
        canvas.moveTo(l, py(t));
        canvas.lineTo(l + w * 0.62, py(t));
        canvas.curveTo(
          r + w * 0.04,
          py(t),
          r + w * 0.04,
          py(bowlBot),
          l + w * 0.62,
          py(bowlBot),
        );
        canvas.lineTo(stem2, py(bowlBot));
        canvas.strokePath();
    }

    canvas.restoreContext();
  }

  static void _paintIntegral(
    PdfGraphics canvas,
    double l,
    double r,
    double t,
    double b,
    double Function(double) py,
  ) {
    final mx = (l + r) * 0.5;
    final my = (t + b) * 0.5;
    final w = r - l;
    final h = b - t;
    canvas.moveTo(r, py(t + h * 0.06));
    canvas.curveTo(
      mx + w * 0.05,
      py(t - h * 0.04),
      mx + w * 0.10,
      py(t + h * 0.22),
      mx,
      py(my),
    );
    canvas.curveTo(
      mx - w * 0.10,
      py(b - h * 0.22),
      mx - w * 0.05,
      py(b + h * 0.04),
      l,
      py(b - h * 0.06),
    );
    canvas.strokePath();
  }
}
