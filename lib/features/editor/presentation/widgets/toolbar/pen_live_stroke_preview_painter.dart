// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/ink_engine/ink_engine.dart';
import '../../../rendering/stroke_renderer.dart';

/// Live vector stroke preview painter shown inside `PenSettingsPopover`.
class PenLiveStrokePreviewPainter extends CustomPainter {
  const PenLiveStrokePreviewPainter({required this.style});

  final StrokeStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final guidePaint = Paint()
      ..color = const Color(0xFF232D3F)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(16, size.height * 0.5),
      Offset(size.width - 16, size.height * 0.5),
      guidePaint,
    );

    const sampleCount = 36;
    const padX = 24.0;
    final spanX = math.max(40.0, size.width - padX * 2);
    final midY = size.height * 0.5;
    final ampY = size.height * 0.28;

    final points = <StrokePoint>[];
    for (var i = 0; i < sampleCount; i++) {
      final t = i / (sampleCount - 1);
      final x = padX + spanX * t;
      final y = midY - math.sin(t * math.pi * 2.0) * ampY;
      final env = math.sin(t * math.pi);
      final wave = 0.5 + 0.45 * math.sin(t * math.pi * 2.5 - 0.35);
      final pressure = (0.14 + 0.84 * env * wave).clamp(0.10, 0.98);
      points.add(
        StrokePoint(x: x, y: y, pressure: pressure, timestampMicros: i * 11000),
      );
    }

    final previewStyle = style.colorFollowsTheme
        ? style
        : (style.colorArgb == 0xFF1A1D24
              ? style.copyWith(colorArgb: 0xFFF1F5F9)
              : style);

    StrokeRenderer.drawRawStroke(
      canvas,
      points,
      previewStyle,
      isDarkBackground: true,
    );
  }

  @override
  bool shouldRepaint(covariant PenLiveStrokePreviewPainter oldDelegate) =>
      oldDelegate.style != style;
}
