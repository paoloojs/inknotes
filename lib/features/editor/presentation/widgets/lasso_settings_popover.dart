// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';

/// Compact Goodnotes-style floating dark popover for configuring the Advanced
/// Lasso tool: Freehand vs Rectangular mode, per-type object filters (Ink,
/// Shapes, Text, Images, Sticky Notes), and Full Selection Only toggle.
class LassoSettingsPopover extends StatelessWidget {
  const LassoSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;

  static const Color _accent = Color(0xFF3B82F6);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isFreehand = state.lassoMode == LassoMode.freehand;

    final viewportSize = MediaQuery.sizeOf(context);
    final maxWidth = (viewportSize.width - 24).clamp(240.0, 380.0);
    final maxHeight = (viewportSize.height - 160).clamp(220.0, 520.0);

    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
          child: Material(
            key: const Key('lasso_settings_popover'),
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
                  // 1. Mode pills: Freehand vs Rectangular
                  Row(
                    children: [
                      Expanded(
                        child: _LassoModeOption(
                          key: const Key('lasso_mode_freehand'),
                          icon: Icons.gesture_rounded,
                          title: l10n.lassoModeFreehand,
                          subtitle: l10n.lassoModeFreehandHint,
                          selected: isFreehand,
                          onTap: () =>
                              notifier.setLassoMode(LassoMode.freehand),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LassoModeOption(
                          key: const Key('lasso_mode_rectangular'),
                          icon: Icons.crop_free_rounded,
                          title: l10n.lassoModeRectangular,
                          subtitle: l10n.lassoModeRectangularHint,
                          selected: !isFreehand,
                          onTap: () =>
                              notifier.setLassoMode(LassoMode.rectangular),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  // 2. Per-type selection filters
                  Text(
                    l10n.lassoPopoverFiltersTitle,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _LassoFilterChip(
                        key: const Key('lasso_filter_ink'),
                        icon: Icons.draw_rounded,
                        label: l10n.lassoFilterInk,
                        selected: state.lassoFilterInk,
                        onTap: () =>
                            notifier.setLassoFilterInk(!state.lassoFilterInk),
                      ),
                      _LassoFilterChip(
                        key: const Key('lasso_filter_shapes'),
                        icon: Icons.category_outlined,
                        label: l10n.lassoFilterShapes,
                        selected: state.lassoFilterShapes,
                        onTap: () => notifier.setLassoFilterShapes(
                          !state.lassoFilterShapes,
                        ),
                      ),
                      _LassoFilterChip(
                        key: const Key('lasso_filter_text'),
                        icon: Icons.text_fields_rounded,
                        label: l10n.lassoFilterText,
                        selected: state.lassoFilterText,
                        onTap: () =>
                            notifier.setLassoFilterText(!state.lassoFilterText),
                      ),
                      _LassoFilterChip(
                        key: const Key('lasso_filter_images'),
                        icon: Icons.image_outlined,
                        label: l10n.lassoFilterImages,
                        selected: state.lassoFilterImages,
                        onTap: () => notifier.setLassoFilterImages(
                          !state.lassoFilterImages,
                        ),
                      ),
                      _LassoFilterChip(
                        key: const Key('lasso_filter_sticky'),
                        icon: Icons.sticky_note_2_outlined,
                        label: l10n.lassoFilterStickyNotes,
                        selected: state.lassoFilterStickyNotes,
                        onTap: () => notifier.setLassoFilterStickyNotes(
                          !state.lassoFilterStickyNotes,
                        ),
                      ),
                    ],
                  ),

                  const Divider(height: 18, color: Color(0xFF2B3548)),

                  // 3. Full Selection Only toggle
                  Row(
                    children: [
                      Icon(
                        Icons.select_all_rounded,
                        size: 16,
                        color: state.lassoFullSelectionOnly
                            ? _accent
                            : const Color(0xFF64748B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.lassoFullSelectionTitle,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFE2E8F0),
                              ),
                            ),
                            Text(
                              l10n.lassoFullSelectionSub,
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
                          key: const Key('lasso_full_selection_switch'),
                          value: state.lassoFullSelectionOnly,
                          onChanged: notifier.setLassoFullSelectionOnly,
                          activeTrackColor: _accent,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),
                  Text(
                    l10n.lassoTapHint,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF64748B),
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

class _LassoModeOption extends StatelessWidget {
  const _LassoModeOption({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? const Color(0xFF2563EB).withValues(alpha: 0.28)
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
              color: selected
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF2F3A4E),
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFFCBD5E1),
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

class _LassoFilterChip extends StatelessWidget {
  const _LassoFilterChip({
    super.key,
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
      color: selected
          ? const Color(0xFF2563EB).withValues(alpha: 0.28)
          : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF2F3A4E),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected
                    ? const Color(0xFF93C5FD)
                    : const Color(0xFF64748B),
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : const Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
