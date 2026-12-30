// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/page_objects.dart';
import 'shape_settings_preview.dart';

/// Popover header row with title, 2D/3D page tabs, and optional close button.
class ShapePopoverHeader extends StatelessWidget {
  const ShapePopoverHeader({
    super.key,
    required this.currentPage,
    required this.onSelectPage,
    this.onClose,
  });

  final int currentPage;
  final ValueChanged<int> onSelectPage;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Row(
      children: [
        Flexible(
          child: Text(
            l10n.toolbarShapes,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFFF1F5F9),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _PageTabChip(
          key: const Key('shape_page_tab_0'),
          label: l10n.shapePage2D,
          selected: currentPage == 0,
          onTap: () => onSelectPage(0),
        ),
        const SizedBox(width: 5),
        _PageTabChip(
          key: const Key('shape_page_tab_1'),
          label: l10n.shapePage3D,
          selected: currentPage == 1,
          onTap: () => onSelectPage(1),
        ),
        const Spacer(),
        if (onClose != null)
          InkWell(
            onTap: onClose,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(
                Icons.close_rounded,
                size: 16,
                color: Color(0xFF94A3B8),
              ),
            ),
          ),
      ],
    );
  }
}

/// 2-page 6x2 preset shape grid (2D shapes and 3D STEM solids) with clickable
/// page-dot indicators.
class ShapeGridPager extends StatelessWidget {
  const ShapeGridPager({
    super.key,
    required this.pageController,
    required this.currentPage,
    required this.selectedKind,
    required this.onPageChanged,
    required this.onSelectPage,
    required this.onSelectKind,
  });

  final PageController pageController;
  final int currentPage;
  final PresetShapeKind selectedKind;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onSelectPage;
  final ValueChanged<PresetShapeKind> onSelectKind;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 98,
          child: PageView(
            key: const Key('shape_grid_pageview'),
            controller: pageController,
            onPageChanged: onPageChanged,
            children: [
              _ShapeGridPage(
                kinds: PresetShapeKind.shapes2D,
                selectedKind: selectedKind,
                onSelect: onSelectKind,
              ),
              _ShapeGridPage(
                kinds: PresetShapeKind.shapes3D,
                selectedKind: selectedKind,
                onSelect: onSelectKind,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var p = 0; p < 2; p++)
              GestureDetector(
                key: Key('shape_page_dot_$p'),
                onTap: () => onSelectPage(p),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: currentPage == p ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: currentPage == p
                          ? const Color(0xFF60A5FA)
                          : const Color(0xFF475569),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ShapeGridPage extends StatelessWidget {
  const _ShapeGridPage({
    required this.kinds,
    required this.selectedKind,
    required this.onSelect,
  });

  final List<PresetShapeKind> kinds;
  final PresetShapeKind selectedKind;
  final ValueChanged<PresetShapeKind> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final row1 = kinds.take(6).toList();
    final row2 = kinds.skip(6).take(6).toList();

    Widget buildRow(List<PresetShapeKind> rowKinds) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var col = 0; col < 6; col++) ...[
            if (col > 0) const SizedBox(width: 6),
            Expanded(
              child: col < rowKinds.length
                  ? _ShapeGridTile(
                      key: Key('shape_kind_${rowKinds[col].name}'),
                      kind: rowKinds[col],
                      tooltip: localizedShapeKindLabel(l10n, rowKinds[col]),
                      selected: selectedKind == rowKinds[col],
                      onTap: () => onSelect(rowKinds[col]),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(child: buildRow(row1)),
        const SizedBox(height: 6),
        Expanded(child: buildRow(row2)),
      ],
    );
  }
}

class _ShapeGridTile extends StatelessWidget {
  const _ShapeGridTile({
    super.key,
    required this.kind,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final PresetShapeKind kind;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF2F3A4E),
              ),
            ),
            child: SizedBox.expand(
              child: CustomPaint(
                painter: ShapeMiniPainter(
                  kind: kind,
                  strokeColorArgb: selected ? 0xFFFFFFFF : 0xFFCBD5E1,
                  strokeWidth: 1.6,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageTabChip extends StatelessWidget {
  const _PageTabChip({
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
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }
}
