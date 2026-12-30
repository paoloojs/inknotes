// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../shared/platform/desktop_shortcut_platform.dart';

/// Shows the grouped desktop-styled Keyboard Shortcuts Help modal dialog.
Future<void> showShortcutsHelpDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const ShortcutsHelpDialog(),
  );
}

/// Modal dialog listing InkNotes editor keyboard shortcuts grouped by Tools,
/// Navigation & Zoom, and Editing & View with styled keycap badges.
class ShortcutsHelpDialog extends StatelessWidget {
  const ShortcutsHelpDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final surfaceBg = isDark ? const Color(0xFF151C28) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF2B3548)
        : const Color(0xFFE2E8F0);
    final fgPrimary = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final sectionBg = isDark
        ? const Color(0xFF1B2433)
        : const Color(0xFFF8FAFC);

    final toolsEntries = <_ShortcutEntry>[
      _ShortcutEntry(l10n.shortcutPenSlots, const [
        ['1'],
        ['2'],
        ['3'],
      ]),
      _ShortcutEntry.single(l10n.shortcutHighlighter, 'H'),
      _ShortcutEntry.single(l10n.shortcutEraser, 'E'),
      _ShortcutEntry.single(l10n.shortcutLasso, 'L'),
      _ShortcutEntry.single(l10n.shortcutShapes, 'S'),
      _ShortcutEntry.single(l10n.shortcutGeometryTool, 'R'),
      _ShortcutEntry.single(l10n.shortcutInsertSpace, 'I'),
      _ShortcutEntry.single(l10n.shortcutTextBox, 'T'),
      _ShortcutEntry.single(l10n.shortcutEquation, 'Q'),
      _ShortcutEntry.single(l10n.shortcutStudyTape, 'K'),
    ];

    final mod = primaryModifierKeyLabel(Theme.of(context).platform);
    final navZoomEntries = <_ShortcutEntry>[
      _ShortcutEntry.chord(l10n.shortcutSearch, [mod, 'F']),
      _ShortcutEntry.chord(l10n.shortcutGoToPage, [mod, 'G']),
      _ShortcutEntry.chord(l10n.shortcutZoomIn, [mod, '+']),
      _ShortcutEntry.chord(l10n.shortcutZoomOut, [mod, '-']),
      _ShortcutEntry.chord(l10n.shortcutZoomReset, [mod, '0']),
      _ShortcutEntry.single(l10n.shortcutFitToContent, 'F'),
      _ShortcutEntry.single(l10n.shortcutToggleMinimap, 'M'),
    ];

    final editingViewEntries = <_ShortcutEntry>[
      _ShortcutEntry.chord(l10n.shortcutUndo, [mod, 'Z']),
      _ShortcutEntry(l10n.shortcutRedo, [
        [mod, 'Y'],
        [mod, l10n.shortcutKeyShift, 'Z'],
      ]),
      _ShortcutEntry(l10n.shortcutCopyCutPaste, [
        [mod, 'C'],
        ['X'],
        ['V'],
      ]),
      _ShortcutEntry(l10n.shortcutDeleteSelection, [
        [l10n.shortcutKeyDelete],
        [l10n.shortcutKeyBackspace],
      ]),
      _ShortcutEntry.single(l10n.shortcutFullscreenZen, 'F11'),
      _ShortcutEntry.single(l10n.shortcutHelpDialog, '?'),
    ];

    final maxDialogHeight = math.min(
      680.0,
      math.max(120.0, MediaQuery.sizeOf(context).height * 0.82),
    );
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF2563EB)
                  .withValues(alpha: isDark ? 0.22 : 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.keyboard_rounded,
              size: 20,
              color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.shortcutsDialogTitle,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: fgPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  l10n.shortcutsDialogSubtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: fgMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.commonClose,
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close_rounded, size: 20, color: fgMuted),
          ),
        ],
      ),
    );
    final sections = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final section in [
            (l10n.shortcutsSectionTools, Icons.draw_rounded, toolsEntries),
            (
              l10n.shortcutsSectionNavigationZoom,
              Icons.explore_outlined,
              navZoomEntries,
            ),
            (
              l10n.shortcutsSectionEditingView,
              Icons.tune_rounded,
              editingViewEntries,
            ),
          ]) ...[
            if (section.$1 != l10n.shortcutsSectionTools)
              const SizedBox(height: 12),
            _ShortcutSection(
              title: section.$1,
              icon: section.$2,
              entries: section.$3,
              isDark: isDark,
              sectionBg: sectionBg,
              borderColor: borderColor,
              fgPrimary: fgPrimary,
              fgMuted: fgMuted,
            ),
          ],
        ],
      ),
    );
    final footer = Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton(
            key: const Key('shortcuts_help_close_button'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonClose),
          ),
        ],
      ),
    );

    return Dialog(
      key: const Key('shortcuts_help_dialog'),
      backgroundColor: surfaceBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxDialogHeight),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxHeight < 220) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Divider(height: 1, color: borderColor),
                    sections,
                    Divider(height: 1, color: borderColor),
                    footer,
                  ],
                ),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Divider(height: 1, color: borderColor),
                Flexible(child: SingleChildScrollView(child: sections)),
                Divider(height: 1, color: borderColor),
                footer,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ShortcutEntry {
  const _ShortcutEntry(this.label, this.groups);

  factory _ShortcutEntry.single(String label, String key) =>
      _ShortcutEntry(label, [
        [key],
      ]);

  factory _ShortcutEntry.chord(String label, List<String> keys) =>
      _ShortcutEntry(label, [keys]);

  final String label;

  /// Alternative key combos separated by `/`, with keys inside each combo
  /// joined with `+` (e.g. `[['Ctrl', 'Y'], ['Ctrl', 'Shift', 'Z']]`).
  final List<List<String>> groups;
}

class _ShortcutSection extends StatelessWidget {
  const _ShortcutSection({
    required this.title,
    required this.icon,
    required this.entries,
    required this.isDark,
    required this.sectionBg,
    required this.borderColor,
    required this.fgPrimary,
    required this.fgMuted,
  });

  final String title;
  final IconData icon;
  final List<_ShortcutEntry> entries;
  final bool isDark;
  final Color sectionBg;
  final Color borderColor;
  final Color fgPrimary;
  final Color fgMuted;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: sectionBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: fgMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: fgMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Divider(height: 12, color: borderColor.withValues(alpha: 0.65)),
            _ShortcutRow(
              entry: entries[i],
              isDark: isDark,
              fgPrimary: fgPrimary,
              fgMuted: fgMuted,
            ),
          ],
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.entry,
    required this.isDark,
    required this.fgPrimary,
    required this.fgMuted,
  });

  final _ShortcutEntry entry;
  final bool isDark;
  final Color fgPrimary;
  final Color fgMuted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              entry.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: fgPrimary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: _buildKeycapSequence(),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildKeycapSequence() {
    final sepStyle = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      color: fgMuted,
    );
    final widgets = <Widget>[];
    for (var g = 0; g < entry.groups.length; g++) {
      if (g > 0) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text('/', style: sepStyle),
          ),
        );
      }
      final combo = entry.groups[g];
      for (var k = 0; k < combo.length; k++) {
        if (k > 0) widgets.add(Text('+', style: sepStyle));
        widgets.add(_KeycapBadge(label: combo[k], isDark: isDark));
      }
    }
    return widgets;
  }
}

class _KeycapBadge extends StatelessWidget {
  const _KeycapBadge({required this.label, required this.isDark});

  final String label;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF243044) : Colors.white;
    final border = isDark ? const Color(0xFF3B4A62) : const Color(0xFFCBD5E1);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final shadow = isDark
        ? Colors.black.withValues(alpha: 0.45)
        : const Color(0xFF94A3B8).withValues(alpha: 0.35);

    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(color: shadow, offset: const Offset(0, 1.5), blurRadius: 0),
        ],
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          fontFamily: 'monospace',
          color: fg,
        ),
      ),
    );
  }
}
