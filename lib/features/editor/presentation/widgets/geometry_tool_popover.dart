// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../state/tools/geometry_tool_controller.dart';

/// Crisp custom vector glyph representing each virtual [GeometryToolType]
/// (Ruler, 45° Set Square, 30°/60° Set Square, Protractor).
class GeometryToolGlyph extends StatelessWidget {
  const GeometryToolGlyph({
    super.key,
    required this.type,
    required this.color,
    this.size = 16.0,
  });

  final GeometryToolType type;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _GeometryToolGlyphPainter(type: type, color: color),
      ),
    );
  }
}

class _GeometryToolGlyphPainter extends CustomPainter {
  const _GeometryToolGlyphPainter({required this.type, required this.color});

  final GeometryToolType type;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.105).clamp(1.1, 2.2)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final tickPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.085).clamp(0.9, 1.8)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    switch (type) {
      case GeometryToolType.ruler:
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.08, s * 0.28, s * 0.84, s * 0.44),
          Radius.circular(s * 0.08),
        );
        canvas.drawRRect(rect, stroke);
        for (var i = 1; i <= 4; i++) {
          final x = s * (0.08 + 0.84 * i / 5.0);
          final h = i.isEven ? s * 0.20 : s * 0.13;
          canvas.drawLine(
            Offset(x, s * 0.28),
            Offset(x, s * 0.28 + h),
            tickPaint,
          );
        }
      case GeometryToolType.setSquare45:
        final outer = Path()
          ..moveTo(s * 0.14, s * 0.86)
          ..lineTo(s * 0.86, s * 0.86)
          ..lineTo(s * 0.14, s * 0.14)
          ..close();
        final inner = Path()
          ..moveTo(s * 0.29, s * 0.72)
          ..lineTo(s * 0.56, s * 0.72)
          ..lineTo(s * 0.29, s * 0.45)
          ..close();
        canvas.drawPath(outer, stroke);
        canvas.drawPath(inner, tickPaint);
      case GeometryToolType.setSquare3060:
        final outer = Path()
          ..moveTo(s * 0.14, s * 0.86)
          ..lineTo(s * 0.86, s * 0.86)
          ..lineTo(s * 0.14, s * 0.34)
          ..close();
        final inner = Path()
          ..moveTo(s * 0.27, s * 0.74)
          ..lineTo(s * 0.57, s * 0.74)
          ..lineTo(s * 0.27, s * 0.52)
          ..close();
        canvas.drawPath(outer, stroke);
        canvas.drawPath(inner, tickPaint);
      case GeometryToolType.protractor:
        final center = Offset(s * 0.5, s * 0.76);
        final outerR = s * 0.40;
        final innerR = s * 0.19;
        final arcRect = Rect.fromCircle(center: center, radius: outerR);
        final innerRect = Rect.fromCircle(center: center, radius: innerR);
        final outerPath = Path()
          ..moveTo(center.dx - outerR, center.dy)
          ..arcTo(arcRect, math.pi, math.pi, false)
          ..close();
        canvas.drawPath(outerPath, stroke);
        canvas.drawArc(innerRect, math.pi, math.pi, false, tickPaint);
        for (final deg in const <double>[45, 90, 135]) {
          final rad = math.pi + deg * math.pi / 180.0;
          canvas.drawLine(
            Offset(
              center.dx + math.cos(rad) * (outerR * 0.72),
              center.dy + math.sin(rad) * (outerR * 0.72),
            ),
            Offset(
              center.dx + math.cos(rad) * outerR,
              center.dy + math.sin(rad) * outerR,
            ),
            tickPaint,
          );
        }
    }
  }

  @override
  bool shouldRepaint(covariant _GeometryToolGlyphPainter oldDelegate) =>
      oldDelegate.type != type || oldDelegate.color != color;
}

/// Compact floating popover card below [EditorToolbar] for switching between
/// virtual geometry tools (Ruler, 45° Set Square, 30°/60° Set Square,
/// Protractor), quick-rotating (+45° / +90°), or hiding the active tool.
class GeometryToolPopover extends StatelessWidget {
  const GeometryToolPopover({
    super.key,
    required this.controller,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onClose,
  });

  final GeometryToolController controller;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onClose;

  static const Color _accent = Color(0xFF2563EB);
  static const Color _accentDark = Color(0xFF60A5FA);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = isDark ? _accentDark : _accent;
    final chipBg = isDark ? const Color(0xFF1F2736) : const Color(0xFFF8FAFC);

    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Material(
            key: const Key('geometry_tool_popover'),
            color: barBg,
            elevation: isDark ? 12 : 8,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.50 : 0.18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: barBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: ValueListenableBuilder<GeometryToolState>(
              valueListenable: controller.stateListenable,
              builder: (context, state, _) {
                final roundedDeg = RulerEngine.normalizeAngleDeg(
                  state.angleDegrees.roundToDouble(),
                ).round();
                final angleText = l10n.geometryReadoutDeg('$roundedDeg');
                return Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. Tool picker grid (2x2)
                      Row(
                        children: [
                          Expanded(
                            child: _GeometryToolOptionChip(
                              key: const Key('geometry_popover_ruler'),
                              type: GeometryToolType.ruler,
                              label: l10n.geometryToolRuler,
                              selected: state.type == GeometryToolType.ruler,
                              accent: accent,
                              chipBg: chipBg,
                              borderColor: barBorder,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              onTap: () => controller.selectType(
                                GeometryToolType.ruler,
                                show: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _GeometryToolOptionChip(
                              key: const Key('geometry_popover_setSquare45'),
                              type: GeometryToolType.setSquare45,
                              label: l10n.geometryToolSetSquare45,
                              selected:
                                  state.type == GeometryToolType.setSquare45,
                              accent: accent,
                              chipBg: chipBg,
                              borderColor: barBorder,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              onTap: () => controller.selectType(
                                GeometryToolType.setSquare45,
                                show: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _GeometryToolOptionChip(
                              key: const Key('geometry_popover_setSquare3060'),
                              type: GeometryToolType.setSquare3060,
                              label: l10n.geometryToolSetSquare3060,
                              selected:
                                  state.type == GeometryToolType.setSquare3060,
                              accent: accent,
                              chipBg: chipBg,
                              borderColor: barBorder,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              onTap: () => controller.selectType(
                                GeometryToolType.setSquare3060,
                                show: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _GeometryToolOptionChip(
                              key: const Key('geometry_popover_protractor'),
                              type: GeometryToolType.protractor,
                              label: l10n.geometryToolProtractor,
                              selected:
                                  state.type == GeometryToolType.protractor,
                              accent: accent,
                              chipBg: chipBg,
                              borderColor: barBorder,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              onTap: () => controller.selectType(
                                GeometryToolType.protractor,
                                show: true,
                              ),
                            ),
                          ),
                        ],
                      ),

                      Divider(height: 18, color: barBorder),

                      // 2. Quick rotation & hide actions
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: chipBg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: barBorder),
                            ),
                            child: Text(
                              angleText,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: fgPrimary,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _GeometryActionPill(
                            key: const Key('geometry_popover_rotate_45'),
                            label: l10n.geometryToolRotate45,
                            tooltip: l10n.geometryToolRotate45Tooltip,
                            chipBg: chipBg,
                            borderColor: barBorder,
                            fgPrimary: fgPrimary,
                            onTap: () => controller.rotateByDegrees(45.0),
                          ),
                          const SizedBox(width: 6),
                          _GeometryActionPill(
                            key: const Key('geometry_popover_rotate_90'),
                            label: l10n.geometryToolRotate90,
                            tooltip: l10n.geometryToolRotate90Tooltip,
                            chipBg: chipBg,
                            borderColor: barBorder,
                            fgPrimary: fgPrimary,
                            onTap: () => controller.rotateByDegrees(90.0),
                          ),
                          const Spacer(),
                          Tooltip(
                            message: l10n.geometryToolHideTooltip,
                            child: Material(
                              color: isDark
                                  ? const Color(0xFF3B1A22)
                                  : const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                key: const Key('geometry_popover_hide_button'),
                                onTap: () {
                                  controller.setVisible(false);
                                  onClose();
                                },
                                borderRadius: BorderRadius.circular(9),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: const Color(0xFFEF4444)
                                          .withValues(alpha: 0.40),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.visibility_off_rounded,
                                    size: 15,
                                    color: isDark
                                        ? const Color(0xFFFCA5A5)
                                        : const Color(0xFFDC2626),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GeometryToolOptionChip extends StatelessWidget {
  const _GeometryToolOptionChip({
    super.key,
    required this.type,
    required this.label,
    required this.selected,
    required this.accent,
    required this.chipBg,
    required this.borderColor,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onTap,
  });

  final GeometryToolType type;
  final String label;
  final bool selected;
  final Color accent;
  final Color chipBg;
  final Color borderColor;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? accent.withValues(alpha: 0.16) : chipBg,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? accent : borderColor,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              GeometryToolGlyph(
                type: type,
                size: 17,
                color: selected ? accent : fgMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? accent : fgPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GeometryActionPill extends StatelessWidget {
  const _GeometryActionPill({
    super.key,
    required this.label,
    required this.tooltip,
    required this.chipBg,
    required this.borderColor,
    required this.fgPrimary,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final Color chipBg;
  final Color borderColor;
  final Color fgPrimary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: chipBg,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: borderColor),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fgPrimary,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
