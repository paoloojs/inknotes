// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import 'stylus_tap_target.dart';

/// Result returned when the user confirms `CreateInternalLinkDialog`.
final class CreateInternalLinkResult {
  const CreateInternalLinkResult({
    this.targetNotebookId,
    this.targetNotebookTitle,
    required this.targetPageId,
    required this.targetPageIndex,
    required this.label,
    required this.colorArgb,
  });

  final String? targetNotebookId;
  final String? targetNotebookTitle;
  final String targetPageId;
  final int targetPageIndex;
  final String label;
  final int colorArgb;
}

/// Deterministic placement helper for newly created [InternalLinkPageObject]s.
///
/// Centers the link badge at [anchorCenter] (explicit page tap coordinates when
/// placed via the Link tool, or the visible viewport center when created from
/// the `+` menu) and clamps it cleanly inside `[0..pageW, 0..pageH]` on
/// bounded pages.
abstract final class InternalLinkPlacement {
  static Rect computeRect({
    required EditorPageSession page,
    required String label,
    required bool hasSubtitle,
    required Offset anchorCenter,
  }) {
    final estimatedLabelWidth = label.length * 7.8 + 56.0;
    final boxW = estimatedLabelWidth.clamp(132.0, 260.0).toDouble();
    final boxH = hasSubtitle ? 48.0 : 36.0;
    if (page.isWhiteboard) {
      return Rect.fromLTWH(
        anchorCenter.dx - boxW * 0.5,
        anchorCenter.dy - boxH * 0.5,
        boxW,
        boxH,
      );
    }
    final marginX = page.width > boxW + 8.0 ? 4.0 : 0.0;
    final marginY = page.height > boxH + 8.0 ? 4.0 : 0.0;
    final maxX = math.max(marginX, page.width - boxW - marginX);
    final maxY = math.max(marginY, page.height - boxH - marginY);
    final x = (anchorCenter.dx - boxW * 0.5).clamp(marginX, maxX).toDouble();
    final y = (anchorCenter.dy - boxH * 0.5).clamp(marginY, maxY).toDouble();
    return Rect.fromLTWH(x, y, boxW, boxH);
  }
}

/// Preset badge color swatches plus a custom HSV color wheel trigger
/// ([showCustomColorPickerDialog]) for `CreateInternalLinkDialog`.
class InternalLinkColorPickerRow extends StatelessWidget {
  const InternalLinkColorPickerRow({
    super.key,
    required this.selectedColorArgb,
    required this.onSelectColor,
  });

  final int selectedColorArgb;
  final ValueChanged<int> onSelectColor;

  Future<void> _openCustomPicker(BuildContext context) async {
    final picked = await showCustomColorPickerDialog(
      context,
      initialArgb: selectedColorArgb,
    );
    if (!context.mounted || picked == null) return;
    onSelectColor(0xFF000000 | (picked & 0x00FFFFFF));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isCustomSelected = !InternalLinkPageObject.palette.contains(
      selectedColorArgb,
    );

    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final argb in InternalLinkPageObject.palette)
          Semantics(
            button: true,
            selected: selectedColorArgb == argb,
            label: l10n.internalLinkColorLabel,
            child: InkWell(
              key: Key('internal_link_color_${argb.toRadixString(16)}'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => onSelectColor(argb),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Color(argb),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selectedColorArgb == argb
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.white38,
                    width: selectedColorArgb == argb ? 2.6 : 1.2,
                  ),
                ),
                child: selectedColorArgb == argb
                    ? const Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
          ),
        if (isCustomSelected)
          Container(
            key: const Key('internal_link_custom_color_swatch'),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Color(selectedColorArgb),
              shape: BoxShape.circle,
              border: Border.all(
                color: Theme.of(context).colorScheme.onSurface,
                width: 2.6,
              ),
            ),
            child: const Icon(
              Icons.check_rounded,
              size: 16,
              color: Colors.white,
            ),
          ),
        RainbowWheelButton(
          key: const Key('internal_link_custom_color_button'),
          tooltip: l10n.textBarCustomColorTooltip,
          size: 28,
          onTap: () => unawaited(_openCustomPicker(context)),
        ),
      ],
    );
  }
}

/// Stylus-safe preset color swatches plus custom color wheel trigger used in
/// `ObjectMiniToolbar` and `LassoUnifiedObjectControls` for
/// [InternalLinkPageObject]s.
class InternalLinkMiniColorControls extends StatelessWidget {
  const InternalLinkMiniColorControls({
    super.key,
    required this.link,
    required this.onUpdate,
    this.onClaimPointer,
  });

  final InternalLinkPageObject link;
  final ValueChanged<InternalLinkPageObject> onUpdate;
  final ValueChanged<int>? onClaimPointer;

  Future<void> _openCustomPicker(BuildContext context) async {
    final picked = await showCustomColorPickerDialog(
      context,
      initialArgb: link.colorArgb,
    );
    if (!context.mounted || picked == null) return;
    onUpdate(link.copyWith(colorArgb: 0xFF000000 | (picked & 0x00FFFFFF)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isCustomSelected = !InternalLinkPageObject.palette.contains(
      link.colorArgb,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final colorArgb in InternalLinkPageObject.palette)
          ObjectMiniColorSwatch(
            key: ValueKey(
              'object_link_color_${colorArgb.toRadixString(16)}_${link.id}',
            ),
            color: Color(colorArgb),
            selected: link.colorArgb == colorArgb,
            onClaimPointer: onClaimPointer,
            onTap: () => onUpdate(link.copyWith(colorArgb: colorArgb)),
          ),
        Tooltip(
          message: l10n.textBarCustomColorTooltip,
          child: StylusTapTarget(
            key: ValueKey('object_link_custom_color_btn_${link.id}'),
            onClaimPointer: onClaimPointer,
            onTap: () => unawaited(_openCustomPicker(context)),
            builder: (context, hovered, pressed) => Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: 19,
              height: 19,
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
                border: Border.all(
                  color: isCustomSelected || hovered || pressed
                      ? Colors.white
                      : Colors.white54,
                  width: isCustomSelected ? 2.2 : 1.3,
                ),
              ),
              child: isCustomSelected
                  ? Center(
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(link.colorArgb),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}
