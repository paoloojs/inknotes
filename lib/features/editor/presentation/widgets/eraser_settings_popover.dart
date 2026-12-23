// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';

/// Crisp custom vector rubber-eraser icon rendered at any size.
class EraserVectorIcon extends StatelessWidget {
  const EraserVectorIcon({
    super.key,
    required this.color,
    this.size = 16.0,
    this.accentColor,
  });

  final Color color;
  final double size;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _EraserVectorIconPainter(
          color: color,
          accentColor: accentColor,
        ),
      ),
    );
  }
}

class _EraserVectorIconPainter extends CustomPainter {
  const _EraserVectorIconPainter({required this.color, this.accentColor});

  final Color color;
  final Color? accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.105
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Angled rubber-eraser body (top-right sleeve + bottom-left tip).
    final body = Path()
      ..moveTo(s * 0.56, s * 0.14)
      ..lineTo(s * 0.88, s * 0.46)
      ..lineTo(s * 0.50, s * 0.84)
      ..lineTo(s * 0.28, s * 0.84)
      ..lineTo(s * 0.14, s * 0.70)
      ..close();

    // Subtle tinted rubber sleeve fill on upper half.
    final sleeve = Path()
      ..moveTo(s * 0.56, s * 0.14)
      ..lineTo(s * 0.88, s * 0.46)
      ..lineTo(s * 0.67, s * 0.67)
      ..lineTo(s * 0.35, s * 0.35)
      ..close();

    canvas.drawPath(
      sleeve,
      Paint()
        ..color = (accentColor ?? color).withValues(alpha: 0.28)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawPath(body, strokePaint);
    // Diagonal divider between sleeve and rubber tip.
    canvas.drawLine(
      Offset(s * 0.35, s * 0.35),
      Offset(s * 0.67, s * 0.67),
      strokePaint,
    );
    // Baseline ground line under eraser tip.
    canvas.drawLine(
      Offset(s * 0.24, s * 0.84),
      Offset(s * 0.86, s * 0.84),
      strokePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _EraserVectorIconPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.accentColor != accentColor;
}

/// Compact Goodnotes-style floating dark popover for configuring the Eraser:
/// mode selector (Precision / Standard), S / M / L size presets + fine radius
/// slider, Erase Highlighters Only, Auto-Deselect, and undoable Clear Page.
class EraserSettingsPopover extends StatelessWidget {
  const EraserSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
    required this.onClearPage,
    this.canClearPage = true,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;
  final VoidCallback onClearPage;
  final bool canClearPage;

  static const List<({String id, double radius})> sizePresets = [
    (id: 's', radius: 8.0),
    (id: 'm', radius: 16.0),
    (id: 'l', radius: 28.0),
  ];

  static const Color precisionAccent = Color(0xFFFF9800);
  static const Color wholeStrokeAccent = Color(0xFFF44336);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isPrecision = state.eraserMode == EraserMode.precision;
    final modeAccent = isPrecision ? precisionAccent : wholeStrokeAccent;
    final viewportSize = MediaQuery.sizeOf(context);
    final maxWidth = (viewportSize.width - 24).clamp(240.0, 420.0);
    final maxHeight = (viewportSize.height - 160).clamp(220.0, 520.0);

    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth.clamp(240.0, 380.0),
            maxHeight: maxHeight,
          ),
          child: Material(
            key: const Key('eraser_settings_popover'),
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 12,
            shadowColor: Colors.black.withValues(alpha: 0.50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Mode selector pills: Precision vs Standard (Whole Stroke)
                  Row(
                    children: [
                      Expanded(
                        child: _EraserModeChip(
                          key: const Key('eraser_mode_precision'),
                          icon: Icons.content_cut_rounded,
                          title: l10n.eraserModePrecision,
                          subtitle: l10n.eraserModePrecisionHint,
                          accentColor: precisionAccent,
                          selected: isPrecision,
                          onTap: () =>
                              notifier.setEraserMode(EraserMode.precision),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _EraserModeChip(
                          key: const Key('eraser_mode_whole_stroke'),
                          icon: Icons.auto_fix_off_rounded,
                          title: l10n.eraserModeWholeStroke,
                          subtitle: l10n.eraserModeWholeStrokeHint,
                          accentColor: wholeStrokeAccent,
                          selected: !isPrecision,
                          onTap: () =>
                              notifier.setEraserMode(EraserMode.wholeStroke),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 2. Quick S / M / L diameter presets
                  Row(
                    children: [
                      for (var i = 0; i < sizePresets.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          child: _EraserSizePresetChip(
                            key: ValueKey('eraser_size_${sizePresets[i].id}'),
                            label: switch (sizePresets[i].id) {
                              's' => l10n.eraserSizeSmall,
                              'm' => l10n.eraserSizeMedium,
                              _ => l10n.eraserSizeLarge,
                            },
                            radiusPt: sizePresets[i].radius,
                            dotDiameter: switch (sizePresets[i].id) {
                              's' => 7.0,
                              'm' => 11.5,
                              _ => 16.0,
                            },
                            accentColor: modeAccent,
                            selected:
                                (state.eraserRadius - sizePresets[i].radius)
                                    .abs() <
                                1.5,
                            onTap: () =>
                                notifier.setEraserRadius(sizePresets[i].radius),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),

                  // 3. Fine eraser radius slider
                  Row(
                    children: [
                      SizedBox(
                        width: 112,
                        child: Text(
                          l10n.eraserPopoverSize,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: modeAccent,
                            inactiveTrackColor: const Color(0xFF2B3548),
                            thumbColor: Colors.white,
                            trackHeight: 3.0,
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6.5,
                            ),
                          ),
                          child: Slider(
                            key: const Key('eraser_radius_slider'),
                            value: state.eraserRadius.clamp(4.0, 40.0),
                            min: 4.0,
                            max: 40.0,
                            onChanged: notifier.setEraserRadius,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${state.eraserRadius.round()} pt',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),

                  const Divider(height: 16, color: Color(0xFF2B3548)),

                  // 4. Erase Highlighters Only toggle
                  _EraserPopoverToggle(
                    switchKey: const Key('eraser_highlighters_only_switch'),
                    icon: Icons.border_color_rounded,
                    title: l10n.eraserPopoverHighlightersTitle,
                    subtitle: l10n.eraserPopoverHighlightersSub,
                    accentColor: modeAccent,
                    value: state.eraseHighlightersOnly,
                    onChanged: notifier.setEraseHighlightersOnly,
                  ),
                  const SizedBox(height: 6),

                  // 5. Auto-Deselect toggle
                  _EraserPopoverToggle(
                    switchKey: const Key('eraser_auto_deselect_switch'),
                    icon: Icons.undo_rounded,
                    title: l10n.eraserPopoverAutoDeselectTitle,
                    subtitle: l10n.eraserPopoverAutoDeselectSub,
                    accentColor: modeAccent,
                    value: state.eraserAutoDeselect,
                    onChanged: notifier.setEraserAutoDeselect,
                  ),

                  const Divider(height: 16, color: Color(0xFF2B3548)),

                  // 6. Clear Page action (with full atomic Undo support)
                  Material(
                    color: canClearPage
                        ? const Color(0xFF3B1A22)
                        : const Color(0xFF1F2736),
                    borderRadius: BorderRadius.circular(11),
                    child: InkWell(
                      key: const Key('eraser_clear_page_button'),
                      onTap: canClearPage ? onClearPage : null,
                      borderRadius: BorderRadius.circular(11),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: canClearPage
                                ? const Color(0xFFEF4444)
                                      .withValues(alpha: 0.45)
                                : const Color(0xFF2F3A4E),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_sweep_outlined,
                              size: 17,
                              color: canClearPage
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFF64748B),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.eraserPopoverClearPage,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: canClearPage
                                      ? const Color(0xFFFECACA)
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                            Text(
                              formatPlatformTooltip(
                                l10n.eraserPopoverClearPageHint,
                                Theme.of(context).platform,
                              ),
                              style: TextStyle(
                                fontSize: 10.5,
                                color: canClearPage
                                    ? const Color(0xFFFCA5A5)
                                          .withValues(alpha: 0.85)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EraserModeChip extends StatelessWidget {
  const _EraserModeChip({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accentColor.withValues(alpha: 0.22)
          : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? accentColor : const Color(0xFF2F3A4E),
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? accentColor : const Color(0xFFCBD5E1),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? Colors.white
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: selected
                            ? Colors.white.withValues(alpha: 0.85)
                            : const Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EraserSizePresetChip extends StatelessWidget {
  const _EraserSizePresetChip({
    super.key,
    required this.label,
    required this.radiusPt,
    required this.dotDiameter,
    required this.accentColor,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final double radiusPt;
  final double dotDiameter;
  final Color accentColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accentColor.withValues(alpha: 0.22)
          : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? accentColor : const Color(0xFF2F3A4E),
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: dotDiameter,
                height: dotDiameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? accentColor.withValues(alpha: 0.35)
                      : const Color(0xFFCBD5E1).withValues(alpha: 0.2),
                  border: Border.all(
                    color: selected ? Colors.white : const Color(0xFFCBD5E1),
                    width: 1.4,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : const Color(0xFFE2E8F0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EraserPopoverToggle extends StatelessWidget {
  const _EraserPopoverToggle({
    required this.switchKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.value,
    required this.onChanged,
  });

  final Key switchKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentColor;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          size: 16,
          color: value ? accentColor : const Color(0xFF64748B),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE2E8F0),
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ),
        Transform.scale(
          scale: 0.82,
          child: Switch.adaptive(
            key: switchKey,
            value: value,
            onChanged: onChanged,
            activeTrackColor: accentColor,
          ),
        ),
      ],
    );
  }
}
