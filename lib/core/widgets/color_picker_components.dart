// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Circular conic-gradient rainbow wheel button for opening the HSV color picker.
class RainbowWheelButton extends StatelessWidget {
  const RainbowWheelButton({
    super.key,
    required this.tooltip,
    required this.onTap,
    this.size = 26,
  });

  final String tooltip;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(size),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const SweepGradient(
              colors: <Color>[
                Color(0xFFFF3B30),
                Color(0xFFFFCC00),
                Color(0xFF34C759),
                Color(0xFF00C7BE),
                Color(0xFF007AFF),
                Color(0xFFAF52DE),
                Color(0xFFFF2D55),
                Color(0xFFFF3B30),
              ],
            ),
            border: Border.all(color: Colors.white54, width: 1.4),
          ),
          child: Center(
            child: Container(
              width: size * 0.34,
              height: size * 0.34,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF161C27),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 2D Saturation / Value gradient square painter with a circular thumb.
class SvSquarePainter extends CustomPainter {
  const SvSquarePainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pureHue = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(colors: <Color>[Colors.white, pureHue])
            .createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Colors.transparent, Colors.black],
        ).createShader(rect),
    );

    final thumb = Offset(
      hsv.saturation * size.width,
      (1.0 - hsv.value) * size.height,
    );
    canvas.drawCircle(
      thumb,
      7.0,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawCircle(
      thumb,
      7.0,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant SvSquarePainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

/// Horizontal 0-360 deg rainbow hue slider painter with a circular thumb.
class HueBarPainter extends CustomPainter {
  const HueBarPainter({required this.hue});

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final trackRect = Rect.fromLTWH(
      0,
      size.height * 0.22,
      size.width,
      size.height * 0.56,
    );
    final rrect = RRect.fromRectAndRadius(trackRect, const Radius.circular(6));
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = const LinearGradient(
          colors: <Color>[
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(trackRect),
    );

    final thumbX = (hue / 360.0).clamp(0.0, 1.0) * size.width;
    final center = Offset(thumbX, size.height * 0.5);
    canvas.drawCircle(
      center,
      8.0,
      Paint()..color = HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor(),
    );
    canvas.drawCircle(
      center,
      8.0,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant HueBarPainter oldDelegate) =>
      oldDelegate.hue != hue;
}
