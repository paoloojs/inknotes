// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import 'geometry_tool_popover.dart';

/// Compact floating mini-bar attached to [GeometryToolOverlay] providing rapid
/// tool-type switching, cardinal rotation (`+45°` / `+90°`), and close action.
class GeometryToolMiniBar extends StatelessWidget {
  const GeometryToolMiniBar({
    super.key,
    required this.activeType,
    required this.l10n,
    required this.onSelectType,
    required this.onRotate45,
    required this.onRotate90,
    required this.onHide,
  });

  final GeometryToolType activeType;
  final AppLocalizations? l10n;
  final ValueChanged<GeometryToolType> onSelectType;
  final VoidCallback onRotate45;
  final VoidCallback onRotate90;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF161C27).withValues(alpha: 0.96),
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.40),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MiniTypeButton(
              key: const Key('geometry_type_ruler'),
              type: GeometryToolType.ruler,
              tooltip: l10n?.geometryToolRuler ?? 'Ruler',
              selected: activeType == GeometryToolType.ruler,
              onTap: () => onSelectType(GeometryToolType.ruler),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_setSquare45'),
              type: GeometryToolType.setSquare45,
              tooltip: l10n?.geometryToolSetSquare45 ?? '45° Square',
              selected: activeType == GeometryToolType.setSquare45,
              onTap: () => onSelectType(GeometryToolType.setSquare45),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_setSquare3060'),
              type: GeometryToolType.setSquare3060,
              tooltip: l10n?.geometryToolSetSquare3060 ?? '30°/60° Square',
              selected: activeType == GeometryToolType.setSquare3060,
              onTap: () => onSelectType(GeometryToolType.setSquare3060),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_protractor'),
              type: GeometryToolType.protractor,
              tooltip: l10n?.geometryToolProtractor ?? 'Protractor',
              selected: activeType == GeometryToolType.protractor,
              onTap: () => onSelectType(GeometryToolType.protractor),
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: const Color(0xFF334155),
            ),
            _MiniTextButton(
              key: const Key('geometry_rotate_45_button'),
              label: l10n?.geometryToolRotate45 ?? '+45°',
              tooltip: l10n?.geometryToolRotate45Tooltip ?? 'Rotate +45°',
              onTap: onRotate45,
            ),
            const SizedBox(width: 2),
            _MiniTextButton(
              key: const Key('geometry_rotate_90_button'),
              label: l10n?.geometryToolRotate90 ?? '+90°',
              tooltip: l10n?.geometryToolRotate90Tooltip ?? 'Rotate +90°',
              onTap: onRotate90,
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: const Color(0xFF334155),
            ),
            Tooltip(
              message:
                  l10n?.geometryToolHideTooltip ?? 'Hide geometry tool (R)',
              child: InkWell(
                key: const Key('geometry_close_button'),
                onTap: onHide,
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: Color(0xFFFCA5A5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniTypeButton extends StatelessWidget {
  const _MiniTypeButton({
    super.key,
    required this.type,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final GeometryToolType type;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF2563EB).withValues(alpha: 0.38)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? Border.all(color: const Color(0xFF60A5FA), width: 1.0)
                : null,
          ),
          child: GeometryToolGlyph(
            type: type,
            size: 15,
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}

class _MiniTextButton extends StatelessWidget {
  const _MiniTextButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFFE2E8F0),
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
