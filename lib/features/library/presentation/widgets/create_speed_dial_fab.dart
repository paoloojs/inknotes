// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';

/// Full-bounds overlay hosting the primary `+` Speed-Dial FAB in the
/// bottom-right corner and an animated action menu (`New Notebook`,
/// `New Whiteboard`, `Import PDF`) with a tap-to-dismiss translucent backdrop.
///
/// When collapsed, only the bottom-right FAB participates in hit-testing so the
/// underlying library grid/list remains fully interactive.
class CreateSpeedDialFab extends StatefulWidget {
  const CreateSpeedDialFab({
    super.key,
    required this.isBusy,
    required this.onCreateNotebook,
    required this.onCreateWhiteboard,
    required this.onImportPdf,
    this.onImportInkpack,
  });

  final bool isBusy;
  final VoidCallback onCreateNotebook;
  final VoidCallback onCreateWhiteboard;
  final VoidCallback onImportPdf;
  final VoidCallback? onImportInkpack;

  @override
  State<CreateSpeedDialFab> createState() => _CreateSpeedDialFabState();
}

class _CreateSpeedDialFabState extends State<CreateSpeedDialFab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curvedAnimation;
  late final CurvedAnimation _notebookItemAnimation;
  late final CurvedAnimation _whiteboardItemAnimation;
  late final CurvedAnimation _importPdfItemAnimation;
  late final CurvedAnimation _importInkpackItemAnimation;
  bool _isOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _curvedAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _importInkpackItemAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.78, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.22, 1.0, curve: Curves.easeInCubic),
    );
    _importPdfItemAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.06, 0.85, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.15, 0.94, curve: Curves.easeInCubic),
    );
    _whiteboardItemAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.12, 0.92, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.08, 0.88, curve: Curves.easeInCubic),
    );
    _notebookItemAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.18, 1.0, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.0, 0.82, curve: Curves.easeInCubic),
    );
  }

  @override
  void dispose() {
    _notebookItemAnimation.dispose();
    _whiteboardItemAnimation.dispose();
    _importPdfItemAnimation.dispose();
    _importInkpackItemAnimation.dispose();
    _curvedAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_isOpen) {
      _close();
    } else {
      _open();
    }
  }

  void _open() {
    if (_isOpen) return;
    setState(() => _isOpen = true);
    _controller.forward();
  }

  void _close() {
    if (!_isOpen) return;
    setState(() => _isOpen = false);
    _controller.reverse();
  }

  void _selectAction(VoidCallback action) {
    _close();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fabBg = isDark ? const Color(0xFF2563EB) : const Color(0xFF1E293B);
    final safePadding = MediaQuery.paddingOf(context);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final animValue = _curvedAnimation.value;
        final showOverlay = _isOpen || !_controller.isDismissed;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (showOverlay)
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('speed_dial_backdrop'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.32 * animValue),
                  ),
                ),
              ),
            Positioned(
              right: 16 + safePadding.right,
              bottom: 16 + safePadding.bottom,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (showOverlay)
                    IgnorePointer(
                      ignoring: !_isOpen,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _AnimatedSpeedDialPill(
                              animation: _notebookItemAnimation,
                              pillKey: const Key('speed_dial_new_notebook'),
                              icon: Icons.menu_book_rounded,
                              iconColor: isDark
                                  ? const Color(0xFF60A5FA)
                                  : const Color(0xFF1D4ED8),
                              label: l10n.speedDialNewNotebook,
                              enabled: true,
                              onTap: () =>
                                  _selectAction(widget.onCreateNotebook),
                            ),
                            const SizedBox(height: 10),
                            _AnimatedSpeedDialPill(
                              animation: _whiteboardItemAnimation,
                              pillKey: const Key('speed_dial_new_whiteboard'),
                              icon: Icons.all_inclusive_rounded,
                              iconColor: isDark
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFF0F766E),
                              label: l10n.speedDialNewWhiteboard,
                              enabled: true,
                              onTap: () =>
                                  _selectAction(widget.onCreateWhiteboard),
                            ),
                            const SizedBox(height: 10),
                            _AnimatedSpeedDialPill(
                              animation: _importPdfItemAnimation,
                              pillKey: const Key('speed_dial_import_pdf'),
                              icon: Icons.picture_as_pdf_rounded,
                              iconColor: const Color(0xFFEF4444),
                              label: l10n.speedDialImportPdf,
                              enabled: !widget.isBusy,
                              onTap: () => _selectAction(widget.onImportPdf),
                            ),
                            if (widget.onImportInkpack != null) ...[
                              const SizedBox(height: 10),
                              _AnimatedSpeedDialPill(
                                animation: _importInkpackItemAnimation,
                                pillKey: const Key('speed_dial_import_inkpack'),
                                icon: Icons.folder_zip_outlined,
                                iconColor: isDark
                                    ? const Color(0xFFA78BFA)
                                    : const Color(0xFF7C3AED),
                                label: l10n.speedDialImportInkpack,
                                enabled: !widget.isBusy,
                                onTap: () =>
                                    _selectAction(widget.onImportInkpack!),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  FloatingActionButton(
                    key: const Key('speed_dial_fab_button'),
                    heroTag: 'library_create_speed_dial_fab',
                    onPressed: _toggle,
                    tooltip: _isOpen
                        ? l10n.speedDialCloseTooltip
                        : l10n.speedDialCreateTooltip,
                    backgroundColor: fabBg,
                    foregroundColor: Colors.white,
                    shape: const CircleBorder(),
                    child: Transform.rotate(
                      angle: animValue * (math.pi / 4),
                      child: const Icon(Icons.add_rounded, size: 26),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AnimatedSpeedDialPill extends StatelessWidget {
  const _AnimatedSpeedDialPill({
    required this.animation,
    required this.pillKey,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final Animation<double> animation;
  final Key pillKey;
  final IconData icon;
  final Color iconColor;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBg = isDark ? const Color(0xFF1E2635) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final labelColor = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);

    final t = animation.value.clamp(0.0, 1.0);
    final scale = 0.88 + 0.12 * t;
    final dy = (1.0 - t) * 14.0;

    return Opacity(
      opacity: enabled ? t : t * 0.5,
      child: Transform.translate(
        offset: Offset(0, dy),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.centerRight,
          child: Material(
            color: surfaceBg,
            elevation: 4,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
            borderRadius: BorderRadius.circular(24),
            child: InkWell(
              key: pillKey,
              onTap: enabled ? onTap : null,
              borderRadius: BorderRadius.circular(24),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 20, color: iconColor),
                    const SizedBox(width: 10),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: labelColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
