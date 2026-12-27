// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/text/bidi_text_utils.dart';
import '../../../../domain/page_objects.dart';

/// Renders a [TapePageObject] study-masking band in either its opaque hatched
/// covered state or its translucent dashed revealed state.
class PageObjectStudyTapeBody extends StatelessWidget {
  const PageObjectStudyTapeBody({super.key, required this.tape});

  final TapePageObject tape;

  @override
  Widget build(BuildContext context) {
    final baseColor = Color(tape.colorArgb);
    final isDarkFill =
        ThemeData.estimateBrightnessForColor(baseColor) == Brightness.dark;
    final coveredFg = isDarkFill ? Colors.white : const Color(0xFF0F172A);
    final labelText = tape.label?.trim() ?? '';
    final hasLabel = labelText.isNotEmpty;

    return CustomPaint(
      size: Size.infinite,
      painter: StudyTapePainter(
        color: baseColor,
        isRevealed: tape.isRevealed,
        hatchColor: coveredFg,
      ),
      child: tape.isRevealed
          ? Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.visibility_outlined,
                  size: 13,
                  color: baseColor.withValues(alpha: 0.78),
                ),
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  if (hasLabel)
                    Expanded(
                      child: Text(
                        labelText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: detectTextDirection(labelText),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: coveredFg.withValues(alpha: 0.90),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 14,
                    color: coveredFg.withValues(alpha: 0.78),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Custom painter for [PageObjectStudyTapeBody] drawing an opaque hatched
/// masking strip when covered or a translucent dashed outline when revealed.
final class StudyTapePainter extends CustomPainter {
  const StudyTapePainter({
    required this.color,
    required this.isRevealed,
    required this.hatchColor,
  });

  final Color color;
  final bool isRevealed;
  final Color hatchColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(
      math.min(6.0, math.min(size.width, size.height) * 0.25),
    );
    final rrect = RRect.fromRectAndRadius(rect, radius);

    if (!isRevealed) {
      // Rich opaque masking band.
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = color.withValues(alpha: 0.94)
          ..style = PaintingStyle.fill,
      );

      // Subtle diagonal vector hatch pattern clipped cleanly inside the band.
      canvas.save();
      canvas.clipRRect(rrect);
      final hatchPaint = Paint()
        ..color = hatchColor.withValues(alpha: 0.13)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..isAntiAlias = true;
      const step = 10.0;
      for (var x = -size.height; x < size.width + size.height; x += step) {
        canvas.drawLine(
          Offset(x, size.height),
          Offset(x + size.height, 0.0),
          hatchPaint,
        );
      }
      canvas.restore();

      // Crisp border.
      final borderRect = RRect.fromRectAndRadius(rect.deflate(0.75), radius);
      canvas.drawRRect(
        borderRect,
        Paint()
          ..color = Color.lerp(color, hatchColor, 0.28)!.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true,
      );
      return;
    }

    // Revealed state: translucent tint + dashed border keeping ink readable.
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color.withValues(alpha: 0.10)
        ..style = PaintingStyle.fill,
    );

    final borderPath = Path()
      ..addRRect(RRect.fromRectAndRadius(rect.deflate(0.75), radius));
    final dashedPath = Path();
    const dashLen = 5.0;
    const gapLen = 3.5;
    for (final metric in borderPath.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        dashedPath.addPath(metric.extractPath(dist, next), Offset.zero);
        dist += dashLen + gapLen;
      }
    }
    canvas.drawPath(
      dashedPath,
      Paint()
        ..color = color.withValues(alpha: 0.58)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant StudyTapePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isRevealed != isRevealed ||
      oldDelegate.hatchColor != hatchColor;
}
