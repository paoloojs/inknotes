// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_objects.dart';
import '../../../state/editor_providers.dart';
import 'shape_settings_preview.dart';

/// Returns the deterministic widget key for a tile in the STEM shapes strip.
Key stemShapeTileKey(PresetShapeKind kind) =>
    kind == PresetShapeKind.cartesianAxes
    ? const Key('shape_stem_cartesianAxes')
    : Key('shape_kind_${kind.name}');

/// Returns the localized label for a [CurlyBracketOrientation] option chip.
String localizedBracketOrientationLabel(
  AppLocalizations l10n,
  CurlyBracketOrientation orientation,
) => switch (orientation) {
  CurlyBracketOrientation.left => l10n.shapeBracketLeft,
  CurlyBracketOrientation.right => l10n.shapeBracketRight,
  CurlyBracketOrientation.top => l10n.shapeBracketTop,
  CurlyBracketOrientation.bottom => l10n.shapeBracketBottom,
};

/// Parametric STEM shapes selector and contextual options (Cartesian axes
/// quadrant mode, curly bracket orientation, and open/closed polyline toggle).
class ShapeStemSection extends StatelessWidget {
  const ShapeStemSection({
    super.key,
    required this.state,
    required this.notifier,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final selected = state.selectedShapeKind;

    return Container(
      key: const Key('shape_stem_section'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF0E131B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF242D3E)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.shapeSectionStem,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF94A3B8),
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var i = 0; i < PresetShapeKind.shapesStem.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _StemShapeTile(
                    key: stemShapeTileKey(PresetShapeKind.shapesStem[i]),
                    kind: PresetShapeKind.shapesStem[i],
                    label: localizedShapeKindLabel(
                      l10n,
                      PresetShapeKind.shapesStem[i],
                    ),
                    selected: selected == PresetShapeKind.shapesStem[i],
                    cartesianAxesMode: state.cartesianAxesMode,
                    bracketOrientation: state.curlyBracketOrientation,
                    polylineClosed: state.polylineClosed,
                    onTap: () => notifier.setSelectedShapeKind(
                      PresetShapeKind.shapesStem[i],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (selected == PresetShapeKind.cartesianAxes) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_axes_fourQuadrant'),
                    label: l10n.shapeAxesFourQuadrant,
                    selected:
                        state.cartesianAxesMode ==
                        CartesianAxesMode.fourQuadrant,
                    onTap: () => notifier.setCartesianAxesMode(
                      CartesianAxesMode.fourQuadrant,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_axes_firstQuadrant'),
                    label: l10n.shapeAxesFirstQuadrant,
                    selected:
                        state.cartesianAxesMode ==
                        CartesianAxesMode.firstQuadrant,
                    onTap: () => notifier.setCartesianAxesMode(
                      CartesianAxesMode.firstQuadrant,
                    ),
                  ),
                ),
              ],
            ),
          ] else if (selected == PresetShapeKind.curlyBracket) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                for (
                  var i = 0;
                  i < CurlyBracketOrientation.values.length;
                  i++
                ) ...[
                  if (i > 0) const SizedBox(width: 5),
                  Expanded(
                    child: _StemOptionChip(
                      key: Key(
                        'shape_bracket_${CurlyBracketOrientation.values[i].name}',
                      ),
                      label: localizedBracketOrientationLabel(
                        l10n,
                        CurlyBracketOrientation.values[i],
                      ),
                      selected:
                          state.curlyBracketOrientation ==
                          CurlyBracketOrientation.values[i],
                      onTap: () => notifier.setCurlyBracketOrientation(
                        CurlyBracketOrientation.values[i],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ] else if (selected == PresetShapeKind.polyline) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_polyline_open'),
                    label: l10n.shapePolylineOpen,
                    selected: !state.polylineClosed,
                    onTap: () => notifier.setPolylineClosed(false),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_polyline_closed'),
                    label: l10n.shapePolylineClosed,
                    selected: state.polylineClosed,
                    onTap: () => notifier.setPolylineClosed(true),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StemShapeTile extends StatelessWidget {
  const _StemShapeTile({
    super.key,
    required this.kind,
    required this.label,
    required this.selected,
    required this.cartesianAxesMode,
    required this.bracketOrientation,
    required this.polylineClosed,
    required this.onTap,
  });

  final PresetShapeKind kind;
  final String label;
  final bool selected;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation bracketOrientation;
  final bool polylineClosed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Material(
        color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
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
                SizedBox(
                  height: 24,
                  width: 34,
                  child: CustomPaint(
                    painter: ShapeMiniPainter(
                      kind: kind,
                      strokeColorArgb: selected ? 0xFFFFFFFF : 0xFFCBD5E1,
                      strokeWidth: 1.6,
                      cartesianAxesMode: cartesianAxesMode,
                      bracketOrientation: bracketOrientation,
                      polylineClosed: polylineClosed,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : const Color(0xFFCBD5E1),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StemOptionChip extends StatelessWidget {
  const _StemOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}
