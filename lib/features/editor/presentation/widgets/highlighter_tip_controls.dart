// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../rendering/highlighter_compositor.dart';

/// Compact 3-tip selector (`Round`, `Chisel 22°`, `Rectangle`) rendered inside
/// `HighlighterSettingsPopover`.
class HighlighterTipSelector extends StatelessWidget {
  const HighlighterTipSelector({
    super.key,
    required this.selectedTip,
    required this.accentColor,
    required this.onSelected,
  });

  final HighlighterTip selectedTip;
  final Color accentColor;
  final ValueChanged<HighlighterTip> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.highlighterTipLabel,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFFCBD5E1),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _HighlighterTipChip(
                key: const Key('highlighter_tip_round'),
                tip: HighlighterTip.round,
                label: l10n.highlighterTipRound,
                selected: selectedTip == HighlighterTip.round,
                accentColor: accentColor,
                onTap: () => onSelected(HighlighterTip.round),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _HighlighterTipChip(
                key: const Key('highlighter_tip_chisel'),
                tip: HighlighterTip.chisel,
                label: l10n.highlighterTipChisel,
                selected: selectedTip == HighlighterTip.chisel,
                accentColor: accentColor,
                onTap: () => onSelected(HighlighterTip.chisel),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _HighlighterTipChip(
                key: const Key('highlighter_tip_rectangle'),
                tip: HighlighterTip.rectangle,
                label: l10n.highlighterTipRectangle,
                selected: selectedTip == HighlighterTip.rectangle,
                accentColor: accentColor,
                onTap: () => onSelected(HighlighterTip.rectangle),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HighlighterTipChip extends StatelessWidget {
  const _HighlighterTipChip({
    super.key,
    required this.tip,
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final HighlighterTip tip;
  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? const Color(0xFF1E3A5F) : const Color(0xFF1E2534);
    final border = selected ? const Color(0xFF60A5FA) : const Color(0xFF334155);
    final fg = selected ? const Color(0xFFF8FAFC) : const Color(0xFF94A3B8);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border, width: selected ? 1.5 : 1.0),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 30,
              height: 12,
              child: CustomPaint(
                painter: _HighlighterTipGlyphPainter(
                  tip: tip,
                  color: selected ? accentColor : const Color(0xFFCBD5E1),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HighlighterTipGlyphPainter extends CustomPainter {
  const _HighlighterTipGlyphPainter({required this.tip, required this.color});

  final HighlighterTip tip;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final pts = <Vec2>[Vec2(5.0, cy), Vec2(size.width - 5.0, cy)];
    if (tip == HighlighterTip.round) {
      canvas.drawLine(
        Offset(pts.first.x, pts.first.y),
        Offset(pts.last.x, pts.last.y),
        Paint()
          ..color = color
          ..strokeWidth = 7.5
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
      return;
    }
    final path = HighlighterCompositor.buildTipPath(pts, width: 8.5, tip: tip);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _HighlighterTipGlyphPainter oldDelegate) =>
      oldDelegate.tip != tip || oldDelegate.color != color;
}

/// Live preview painter displaying an OKLCH-calibrated highlighter stroke band
/// rendered with the active [HighlighterTip].
class HighlighterBandPreviewPainter extends CustomPainter {
  const HighlighterBandPreviewPainter({
    required this.colorArgb,
    required this.widthPt,
    required this.tip,
  });

  final int colorArgb;
  final double widthPt;
  final HighlighterTip tip;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle notebook rule line for realism.
    canvas.drawLine(
      Offset(14, size.height * 0.68),
      Offset(size.width - 14, size.height * 0.68),
      Paint()
        ..color = const Color(0xFFE2E8F0)
        ..strokeWidth = 1.0,
    );

    final strokeH = widthPt.clamp(6.0, 42.0);
    final calibratedColor = Color(
      OklchHighlighterColor.calibrateTintArgb(
        colorArgb,
        isDarkBackground: false,
      ),
    );
    final pts = <Vec2>[
      Vec2(28.0, size.height * 0.52),
      Vec2(size.width * 0.50, size.height * 0.48),
      Vec2(size.width - 28.0, size.height * 0.51),
    ];

    if (tip == HighlighterTip.round) {
      final path = Path()
        ..moveTo(pts[0].x, pts[0].y)
        ..quadraticBezierTo(pts[1].x, pts[1].y, pts[2].x, pts[2].y);
      canvas.drawPath(
        path,
        Paint()
          ..color = calibratedColor
          ..strokeWidth = strokeH
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
      return;
    }

    final tipPath = HighlighterCompositor.buildTipPath(
      pts,
      width: strokeH,
      tip: tip,
    );
    canvas.drawPath(
      tipPath,
      Paint()
        ..color = calibratedColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant HighlighterBandPreviewPainter oldDelegate) =>
      oldDelegate.colorArgb != colorArgb ||
      oldDelegate.widthPt != widthPt ||
      oldDelegate.tip != tip;
}
