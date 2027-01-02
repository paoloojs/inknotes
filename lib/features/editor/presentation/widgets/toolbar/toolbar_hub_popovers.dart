// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/editor_tool_state.dart';
import 'toolbar_hover_tooltip.dart';

/// Popover for the "Insert & STEM" hub (`+` / `Σ`), giving clean 2-tap access
/// to Sticky Note, Photo, LaTeX Equation, Elements Library, and Internal Link.
class InsertStemHubPopover extends StatelessWidget {
  const InsertStemHubPopover({
    super.key,
    required this.activeMode,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onSelectStickyNote,
    required this.onInsertPhoto,
    this.onInsertEquation,
    this.onOpenElements,
    this.onInsertInternalLink,
    this.onSelectInternalLinkTool,
  });

  final EditorActiveMode activeMode;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onSelectStickyNote;
  final VoidCallback onInsertPhoto;
  final VoidCallback? onInsertEquation;
  final VoidCallback? onOpenElements;
  final VoidCallback? onInsertInternalLink;
  final VoidCallback? onSelectInternalLinkTool;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final showShortcuts = isDesktopShortcutPlatform(Theme.of(context).platform);
    final maxWidth = (MediaQuery.sizeOf(context).width - 24).clamp(
      220.0,
      300.0,
    );

    return _HubPopoverShell(
      shellKey: const Key('toolbar_insert_hub_popover'),
      title: l10n.toolbarInsertHubLabel,
      maxWidth: maxWidth,
      isDark: isDark,
      barBg: barBg,
      barBorder: barBorder,
      fgMuted: fgMuted,
      children: [
        _HubActionRow(
          key: const Key('toolbar_insert_hub_sticky_note'),
          icon: Icons.sticky_note_2_outlined,
          label: l10n.toolbarStickyNote,
          selected: activeMode == EditorActiveMode.stickyNote,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onTap: onSelectStickyNote,
        ),
        _HubActionRow(
          key: const Key('toolbar_insert_hub_photo'),
          icon: Icons.add_photo_alternate_outlined,
          label: l10n.toolbarPhoto,
          selected: false,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onTap: onInsertPhoto,
        ),
        if (onInsertEquation != null)
          _HubActionRow(
            key: const Key('toolbar_insert_hub_equation'),
            icon: Icons.functions_rounded,
            label: l10n.toolbarEquation,
            shortcutHint: showShortcuts ? 'Q' : null,
            selected: false,
            isDark: isDark,
            fgPrimary: fgPrimary,
            fgMuted: fgMuted,
            onTap: onInsertEquation!,
          ),
        if (onOpenElements != null)
          _HubActionRow(
            key: const Key('toolbar_insert_hub_elements'),
            icon: Icons.auto_awesome_mosaic_outlined,
            label: l10n.toolbarElementsTooltip,
            selected: false,
            isDark: isDark,
            fgPrimary: fgPrimary,
            fgMuted: fgMuted,
            onTap: onOpenElements!,
          ),
        if (onInsertInternalLink != null)
          _HubActionRow(
            key: const Key('toolbar_insert_hub_internal_link'),
            icon: Icons.add_link_rounded,
            label: l10n.toolbarInternalLinkTooltip,
            selected: activeMode == EditorActiveMode.internalLink,
            isDark: isDark,
            fgPrimary: fgPrimary,
            fgMuted: fgMuted,
            trailing: onSelectInternalLinkTool == null
                ? null
                : ToolbarHoverTooltip(
                    message: l10n.internalLinkTapPlaceTooltip,
                    formatShortcuts: false,
                    child: InkWell(
                      key: const Key('toolbar_insert_hub_internal_link_tool'),
                      onTap: onSelectInternalLinkTool,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.touch_app_outlined,
                          size: 16,
                          color: activeMode == EditorActiveMode.internalLink
                              ? (isDark
                                    ? const Color(0xFF93C5FD)
                                    : const Color(0xFF1D4ED8))
                              : fgMuted,
                        ),
                      ),
                    ),
                  ),
            onTap: onInsertInternalLink!,
          ),
      ],
    );
  }
}

/// Popover for the sticky "Sheet & Study" hub, choosing between Virtual Ruler
/// / Set Squares / Protractor, Insert Space (`SpaceCut`), Study Tape, and
/// Laser Pointer.
class StudySheetHubPopover extends StatelessWidget {
  const StudySheetHubPopover({
    super.key,
    required this.activeMode,
    required this.isGeometryVisible,
    required this.lastStudyHubTool,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onSelectTool,
    required this.onConfigureGeometry,
  });

  final EditorActiveMode activeMode;
  final bool isGeometryVisible;
  final StudyHubTool lastStudyHubTool;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgPrimary;
  final Color fgMuted;
  final ValueChanged<StudyHubTool> onSelectTool;
  final VoidCallback onConfigureGeometry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final showShortcuts = isDesktopShortcutPlatform(Theme.of(context).platform);
    final maxWidth = (MediaQuery.sizeOf(context).width - 24).clamp(
      220.0,
      300.0,
    );

    return _HubPopoverShell(
      shellKey: const Key('toolbar_study_hub_popover'),
      title: l10n.toolbarStudyHubLabel,
      maxWidth: maxWidth,
      isDark: isDark,
      barBg: barBg,
      barBorder: barBorder,
      fgMuted: fgMuted,
      children: [
        _HubActionRow(
          key: const Key('toolbar_study_hub_item_geometry'),
          icon: Icons.straighten_rounded,
          label: l10n.toolbarGeometryTools,
          shortcutHint: showShortcuts ? 'R' : null,
          selected: isGeometryVisible,
          isStickySelection: lastStudyHubTool == StudyHubTool.geometry,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          trailing: ToolbarHoverTooltip(
            message: l10n.toolbarGeometryConfigureTooltip,
            formatShortcuts: false,
            child: InkWell(
              key: const Key('toolbar_study_hub_geometry_settings'),
              onTap: onConfigureGeometry,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.tune_rounded, size: 16, color: fgMuted),
              ),
            ),
          ),
          onTap: () => onSelectTool(StudyHubTool.geometry),
        ),
        _HubActionRow(
          key: const Key('toolbar_study_hub_item_insert_space'),
          icon: Icons.expand_rounded,
          label: l10n.toolbarInsertSpace,
          shortcutHint: showShortcuts ? 'I' : null,
          selected: activeMode == EditorActiveMode.insertSpace,
          isStickySelection: lastStudyHubTool == StudyHubTool.insertSpace,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onTap: () => onSelectTool(StudyHubTool.insertSpace),
        ),
        _HubActionRow(
          key: const Key('toolbar_study_hub_item_study_tape'),
          icon: Icons.visibility_off_outlined,
          label: l10n.toolbarStudyTape,
          shortcutHint: showShortcuts ? 'K' : null,
          selected: activeMode == EditorActiveMode.studyTape,
          isStickySelection: lastStudyHubTool == StudyHubTool.studyTape,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onTap: () => onSelectTool(StudyHubTool.studyTape),
        ),
        _HubActionRow(
          key: const Key('toolbar_study_hub_item_laser'),
          icon: Icons.flare_rounded,
          label: l10n.toolbarLaser,
          selected: activeMode == EditorActiveMode.laser,
          isStickySelection: lastStudyHubTool == StudyHubTool.laser,
          isDark: isDark,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onTap: () => onSelectTool(StudyHubTool.laser),
        ),
      ],
    );
  }
}

class _HubPopoverShell extends StatelessWidget {
  const _HubPopoverShell({
    required this.shellKey,
    required this.title,
    required this.maxWidth,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgMuted,
    required this.children,
  });

  final Key shellKey;
  final String title;
  final double maxWidth;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgMuted;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Material(
          key: shellKey,
          color: barBg,
          elevation: isDark ? 10 : 6,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: barBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: fgMuted,
                    ),
                  ),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HubActionRow extends StatelessWidget {
  const _HubActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onTap,
    this.isStickySelection = false,
    this.shortcutHint,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool isStickySelection;
  final bool isDark;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onTap;
  final String? shortcutHint;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final activeBg = isDark
        ? const Color(0xFF1E3A5F).withValues(alpha: 0.65)
        : const Color(0xFFEFF6FF);
    final activeFg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);

    return Material(
      color: selected ? activeBg : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 42),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                Icon(icon, size: 18, color: selected ? activeFg : fgPrimary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? activeFg : fgPrimary,
                    ),
                  ),
                ),
                if (shortcutHint != null)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF283347)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      shortcutHint!,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: fgMuted,
                      ),
                    ),
                  ),
                ?trailing,
                if (selected || isStickySelection)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      selected ? Icons.check_rounded : Icons.push_pin_outlined,
                      size: 15,
                      color: selected ? activeFg : fgMuted,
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
