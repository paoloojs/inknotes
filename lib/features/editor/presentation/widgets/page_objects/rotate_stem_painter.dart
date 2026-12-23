// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Paints the subtle connector stem from a selected page object's bottom edge
/// to its dedicated rotation handle.
class RotateStemPainter extends CustomPainter {
  const RotateStemPainter({
    required this.start,
    required this.end,
    required this.strokeWidth,
  });

  final Offset start;
  final Offset end;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF2563EB).withValues(alpha: 0.72)
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, paint);
  }

  @override
  bool shouldRepaint(covariant RotateStemPainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.strokeWidth != strokeWidth;
}
