import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../../state/editor_providers.dart';

/// Dark floating popover for configuring preset Shapes (square, circle,
/// triangle, diamond, arrow), border color, and stroke thickness.
class ShapeSettingsPopover extends StatelessWidget {
  const ShapeSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;

  static IconData iconFor(PresetShapeKind kind) => switch (kind) {
        PresetShapeKind.square => Icons.crop_square_rounded,
        PresetShapeKind.circle => Icons.circle_outlined,
        PresetShapeKind.triangle => Icons.change_history_rounded,
        PresetShapeKind.diamond => Icons.diamond_outlined,
        PresetShapeKind.arrow => Icons.arrow_forward_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 12,
            shadowColor: Colors.black.withValues(alpha: 0.50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.shapePopoverHeader,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (var i = 0; i < PresetShapeKind.values.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Expanded(
                          child: _ShapeChoicePill(
                            icon: iconFor(PresetShapeKind.values[i]),
                            label: localizedShapeKindLabel(
                              l10n,
                              PresetShapeKind.values[i],
                            ),
                            selected: state.selectedShapeKind ==
                                PresetShapeKind.values[i],
                            onTap: () => notifier.setSelectedShapeKind(
                              PresetShapeKind.values[i],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        state.shapeColorFollowsTheme
                            ? l10n.shapePopoverBorderColorAuto
                            : l10n.shapePopoverBorderColor,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFCBD5E1),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // Adaptive "Auto" swatch (dark on light paper, white on dark paper)
                            Tooltip(
                              message: l10n.shapePopoverAutoTooltip,
                              child: GestureDetector(
                                onTap: notifier.setAdaptiveShapeColor,
                                child: Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      stops: [0.5, 0.5],
                                      colors: [
                                        Color(0xFF1A1D24),
                                        Color(0xFFF8FAFC),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: state.shapeColorFollowsTheme
                                          ? const Color(0xFF60A5FA)
                                          : const Color(0xFF64748B),
                                      width: state.shapeColorFollowsTheme
                                          ? 2.4
                                          : 1.0,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            for (final argb in EditorToolState.shapePalette)
                              Tooltip(
                                message: argb == 0xFFFFFFFF
                                    ? l10n.shapePopoverWhiteTooltip
                                    : '',
                                child: GestureDetector(
                                  onTap: () => notifier.setShapeColor(argb),
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(argb),
                                      border: Border.all(
                                        color: !state.shapeColorFollowsTheme &&
                                                state.shapeColorArgb == argb
                                            ? const Color(0xFF60A5FA)
                                            : (argb == 0xFFFFFFFF
                                                ? const Color(0xFF94A3B8)
                                                : const Color(0xFF475569)),
                                        width: !state.shapeColorFollowsTheme &&
                                                state.shapeColorArgb == argb
                                            ? 2.4
                                            : 1.2,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: Text(
                          l10n.shapePopoverBorderWidth,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: const Color(0xFF60A5FA),
                            inactiveTrackColor: const Color(0xFF2B3548),
                            thumbColor: Colors.white,
                            trackHeight: 3.0,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6.5,
                            ),
                          ),
                          child: Slider(
                            value: state.shapeStrokeWidth.clamp(1.0, 12.0),
                            min: 1.0,
                            max: 12.0,
                            onChanged: notifier.setShapeStrokeWidth,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${state.shapeStrokeWidth.toStringAsFixed(1)} pt',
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShapeChoicePill extends StatelessWidget {
  const _ShapeChoicePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF2F3A4E),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? Colors.white : const Color(0xFFCBD5E1),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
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
